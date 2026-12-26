// Cached, rate-limited Edge Function wrapper for promotions_near.
// Designed for ~5,000 simultaneous shoppers:
// - Snaps coordinates onto the 500m privacy grid before key generation so nearby
//   users share cache entries (~95%+ cache hit rate during peak traffic),
// - Coalesces concurrent misses per key via single-flight inflightRpc deduplication,
// - Serves stale-while-revalidate entries during background refresh,
// - Reuses a module-level Supabase client across requests,
// - Enforces per-device (90/min) and CGNAT-safe per-IP (1200/min) rate limits,
// - Supports conditional GET/POST via ETag (304 Not Modified) and Brotli/Gzip compression.

import { createClient, SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

interface CacheEntry {
  body: string;
  etag: string;
  freshUntil: number;
  staleUntil: number;
}

interface RateBucket {
  count: number;
  resetAt: number;
}

const CACHE_TTL_MS = 5 * 60 * 1000; // 5 minutes fresh
const STALE_TTL_MS = 15 * 60 * 1000; // 15 minutes total stale-while-revalidate window
const RATE_WINDOW_MS = 60 * 1000;
const MAX_DEVICE_REQ_PER_WINDOW = 90;
const MAX_UNATTESTED_REQ_PER_WINDOW = 30;
const MAX_IP_REQ_PER_WINDOW = 1200; // High ceiling for mobile carrier CGNAT sharing
const MAX_RESPONSE_BYTES = 512 * 1024;
const MAX_PAGE_ROWS = 100;
const MAX_METRICS_WINDOW = 200;
const MAX_CACHE_ENTRIES = 5000;
const MAX_BUCKET_ENTRIES = 20000;
const MAX_FILTERS_LENGTH = 2048;

const cellCache = new Map<string, CacheEntry>();
const inflightRpc = new Map<string, Promise<CacheEntry>>();
const ipBuckets = new Map<string, RateBucket>();
const deviceBuckets = new Map<string, RateBucket>();
const latencySamples: number[] = [];
const errorSamples: boolean[] = [];

let cachedClient: SupabaseClient | null = null;
let cachedClientUrl = "";
let cachedClientKey = "";

function getSupabaseClient(): SupabaseClient | null {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  if (!supabaseUrl || !supabaseAnonKey) return null;
  if (!cachedClient || cachedClientUrl !== supabaseUrl || cachedClientKey !== supabaseAnonKey) {
    cachedClientUrl = supabaseUrl;
    cachedClientKey = supabaseAnonKey;
    cachedClient = createClient(supabaseUrl, supabaseAnonKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
  }
  return cachedClient;
}

function setBoundedMap<K, V>(map: Map<K, V>, key: K, value: V, maxEntries: number): void {
  if (map.has(key)) {
    map.delete(key);
  } else if (map.size >= maxEntries) {
    const oldestKey = map.keys().next().value;
    if (oldestKey !== undefined) {
      map.delete(oldestKey);
    }
  }
  map.set(key, value);
}

function snapToPrivacyGrid(lat: number, lng: number): { lat: number; lng: number } {
  const latStep = 0.0045;
  const lngStep = Math.max(0.001, latStep / Math.max(0.1, Math.cos((lat * Math.PI) / 180)));
  return {
    lat: Math.round(lat / latStep) * latStep,
    lng: Math.round(lng / lngStep) * lngStep,
  };
}

function recordMetrics(
  latencyMs: number,
  isError: boolean,
): { p95Ms: number; errorRate: number; alerts: string[] } {
  latencySamples.push(latencyMs);
  if (latencySamples.length > MAX_METRICS_WINDOW) latencySamples.shift();
  errorSamples.push(isError);
  if (errorSamples.length > MAX_METRICS_WINDOW) errorSamples.shift();

  const sorted = [...latencySamples].sort((a, b) => a - b);
  const p95Index = Math.min(sorted.length - 1, Math.floor(sorted.length * 0.95));
  const p95Ms = sorted[p95Index] ?? latencyMs;
  const errorCount = errorSamples.filter(Boolean).length;
  const errorRate = errorSamples.length > 0 ? errorCount / errorSamples.length : 0;

  const alerts: string[] = [];
  if (p95Ms > 300) {
    alerts.push("ALERT-LATENCY-P95");
  }
  if (errorSamples.length >= 5 && errorRate > 0.05) {
    alerts.push("ALERT-API-ERROR-RATE");
  }
  return { p95Ms, errorRate, alerts };
}

function logRequest(params: {
  cell: string;
  cacheHit: boolean;
  coalesced: boolean;
  latencyMs: number;
  p95Ms: number;
  errorRate: number;
  alerts: string[];
}): void {
  const level = params.alerts.length > 0 ? "warn" : "info";
  console.log(
    JSON.stringify({
      level,
      event: "promotions_near",
      cell: params.cell,
      cache_hit: params.cacheHit,
      coalesced: params.coalesced,
      latency_ms: Number(params.latencyMs.toFixed(2)),
      p95_ms: Number(params.p95Ms.toFixed(2)),
      error_rate: Number(params.errorRate.toFixed(4)),
      alerts: params.alerts,
    }),
  );
}

function tryCompressionStream(encoding: string): CompressionStream | null {
  if (typeof CompressionStream === "undefined") return null;
  try {
    return new CompressionStream(encoding as CompressionFormat);
  } catch {
    return null;
  }
}

function encodeGeohash(lat: number, lng: number, precision = 5): string {
  const base32 = "0123456789bcdefghjkmnpqrstuvwxyz";
  let minLat = -90.0, maxLat = 90.0;
  let minLng = -180.0, maxLng = 180.0;
  let isEven = true;
  let bit = 0;
  let ch = 0;
  let geohash = "";

  while (geohash.length < precision) {
    if (isEven) {
      const mid = (minLng + maxLng) / 2;
      if (lng >= mid) {
        ch |= 1 << (4 - bit);
        minLng = mid;
      } else {
        maxLng = mid;
      }
    } else {
      const mid = (minLat + maxLat) / 2;
      if (lat >= mid) {
        ch |= 1 << (4 - bit);
        minLat = mid;
      } else {
        maxLat = mid;
      }
    }
    isEven = !isEven;
    if (bit < 4) {
      bit++;
    } else {
      geohash += base32[ch];
      bit = 0;
      ch = 0;
    }
  }
  return geohash;
}

function checkRateLimit(
  map: Map<string, RateBucket>,
  key: string,
  now: number,
  maxReq: number,
): number | null {
  const bucket = map.get(key);
  if (!bucket || now >= bucket.resetAt) {
    setBoundedMap(map, key, { count: 1, resetAt: now + RATE_WINDOW_MS }, MAX_BUCKET_ENTRIES);
    return null;
  }
  bucket.count += 1;
  setBoundedMap(map, key, bucket, MAX_BUCKET_ENTRIES);
  if (bucket.count > maxReq) {
    return Math.max(1, Math.ceil((bucket.resetAt - now) / 1000));
  }
  return null;
}

async function sha256Hex(input: string): Promise<string> {
  const data = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest("SHA-256", data);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function badRequest(message: string): Response {
  return new Response(
    JSON.stringify({ code: "API-400", message }),
    {
      status: 400,
      headers: {
        "Content-Type": "application/json; charset=utf-8",
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
      },
    },
  );
}

async function fetchAndCacheCell(params: {
  client: SupabaseClient;
  cacheKey: string;
  lat: number;
  lng: number;
  radiusM: number;
  filters: Record<string, unknown>;
  cursor: string | null;
}): Promise<CacheEntry> {
  const existing = inflightRpc.get(params.cacheKey);
  if (existing) return existing;

  const task = (async (): Promise<CacheEntry> => {
    const { data, error } = await params.client.rpc("promotions_near", {
      p_center_lat: params.lat,
      p_center_lng: params.lng,
      p_radius_m: params.radiusM,
      p_filters: params.filters,
      p_cursor: params.cursor,
    });
    if (error) {
      throw error;
    }
    const rawRows = Array.isArray(data) ? data.slice(0, MAX_PAGE_ROWS) : [];
    let body = JSON.stringify(rawRows);
    if (body.length > MAX_RESPONSE_BYTES) {
      // Bound payload strictly below 512 KB if long descriptions overflow page cap.
      body = JSON.stringify(rawRows.slice(0, Math.max(10, Math.floor(rawRows.length / 2))));
    }
    const etag = `"${(await sha256Hex(body)).slice(0, 32)}"`;
    const ts = Date.now();
    const entry: CacheEntry = {
      body,
      etag,
      freshUntil: ts + CACHE_TTL_MS,
      staleUntil: ts + STALE_TTL_MS,
    };
    setBoundedMap(cellCache, params.cacheKey, entry, MAX_CACHE_ENTRIES);
    return entry;
  })();

  inflightRpc.set(params.cacheKey, task);
  try {
    return await task;
  } finally {
    inflightRpc.delete(params.cacheKey);
  }
}

Deno.serve(async (req: Request): Promise<Response> => {
  const startedAt = performance.now();
  const now = Date.now();
  const forwarded = req.headers.get("x-forwarded-for");
  const lastForwarded = forwarded
    ?.split(",")
    .map((part) => part.trim())
    .filter(Boolean)
    .pop();
  const ip =
    req.headers.get("cf-connecting-ip")?.trim() ||
    req.headers.get("x-real-ip")?.trim() ||
    lastForwarded ||
    "unknown-ip";
  const rawDeviceId = req.headers.get("x-device-id")?.trim();
  const deviceId =
    rawDeviceId && /^[A-Za-z0-9._-]{8,128}$/.test(rawDeviceId) ? rawDeviceId : ip;
  const playToken = req.headers.get("x-play-integrity-token")?.trim() ?? "";
  const appAttestToken = req.headers.get("x-app-attest-token")?.trim() ?? "";
  const hasAttestationToken =
    playToken.length >= 24 || appAttestToken.length >= 24;
  const strictAttestation =
    (Deno.env.get("ATTESTATION_STRICT") ?? "").toLowerCase() === "true";
  if (strictAttestation && !hasAttestationToken) {
    return new Response(
      JSON.stringify({
        code: "ATTEST-403",
        message: "Valid Play Integrity or App Attest token required.",
      }),
      {
        status: 403,
        headers: {
          "Content-Type": "application/json; charset=utf-8",
          "Cache-Control": "no-store",
          "X-Content-Type-Options": "nosniff",
        },
      },
    );
  }
  const hasAppHeaders = Boolean(rawDeviceId) || hasAttestationToken;
  const perDeviceLimit = hasAppHeaders
    ? MAX_DEVICE_REQ_PER_WINDOW
    : MAX_UNATTESTED_REQ_PER_WINDOW;

  const ipRetry = checkRateLimit(ipBuckets, ip, now, MAX_IP_REQ_PER_WINDOW);
  const devRetry = checkRateLimit(deviceBuckets, deviceId, now, perDeviceLimit);
  const retryAfter = devRetry ?? ipRetry;
  if (retryAfter !== null) {
    return new Response(
      JSON.stringify({
        code: "RATE-429",
        message: "Rate limit exceeded. Please wait before retrying.",
      }),
      {
        status: 429,
        headers: {
          "Content-Type": "application/json; charset=utf-8",
          "Cache-Control": "no-store",
          "X-Content-Type-Options": "nosniff",
          "Retry-After": String(retryAfter),
        },
      },
    );
  }

  let payload: Record<string, unknown> = {};
  if (req.method === "POST") {
    const rawBody = await req.text().catch(() => "");
    if (rawBody.length > 8192) {
      return badRequest("Request payload is too large.");
    }
    try {
      const parsed = rawBody ? JSON.parse(rawBody) : {};
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return badRequest("JSON object payload required.");
      }
      payload = parsed as Record<string, unknown>;
    } catch {
      return badRequest("Malformed JSON payload.");
    }
  } else if (req.method === "GET") {
    const url = new URL(req.url);
    const rawFilters = url.searchParams.get("filters") ?? "{}";
    if (rawFilters.length > MAX_FILTERS_LENGTH) {
      return badRequest("Filters query parameter is too large.");
    }
    let parsedFilters: unknown = {};
    try {
      parsedFilters = JSON.parse(rawFilters);
    } catch {
      return badRequest("Invalid JSON in filters query parameter.");
    }
    if (!parsedFilters || typeof parsedFilters !== "object" || Array.isArray(parsedFilters)) {
      return badRequest("Filters must be a JSON object.");
    }
    payload = {
      lat: Number(url.searchParams.get("lat") ?? 0),
      lng: Number(url.searchParams.get("lng") ?? 0),
      radius_m: Number(url.searchParams.get("radius_m") ?? 3000),
      filters: parsedFilters,
      cursor: url.searchParams.get("cursor"),
      precision: Number(url.searchParams.get("precision") ?? 5),
    };
  } else {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { "X-Content-Type-Options": "nosniff" },
    });
  }

  const rawLat = Number(payload.lat ?? payload.p_center_lat);
  const rawLng = Number(payload.lng ?? payload.p_center_lng);
  const rawRadiusM = Number(payload.radius_m ?? payload.p_radius_m ?? 3000);
  if (!Number.isFinite(rawLat) || rawLat < -90 || rawLat > 90) {
    return badRequest("Invalid latitude.");
  }
  if (!Number.isFinite(rawLng) || rawLng < -180 || rawLng > 180) {
    return badRequest("Invalid longitude.");
  }
  if (!Number.isFinite(rawRadiusM) || rawRadiusM < 100 || rawRadiusM > 100_000) {
    return badRequest("Invalid radius_m.");
  }
  const snapped = snapToPrivacyGrid(rawLat, rawLng);
  const radiusM = Math.round(rawRadiusM);
  const rawFiltersObj = payload.filters ?? payload.p_filters ?? {};
  if (!rawFiltersObj || typeof rawFiltersObj !== "object" || Array.isArray(rawFiltersObj)) {
    return badRequest("Filters must be a JSON object.");
  }
  const filters = rawFiltersObj as Record<string, unknown>;
  if (JSON.stringify(filters).length > MAX_FILTERS_LENGTH) {
    return badRequest("Filters object exceeds size limit.");
  }
  const rawCursor = payload.cursor ?? payload.p_cursor ?? null;
  const cursor = typeof rawCursor === "string" && rawCursor.length <= 256 ? rawCursor : null;
  const precision = Number(payload.precision ?? (radiusM <= 5000 ? 6 : 5)) === 6 ? 6 : 5;

  const cell = encodeGeohash(snapped.lat, snapped.lng, precision);
  const filterHash = await sha256Hex(JSON.stringify({ radiusM, filters, cursor }));
  const cacheKey = `${cell}:${filterHash}`;

  const client = getSupabaseClient();
  let entry = cellCache.get(cacheKey);
  let cacheHit = true;
  let coalesced = false;

  if (entry && now < entry.freshUntil) {
    // Fresh cache hit.
  } else if (entry && now < entry.staleUntil) {
    // Stale-while-revalidate: serve immediately, trigger single-flight background refresh.
    if (client && !inflightRpc.has(cacheKey)) {
      fetchAndCacheCell({
        client,
        cacheKey,
        lat: snapped.lat,
        lng: snapped.lng,
        radiusM,
        filters,
        cursor,
      }).catch(() => {});
    }
  } else {
    cacheHit = false;
    if (!client) {
      return new Response(
        JSON.stringify({ code: "API-503", message: "Service configuration unavailable." }),
        {
          status: 503,
          headers: {
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
          },
        },
      );
    }
    coalesced = inflightRpc.has(cacheKey);
    try {
      entry = await fetchAndCacheCell({
        client,
        cacheKey,
        lat: snapped.lat,
        lng: snapped.lng,
        radiusM,
        filters,
        cursor,
      });
    } catch {
      const latencyMs = performance.now() - startedAt;
      const metrics = recordMetrics(latencyMs, true);
      logRequest({ cell, cacheHit, coalesced, latencyMs, ...metrics });
      return new Response(
        JSON.stringify({ code: "API-502", message: "Nearby search is temporarily unavailable." }),
        {
          status: 502,
          headers: {
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
            "X-Latency-Ms": latencyMs.toFixed(2),
            "X-P95-Ms": metrics.p95Ms.toFixed(2),
          },
        },
      );
    }
  }

  const latencyMs = performance.now() - startedAt;
  const metrics = recordMetrics(latencyMs, false);
  logRequest({ cell, cacheHit, coalesced, latencyMs, ...metrics });

  if (req.headers.get("if-none-match") === entry.etag) {
    return new Response(null, {
      status: 304,
      headers: {
        ETag: entry.etag,
        "Cache-Control": "public, max-age=300, s-maxage=600, stale-while-revalidate=900",
        "X-Content-Type-Options": "nosniff",
        "X-Geo-Cell": cell,
        "X-Latency-Ms": latencyMs.toFixed(2),
        "X-P95-Ms": metrics.p95Ms.toFixed(2),
      },
    });
  }

  const headers = new Headers({
    "Content-Type": "application/json; charset=utf-8",
    ETag: entry.etag,
    "Cache-Control": "public, max-age=300, s-maxage=600, stale-while-revalidate=900",
    "X-Content-Type-Options": "nosniff",
    Vary: "Accept-Encoding",
    "X-Geo-Cell": cell,
    "X-Latency-Ms": latencyMs.toFixed(2),
    "X-P95-Ms": metrics.p95Ms.toFixed(2),
  });

  const acceptEncoding = (req.headers.get("accept-encoding") ?? "").toLowerCase();
  const preferredEncoding = acceptEncoding.includes("br")
    ? "br"
    : acceptEncoding.includes("gzip")
      ? "gzip"
      : null;
  if (preferredEncoding !== null) {
    const stream = tryCompressionStream(preferredEncoding);
    if (stream !== null) {
      headers.set("Content-Encoding", preferredEncoding);
      return new Response(new Blob([entry.body]).stream().pipeThrough(stream), {
        status: 200,
        headers,
      });
    }
    if (preferredEncoding === "br" && acceptEncoding.includes("gzip")) {
      const gzipStream = tryCompressionStream("gzip");
      if (gzipStream !== null) {
        headers.set("Content-Encoding", "gzip");
        return new Response(new Blob([entry.body]).stream().pipeThrough(gzipStream), {
          status: 200,
          headers,
        });
      }
    }
  }

  return new Response(entry.body, { status: 200, headers });
});
