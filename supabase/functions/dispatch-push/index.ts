import { createClient } from "npm:@supabase/supabase-js@2";
import { importPKCS8, SignJWT } from "npm:jose@5.9.6";

const corsHeaders = {
  "Access-Control-Allow-Origin": "null",
  "Access-Control-Allow-Headers": "authorization, content-type",
  "X-Content-Type-Options": "nosniff",
  "Cache-Control": "no-store",
};
const pushDispatchSecret = Deno.env.get("PUSH_DISPATCH_SECRET");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const supabaseUrl = Deno.env.get("SUPABASE_URL");
const serviceAccountJson = Deno.env.get("FCM_SERVICE_ACCOUNT");

async function timingSafeEqual(a: string, b: string): Promise<boolean> {
  const encoder = new TextEncoder();
  const digestA = new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(a)));
  const digestB = new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(b)));
  let diff = a.length ^ b.length;
  for (let i = 0; i < digestA.length; i++) {
    diff |= digestA[i] ^ digestB[i];
  }
  return diff === 0;
}

function sanitizeNotificationText(value: unknown, maxLen: number): string {
  return String(value ?? "")
    .replace(/[\u0000-\u001F\u007F]/g, " ")
    .trim()
    .slice(0, maxLen) || "New promotion near you";
}

async function fetchWithTimeout(
  url: string,
  init: RequestInit,
  timeoutMs = 10_000,
): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    return await fetch(url, { ...init, signal: controller.signal, redirect: "error" });
  } finally {
    clearTimeout(timer);
  }
}

async function getAccessToken(serviceAccount: {
  client_email: string;
  private_key: string;
}) {
  const tokenUrl = "https://oauth2.googleapis.com/token";
  const now = Math.floor(Date.now() / 1000);
  const privateKey = await importPKCS8(
    serviceAccount.private_key.replace(/\\n/g, "\n"),
    "RS256",
  );
  const assertion = await new SignJWT({
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  })
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .setIssuer(serviceAccount.client_email)
    .setSubject(serviceAccount.client_email)
    .setAudience(tokenUrl)
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(privateKey);

  const response = await fetchWithTimeout(tokenUrl, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!response.ok) {
    throw new Error("FCM-004: could not obtain a Firebase access token");
  }
  const result = await response.json();
  return result.access_token as string;
}

const pushIpBuckets = new Map<string, { count: number; resetAt: number }>();

function checkPushIpRateLimit(ip: string): number | null {
  const now = Date.now();
  const existing = pushIpBuckets.get(ip);
  if (!existing || now >= existing.resetAt) {
    if (pushIpBuckets.size >= 5000) {
      const oldest = pushIpBuckets.keys().next().value;
      if (oldest !== undefined) pushIpBuckets.delete(oldest);
    }
    pushIpBuckets.set(ip, { count: 1, resetAt: now + 60_000 });
    return null;
  }
  existing.count += 1;
  if (existing.count > 120) {
    return Math.max(1, Math.ceil((existing.resetAt - now) / 1000));
  }
  return null;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  const clientIp =
    request.headers.get("cf-connecting-ip")?.trim() ||
    request.headers.get("x-real-ip")?.trim() ||
    "unknown-ip";
  const ipRetry = checkPushIpRateLimit(clientIp);
  if (ipRetry !== null) {
    return Response.json(
      { code: "RATE-429", error: "Rate limit exceeded" },
      { status: 429, headers: { ...corsHeaders, "Retry-After": String(ipRetry) } },
    );
  }
  if (request.method !== "POST") {
    return Response.json({ code: "PUSH-003", error: "POST required" }, {
      status: 405,
      headers: corsHeaders,
    });
  }
  if (
    !pushDispatchSecret || !serviceRoleKey || !supabaseUrl ||
    !serviceAccountJson
  ) {
    return Response.json({
      code: "PUSH-004",
      error: "Push dispatch is not configured",
    }, { status: 503, headers: corsHeaders });
  }
  const authHeader = request.headers.get("authorization") ?? "";
  if (!(await timingSafeEqual(authHeader, `Bearer ${pushDispatchSecret}`))) {
    return Response.json({ code: "PUSH-005", error: "Unauthorized" }, {
      status: 401,
      headers: corsHeaders,
    });
  }

  let serviceAccount: { client_email: string; private_key: string; project_id: string };
  try {
    serviceAccount = JSON.parse(serviceAccountJson);
  } catch {
    return Response.json({
      code: "PUSH-004",
      error: "Firebase service account configuration is invalid",
    }, { status: 503, headers: corsHeaders });
  }
  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const { data: notifications, error: claimError } = await supabase.rpc(
    "claim_push_notifications",
    { p_limit: 50 },
  );
  if (claimError) {
    return Response.json({
      code: "PUSH-006",
      error: "Could not claim queued notifications",
    }, { status: 500, headers: corsHeaders });
  }
  if (!notifications?.length) {
    return Response.json({ sent: 0, failed: 0 }, { headers: corsHeaders });
  }

  let accessToken: string;
  try {
    accessToken = await getAccessToken(serviceAccount);
  } catch {
    for (const notification of notifications) {
      await supabase.rpc("finish_push_notification", {
        p_notification_id: notification.notification_id,
        p_success: false,
        p_error_code: "FCM-004",
      });
    }
    return Response.json({
      code: "FCM-004",
      error: "Could not authorize with Firebase; claimed notifications were not retried",
    }, { status: 502, headers: corsHeaders });
  }

  let sent = 0;
  let failed = 0;
  for (const notification of notifications) {
    let deliverySucceeded = false;
    try {
      const response = await fetchWithTimeout(
        `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(serviceAccount.project_id)}/messages:send`,
        {
          method: "POST",
          headers: {
            authorization: `Bearer ${accessToken}`,
            "content-type": "application/json",
          },
          body: JSON.stringify({
            message: {
              token: notification.device_token,
              notification: {
                title: sanitizeNotificationText(notification.title, 120),
                body: "A promotion matches your watchlist.",
              },
              data: {
                promotion_id: String(notification.promotion_id),
                notification_id: String(notification.notification_id),
              },
              android: { priority: "high" },
              apns: {
                headers: { "apns-priority": "10" },
                payload: { aps: { sound: "default" } },
              },
            },
          }),
        },
      );
      deliverySucceeded = response.ok;
    } catch {
      deliverySucceeded = false;
    }

    const { error: finishError } = await supabase.rpc(
      "finish_push_notification",
      {
        p_notification_id: notification.notification_id,
        p_success: deliverySucceeded,
        p_error_code: deliverySucceeded ? null : "FCM-001",
      },
    );
    if (finishError) {
      failed++;
    } else if (deliverySucceeded) {
      sent++;
    } else {
      failed++;
    }
  }

  return Response.json({ sent, failed }, { headers: corsHeaders });
});
