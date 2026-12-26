import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "null",
  "Access-Control-Allow-Headers": "authorization, content-type, apikey",
  "X-Content-Type-Options": "nosniff",
  "Cache-Control": "no-store",
};

function isPrivateOrReservedIp(ip: string): boolean {
  const lower = ip.toLowerCase().trim();
  const ipv4Match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(lower);
  if (ipv4Match) {
    const [a, b, c, d] = ipv4Match.slice(1).map(Number);
    if ([a, b, c, d].some((n) => !Number.isInteger(n) || n < 0 || n > 255)) return true;
    return (
      a === 0 ||
      a === 10 ||
      a === 127 ||
      (a === 100 && b >= 64 && b <= 127) ||
      (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 0 && c === 0) ||
      (a === 192 && b === 168) ||
      (a === 198 && (b === 18 || b === 19)) ||
      a >= 224
    );
  }
  if (lower.includes(":")) {
    return (
      lower === "::" ||
      lower === "::1" ||
      lower.startsWith("::ffff:") ||
      lower.includes(":ffff:") ||
      lower.startsWith("fc") ||
      lower.startsWith("fd") ||
      lower.startsWith("fe8") ||
      lower.startsWith("fe9") ||
      lower.startsWith("fea") ||
      lower.startsWith("feb") ||
      lower.startsWith("ff") ||
      lower.includes("127.0.0.1") ||
      lower.includes("169.254.") ||
      lower.includes("192.168.") ||
      lower.includes("172.") ||
      lower.includes("10.")
    );
  }
  return false;
}

function isBlockedHostname(hostname: string): boolean {
  const host = hostname.toLowerCase().replace(/^\[|\]$/g, "");
  return (
    !host ||
    !host.includes(".") ||
    host === "localhost" ||
    host === "ip6-localhost" ||
    host.endsWith(".localhost") ||
    host.endsWith(".local") ||
    host.endsWith(".internal") ||
    host.endsWith(".arpa") ||
    /^(0x[0-9a-f]+|\d+)$/i.test(host) ||
    isPrivateOrReservedIp(host) ||
    host.includes(":")
  );
}

async function resolvesToBlockedIp(hostname: string): Promise<boolean> {
  if (isBlockedHostname(hostname)) return true;
  if (typeof Deno.resolveDns !== "function") return false;
  for (const recordType of ["A", "AAAA"] as const) {
    try {
      const records = await Deno.resolveDns(hostname, recordType);
      if (records.some((ip) => isPrivateOrReservedIp(ip))) {
        return true;
      }
    } catch {
      // Ignore missing record type (e.g. IPv4-only domain); other checks remain active.
    }
  }
  return false;
}
const maxPageBytes = 1_500_000;
const maxOffers = 50;
const promotionWords = /\b(sale|offer|save|saving|discount|deal|%\s*off)\b/i;
const importRateBuckets = new Map<string, { count: number; resetAt: number }>();

function checkImportRateLimit(key: string, maxPerMin: number): number | null {
  const now = Date.now();
  const bucket = importRateBuckets.get(key);
  if (!bucket || now >= bucket.resetAt) {
    if (importRateBuckets.size > 5000) {
      const oldest = importRateBuckets.keys().next().value;
      if (oldest !== undefined) importRateBuckets.delete(oldest);
    }
    importRateBuckets.set(key, { count: 1, resetAt: now + 60_000 });
    return null;
  }
  bucket.count += 1;
  if (bucket.count > maxPerMin) {
    return Math.max(1, Math.ceil((bucket.resetAt - now) / 1000));
  }
  return null;
}

type JsonObject = Record<string, unknown>;

function isObject(value: unknown): value is JsonObject {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function typesOf(value: unknown): string[] {
  const values = typeof value === "string"
    ? [value]
    : Array.isArray(value)
    ? value.filter((item) => typeof item === "string") as string[]
    : [];
  return values.map((item) => item.split(/[\/#]/).pop() ?? item);
}

function asText(value: unknown): string | null {
  if (typeof value === "string" && value.trim()) return value.trim();
  if (isObject(value) && typeof value.name === "string") {
    return value.name.trim() || null;
  }
  return null;
}

function asPrice(value: unknown): number | null {
  const parsed = typeof value === "number"
    ? value
    : typeof value === "string"
    ? Number(value.replace(/[^\d.]/g, ""))
    : NaN;
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : null;
}

function collectProducts(value: unknown, output: JsonObject[], depth = 0): void {
  if (depth > 20 || output.length >= 1000) return;
  if (Array.isArray(value)) {
    for (const item of value) collectProducts(item, output, depth + 1);
    return;
  }
  if (!isObject(value)) return;
  if (typesOf(value["@type"]).includes("Product")) output.push(value);
  if (isObject(value["@graph"]) || Array.isArray(value["@graph"])) {
    collectProducts(value["@graph"], output, depth + 1);
  }
  if (Array.isArray(value.itemListElement)) {
    collectProducts(value.itemListElement, output, depth + 1);
  }
}

function extractRows(
  html: string,
  pageUrl: URL,
  ownerId: string,
  applicationId: string,
  category: string,
) {
  const products: JsonObject[] = [];
  const scripts = html.matchAll(
    /<script\b[^>]*type\s*=\s*["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script\s*>/gi,
  );
  for (const script of scripts) {
    try {
      collectProducts(JSON.parse(script[1]), products);
    } catch {
      continue;
    }
  }

  const rows: JsonObject[] = [];
  const seen = new Set<string>();
  for (const product of products) {
    const productName = asText(product.name);
    if (!productName) continue;
    const offers = Array.isArray(product.offers)
      ? product.offers
      : [product.offers];
    for (const value of offers) {
      if (!isObject(value)) continue;
      const offerName = asText(value.name);
      const description = asText(value.description) ??
        asText(product.description);
      const price = asPrice(value.price) ??
        (isObject(value.priceSpecification)
          ? asPrice(value.priceSpecification.price)
          : null);
      if (price === null) continue;
      const lowPrice = asPrice(value.lowPrice);
      const highPrice = asPrice(value.highPrice);
      const promoPrice = lowPrice ?? price;
      const regularPrice = highPrice !== null && highPrice > promoPrice
        ? highPrice
        : null;
      const validTo = asText(value.priceValidUntil) ??
        asText(value.validThrough);
      const evidence = [offerName, description, productName].filter(Boolean)
        .join(" ");
      if (!regularPrice && !validTo && !promotionWords.test(evidence)) {
        continue;
      }

      const productUrl = asText(value.url) ?? asText(product.url);
      let source: URL;
      try {
        source = productUrl ? new URL(productUrl, pageUrl) : pageUrl;
      } catch {
        continue;
      }
      if (
        source.protocol !== "https:" ||
        source.hostname.toLowerCase() !== pageUrl.hostname.toLowerCase() ||
        source.username || source.password
      ) continue;

      const brand = asText(product.brand);
      const currency = asText(value.priceCurrency) ??
        (isObject(value.priceSpecification)
          ? asText(value.priceSpecification.priceCurrency)
          : null) ??
        "RON";
      const title = offerName && promotionWords.test(offerName)
        ? offerName
        : `${productName} offer`;
      const key = `${source.href}|${productName.toLowerCase()}`;
      if (seen.has(key)) continue;
      seen.add(key);

      rows.push({
        application_id: applicationId,
        owner_id: ownerId,
        title: title.slice(0, 300),
        product_name: productName.slice(0, 300),
        brand: brand?.slice(0, 200) ?? null,
        description: description?.slice(0, 4000) ?? null,
        category,
        promo_price: promoPrice,
        regular_price: regularPrice,
        currency: /^[A-Z]{3}$/.test(currency.toUpperCase())
          ? currency.toUpperCase()
          : "RON",
        discount_pct: regularPrice
          ? Math.round((1 - promoPrice / regularPrice) * 10000) / 100
          : null,
        valid_to: validTo && /^\d{4}-\d{2}-\d{2}/.test(validTo)
          ? validTo.slice(0, 10)
          : null,
        source_type: "website",
        source_url: source.href,
        status: "pending",
      });
      if (rows.length >= maxOffers) return rows;
    }
  }
  return rows;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  const respond = (body: JsonObject, status = 200) =>
    Response.json(body, { status, headers: corsHeaders });
  if (request.method !== "POST") {
    return respond({ code: "MERCHANT-405", error: "POST required" }, 405);
  }
  const clientIp =
    request.headers.get("cf-connecting-ip")?.trim() ||
    request.headers.get("x-real-ip")?.trim() ||
    "unknown-ip";
  const ipRetry = checkImportRateLimit(`ip:${clientIp}`, 30);
  if (ipRetry !== null) {
    return Response.json(
      { code: "RATE-429", error: "Too many import requests. Try again shortly." },
      { status: 429, headers: { ...corsHeaders, "Retry-After": String(ipRetry) } },
    );
  }

  const authorization = request.headers.get("authorization");
  const token = authorization?.replace(/^Bearer\s+/i, "");
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!token || !supabaseUrl || !anonKey || !serviceRoleKey) {
    return respond({ code: "MERCHANT-503", error: "Importer is unavailable" }, 503);
  }

  const userClient = createClient(supabaseUrl, anonKey, {
    auth: { autoRefreshToken: false, persistSession: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser(token);
  if (userError || !userData.user || userData.user.is_anonymous) {
    return respond({ code: "MERCHANT-401", error: "Sign in with email first" }, 401);
  }

  let submittedUrl: URL;
  try {
    const rawBody = await request.text();
    if (rawBody.length > 8192) {
      return respond({ code: "MERCHANT-413", error: "Request body is too large" }, 413);
    }
    const body = rawBody ? JSON.parse(rawBody) : null;
    if (!isObject(body) || typeof body.url !== "string") {
      return respond({ code: "MERCHANT-400", error: "A website page URL is required" }, 400);
    }
    submittedUrl = new URL(body.url);
  } catch {
    return respond({ code: "MERCHANT-400", error: "The website page URL is invalid" }, 400);
  }
  if (
    submittedUrl.protocol !== "https:" ||
    submittedUrl.username || submittedUrl.password ||
    (submittedUrl.port && submittedUrl.port !== "443") ||
    await resolvesToBlockedIp(submittedUrl.hostname)
  ) {
    return respond({ code: "MERCHANT-400", error: "Use a public HTTPS page on your verified website" }, 400);
  }

  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: application, error: applicationError } = await serviceClient
    .from("merchant_applications")
    .select("id, website_url, website_verified_at, status, category")
    .eq("owner_id", userData.user.id)
    .maybeSingle();
  if (applicationError) {
    return respond({ code: "MERCHANT-500", error: "Could not load merchant account" }, 500);
  }
  if (
    !application || application.status !== "approved" ||
    !application.website_verified_at || !application.website_url
  ) {
    return respond({ code: "MERCHANT-403", error: "Your store and website must be verified before importing offers" }, 403);
  }

  const registeredUrl = new URL(application.website_url);
  if (
    registeredUrl.protocol !== "https:" ||
    registeredUrl.hostname.toLowerCase() !== submittedUrl.hostname.toLowerCase()
  ) {
    return respond({ code: "MERCHANT-403", error: "The page must be on your verified website" }, 403);
  }

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 10_000);
  let html: string;
  try {
    const response = await fetch(submittedUrl, {
      headers: {
        accept: "text/html",
        "user-agent": "PromoMapMerchantImporter/1.0",
      },
      redirect: "error",
      signal: controller.signal,
    });
    if (!response.ok) {
      return respond({ code: "MERCHANT-502", error: `Website returned HTTP ${response.status}` }, 502);
    }
    if (!(response.headers.get("content-type") ?? "").includes("text/html")) {
      return respond({ code: "MERCHANT-415", error: "The page must be HTML with structured offer data" }, 415);
    }
    const declaredLength = Number(response.headers.get("content-length"));
    if (Number.isFinite(declaredLength) && declaredLength > maxPageBytes) {
      return respond({ code: "MERCHANT-413", error: "The page is too large to import" }, 413);
    }
    if (!response.body) {
      return respond({ code: "MERCHANT-502", error: "The website returned an empty page" }, 502);
    }
    const reader = response.body.getReader();
    const chunks: Uint8Array[] = [];
    let totalBytes = 0;
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      totalBytes += value.byteLength;
      if (totalBytes > maxPageBytes) {
        await reader.cancel();
        return respond({ code: "MERCHANT-413", error: "The page is too large to import" }, 413);
      }
      chunks.push(value);
    }
    const bytes = new Uint8Array(totalBytes);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    html = new TextDecoder().decode(bytes);
  } catch {
    return respond({ code: "MERCHANT-502", error: "Could not fetch the verified website page" }, 502);
  } finally {
    clearTimeout(timeout);
  }

  const rows = extractRows(
    html,
    submittedUrl,
    userData.user.id,
    application.id,
    application.category,
  );
  if (rows.length === 0) {
    return respond({
      imported: 0,
      message: "No promotional Product/Offer structured data was found on this page.",
    });
  }
  const { error: insertError } = await serviceClient
    .from("merchant_offer_submissions")
    .upsert(rows, {
      onConflict: "owner_id,source_url,product_name",
      ignoreDuplicates: true,
    });
  if (insertError) {
    return respond({ code: "MERCHANT-500", error: "Could not queue imported offers for review" }, 500);
  }
  return respond({
    imported: rows.length,
    message: "Offers were queued for review; they are not public until approved.",
  });
});
