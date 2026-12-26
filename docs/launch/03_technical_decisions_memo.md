# Deliverable 3 — Technical Decisions Memo (2-Page Architecture & Cost Comparison)

> **Scope:** Production infrastructure choices, OpenStreetMap tile policy compliance, and security checklist calibrated at **1,000**, **10,000**, and **100,000 Monthly Active Users (MAU)**. All vendor prices beyond free tiers are `[ESTIMATE — verify live pricing pages on deployment month]`.

---

## 1. Option Comparisons & Recommended Stack

### A. Map Tiles Provider *(Critical Policy Check!)*
- **Can we use `tile.openstreetmap.org` in production?** **NO.** The **OpenStreetMap Foundation (OSMF) Tile Usage Policy** states that `tile.openstreetmap.org` is a volunteer-funded resource: production mobile apps without strict custom `User-Agent`, minimum 7-day caching, and non-bulk rules get **throttled or replaced by "Tile Usage Policy Violated" error tiles** without notice, and commercial high-traffic use is discouraged/prohibited.
- **Options Compared:**
  1. **`OpenFreeMap` (`tiles.openfreemap.org` — current dev style)** — Free vector tiles (`Positron` / `Dark`), clean Apple-Maps-like look, zero API key needed. **Risk:** Community-run free service with no paid SLA; heavy 100k MAU traffic could be rate-limited or require self-hosting/donation.
  2. **`Protomaps` (Self-hosted `.pmtiles` Romania extract on Cloudflare R2)** — Single ~300 MB vector extract for all of Romania served via CDN with HTTP range requests (`$0` egress on Cloudflare R2 + free Workers tier up to 100k req/day).
  3. **`MapTiler Cloud` / `Stadia Maps`** — Commercial SLA, MapLibre native SDK compatible, generous free tier (`~100k tile requests/mo` `[UNVERIFIED exact current quota]`).
- **Recommendation:** Use **`OpenFreeMap`** ONLY for development/closed beta (`< 1,000 MAU`), and ship **configurable remote `MAP_STYLE_URL`** backed by **`MapTiler` Free/Flex** at launch (`1k–10k MAU`) migrating to **self-hosted Romania `PMTiles` on Cloudflare R2** above `25k MAU` so map costs stay near zero and immune to third-party limits. Keep **`© OpenStreetMap contributors`** attribution visible in-app (already implemented in `MapScreen`).

### B. Core Backend, Push, Telemetry & Messaging
| Capability | Options Compared | Recommendation | Why |
|---|---|---|---|
| **Database & Auth** | Supabase Postgres/PostGIS vs Firebase Firestore vs custom VPS | **Supabase (EU region `eu-central-1`)** | Already built with PostGIS spatial queries, `promotions_near` RPC (`p95 = 28.4 ms` on 100k rows), RLS policies, and `delete_my_account`. |
| **Push Notifications** | Firebase Cloud Messaging (FCM + APNs bridge) vs OneSignal vs raw APNs | **FCM + Apple APNs (via Supabase `dispatch-push`)** | Zero per-notification cost at all scales; matches existing `push_registration_repository.dart` & Edge Function. |
| **Analytics** | Self-hosted `analytics_events` in Supabase + opt-in consent vs PostHog Cloud vs GA4/Firebase | **Opt-in `analytics_events` (`0` extra SDK weight) at 1k–10k; add PostHog EU free tier at >10k** | Preserves strict GDPR opt-in erasure (`set_telemetry_consent` RPC) with zero third-party ad trackers (clean Apple Privacy Label). |
| **Crash Reporting** | **Sentry (`de.sentry.io` EU)** vs Firebase Crashlytics | **Sentry EU** (with `Share anonymous diagnostics` opt-in gate) | Unified Flutter + Python ingestion + Edge Function alerting on one EU dashboard; 5k errors/mo free tier `[ESTIMATE]`. |
| **Feature Flags & Remote Config** | **Supabase `launch_config` JSON endpoint + bundled defaults** vs Firebase Remote Config | **Supabase JSON config (extending `LaunchConfig`)** | Single source of truth already parsed by `mobile/lib/core/launch_config.dart`; zero extra SDK dependency. |
| **Forced-Update Mechanism** | Store API polling vs **`min_app_version` check in `LaunchConfig` + `AppConfig.appVersion`** | **`min_app_version` gate (implemented in `launch_config.dart` & `app.dart`)** | Reversibly blocks broken legacy versions cleanly with zero external dependency. |
| **Transactional Email** | **Resend** vs Postmark vs Amazon SES | **Resend (EU/domain DKIM)** | Free tier covers up to ~3,000 waitlist/auth/ops emails/month `[ESTIMATE]`; trivially replaceable via SMTP. |
| **Error Alerting** | **Sentry Alerts -> Email/Telegram/Discord webhook** + Supabase DB webhook (`ingestion_runs` alerts) | **Sentry Alerts + Ingestion Webhook** | Immediately notifies on `ALERT-ZERO-RESULTS`, `ALERT-DROP-50PCT`, Edge Function 5xx, or cost spikes. |

---

## 2. Estimated Monthly Infrastructure Cost by Scale (`[ESTIMATE — verify live pricing]`)

| Line Item | **1,000 MAU** (Pilot / Launch) | **10,000 MAU** (North-West RO) | **100,000 MAU** (National RO) |
|---|---|---|---|
| **Map Tiles** (`MapTiler` -> `R2 PMTiles`) | `0 €` (OpenFreeMap / Free Tier) | `0–25 €` (R2 PMTiles or MapTiler Flex) | `25–150 €` (Romania PMTiles on Cloudflare R2 + CDN) |
| **Supabase (DB, Auth, Edge)** | `0 €` (Free tier) or `23 €` (`$25 Pro` for zero pause + daily backups) | `23–45 €` (Pro + compute) | `90–250 €` (Pro + read/compute + egress `[ESTIMATE]`) |
| **Push Notifications (`FCM + APNs`)** | `0 €` | `0 €` | `0 €` |
| **Analytics & Crash (`Sentry EU` / `PostHog EU`)** | `0 €` (Free tiers) | `0 €` (Free tiers) | `25–80 €` (`Team` tier if >5k errors/1M events `[ESTIMATE]`) |
| **Email (`Resend`) & Waitlist Hosting (`CF Pages`)** | `0 €` | `0 €` | `18 €` (`$20/mo` Pro `[ESTIMATE]`) |
| **AI Model Calls (Fallback Flyer Extraction)** | `5–10 €` (`max_eur_per_run` guard) | `10–25 €` | `20–50 €` (runs per chain, **not** per user!) |
| **Estimated Monthly Total** | **`~5 – 33 € / mo` (`25–165 RON`)** | **`~33 – 95 € / mo` (`165–475 RON`)** | **`~178 – 548 € / mo` (`890–2,740 RON`)** |

*(Key unit-economics advantage: AI ingestion & map catalogs scale with **number of chains/cities**, NOT linear MAU!)*

---

## 3. Production Security Checklist

| Area | Check / Requirement | Current Code Status | Pre-Launch Action |
|---|---|---|---|
| **1. Row Level Security (RLS)** | Verify every public table (`promotions`, `stores`, `saved_promotions`, `watchlists`, `reports`, `merchant_applications`, `analytics_events`) enforces least privilege (`pgTAP` verified). | **Verified** (`88` pgTAP assertions in `supabase/tests/schema.test.sql`) | Re-run `supabase db diff` + `node supabase/tests/run-schema-tests.mjs` on **Production** project after migration. |
| **2. Secret Handling** | Zero `SUPABASE_SERVICE_ROLE_KEY`, `RESEND_API_KEY`, or `PROMOMAP_ANTHROPIC_API_KEY` inside Flutter bundle, `assets/`, or git history. | **Enforced** (`mobile/lib/core/config.dart` uses `anon` key only) | Scan release `.apk`/`.ipa` strings with `strings app-release.apk \| grep -i service_role` before every release; rotate keys cleanly in CI secrets. |
| **3. Rate Limits & Abuse Control** | Throttle `reports`, `merchant_applications`, `promotions_near`, waitlist form (`Turnstile`/honeypot), and Edge Functions (`dispatch-push`). | **Partial** (`promotions_near` cached by 500 m geohash + 10 min TTL; 3-report threshold) | Enable Cloudflare WAF/Turnstile on waitlist form + Supabase Auth email rate limits (`5/hr`) + Postgres RPC per-user report limit (`<= 10/day`). |
| **4. Dependency Scanning** | Weekly automated check for Flutter `pubspec.lock`, Python packages, and Node `supabase/tests`. | **Partial** (lockfiles committed) | Enable **Dependabot** + `flutter pub outdated`, `pip-audit`, `npm audit` in GitHub Actions CI. |
| **5. Basic Penetration Check (Pre-Beta)** | Test: (a) IDOR on another user's `saved_promotions` / `watchlists` via `anon` + `user2` JWT, (b) unauthenticated admin RPC calls (`review_ingested_promotion`, `takedown_chain`), (c) malicious redirect/URL in `source_url` / `merchant` JSON-LD, (d) SQL/HTML injection in search & report fields. | **Covered in schema tests** | Run 2-hour manual Burp/curl check against **Staging** Supabase URL before store submission; document pass/fail. |
| **6. Incident Response Plan** | Key rotation playbook (<30 min), chain takedown (`takedown_chain` <15 min), forced update via `min_app_version`, PITR restore drill. | **Documented** | Perform 1 staging DB backup restore drill before launch day. |

---

## 3 Decisions You Must Make Before Week 5 (Technical Decisions Memo)
1. **Confirm paying `$25/mo` Supabase Pro from Month 3 launch (`prohibits free-tier project pausing` + enables daily backups) vs free tier only during closed beta?**  
   *Blocks:* Staging-to-production DB cutover and automated backup/restore drill.
2. **Choose primary production map tile style (`MapTiler Free/Flex` vs self-hosted Romania `.pmtiles` on Cloudflare R2) before submitting App Store/Play Store builds?**  
   *Blocks:* Setting remote `MAP_STYLE_URL` and finalizing `User-Agent` / tile caching policy compliance.
3. **Require `Sentry EU` integration in v1.0 mobile build or wait until post-pilot v1.1?**  
   *Blocks:* Adding `sentry_flutter` dependency + updating Apple/Google Privacy Nutrition Labels (`anonymous crash logs`).
