# PromoMap Operations & Release Runbook (`RUNBOOK.md`)

**Target Launch Area:** Satu Mare & North-West Romania (`Satu Mare`, `Baia Mare`, `Cluj-Napoca`)  
**Halt & Revert SLA:** `< 15 minutes` · **Moderation SLA:** `< 24 hours` · **Triage SLA:** `<= 3 days`

---

## 1. Staged Release Schedule & Promotion Gates

| Stage | Platform Channel | Minimum Dwell | Exit Criteria Before Advancing |
|---|---|---|---|
| **1. Internal Testing** | Play Internal Track & TestFlight Internal | `3 days` | `0` P0 crashes, deep links (`/p/<id>`) & offline seed load cleanly, export/delete account verified end-to-end. |
| **2. Closed Beta** | Play Closed Track & TestFlight External | `14 days` (min `12+` testers) | Crash-free `>= 99.5%`, physical-device TalkBack/VoiceOver script passed, `100` reviewed offers at `>= 95%` accuracy. |
| **3. Public 5%** | Play Staged `5%` · App Store Phased (`Day 1: 1% -> Day 2: 2% -> 5%`) | `48 hours` | All Stop Rules green (`< 5` reports / 1k views, API `p95 < 300 ms`, API error rate `< 1%`). |
| **4. Public 20%** | Play Staged `20%` · App Store Phased | `48 hours` | Crash-free `>= 99%`, ANR `< 0.5%`, daily cost `< 50%` daily cap, zero stale chains `> 48h`. |
| **5. Public 50%** | Play Staged `50%` · App Store Phased | `72 hours` | Review queue oldest item `< 24h`, no unresolved privacy/takedown issues. |
| **6. Public 100%** | Full Release | Ongoing | Weekly ops cadence + automated phone alerts active. |

---

## 2. Written Stop Rules (Immediate Halt Trigger)

Halt the rollout immediately if **ANY** single condition breaches:
- **Crash-free sessions:** `< 99.0%`
- **Android ANR rate:** `> 0.5%`
- **API / Edge error rate (`5xx`):** `> 2.0%`
- **User inaccuracy / abuse reports:** `> 5` reports per `1,000` promotion views (`ops_alerts()` emits `ALERT-HIGH-REPORT-RATE`)
- **Privacy / Data incident:** Any unauthorized data access, exact coordinate leak in logs, or deletion failure

### Fast Rollback (< 15 Minutes)
1. **Store Halt (< 2 min):** Click **Halt rollout** in Google Play Console and **Pause phased release** in App Store Connect.
2. **Remote App Mitigation Without Store Update (< 3 min):**
   ```sql
   -- Trigger maintenance notice &/or disable a broken feature flag immediately:
   select public.admin_set_remote_config(
     '1.0.0',
     '{"smart_basket": false, "merchant_portal": false, "watchlist_alerts": true, "satellite_map": false}'::jsonb,
     '{"enabled": true, "level": "warning", "message": "PromoMap is refreshing live offers. Check back shortly.", "action_url": "https://promomap.ro/status.html"}'::jsonb
   );
   ```
3. **Force Update Floor (if broken client must be blocked):** Increase `p_min_app_version` (e.g. `'1.0.1'`) via `admin_set_remote_config(...)` — old clients immediately render the friendly update screen (`app.dart`).
4. **Revert Bad Ingestion Batch (< 3 min):**
   ```bash
   PYTHONPATH=scripts python3 -m promo_ingest --config sources.romania.json rollback-run <RUN_UUID> --reason "Bad batch"
   ```
5. **Kill One Chain Immediately (< 2 min):**
   ```bash
   PYTHONPATH=scripts python3 -m promo_ingest --config sources.romania.json takedown <chain-slug>
   ```
   *(Calls `public.takedown_chain(...)`: sets `chains.enabled = false`, expires all active/review promotions for that chain, refreshes `active_promotions` materialized view immediately.)*

---

## 3. Hard Spending Controls & Shed Order (`50% / 80% / 100%`)

| System | Monthly Baseline Budget | Alert Thresholds | Hard Technical Cap / Kill Switch |
|---|---|---|---|
| **Map Tiles** (`OpenFreeMap` -> `MapTiler`/R2 `.pmtiles`) | `$0` (Beta) / `$25` | `50%`, `80%`, `100%` billing webhooks | Toggle `satellite_map: false` via `admin_set_remote_config`; point `MAP_STYLE_URL` to Cloudflare R2 static `.pmtiles` CDN. |
| **Supabase Database & Edge** | `$25` (Pro) | `50%` ($12.50), `80%` ($20), `100%` ($25) | `promotions-near` caps at `100` rows, `512 KB`, `90 req/min` device (`30/min` unattested), `1200/min` IP (`429 + Retry-After`). |
| **CDN & Hosting** (`web/site`) | `$0–$10` | `50%`, `80%`, `100%` | Static HTML (`Cache-Control: public, max-age=300`), zero server compute. |
| **Model / OCR Calls** (`flyer.py`) | `2.00 €/run` | `50%`, `80%`, `100%` per run | **`PROMOMAP_MODEL_KILL_SWITCH=1`** halts all Anthropic calls (`INGEST-402`) + `max_eur_per_run` hard ceiling. |

**Graceful Degradation Order if 100% Cap Is Approaching:**
1. Set `PROMOMAP_MODEL_KILL_SWITCH=1` (keep JSON-LD & HTML/VTEX adapters running at zero AI cost).
2. Turn off `satellite_map` and `merchant_portal` via `admin_set_remote_config()`.
3. Enable `ATTESTATION_STRICT=true` on `promotions-near` Edge Function to drop unattested scraper traffic.
4. Keep read-only bundled verified catalog fallback active with `maintenance_banner` enabled.

---

## 4. Database Migrations & Backup Restore Drill

- **Forward Migrations:** Ordered SQL scripts in `supabase/migrations/202611110001` through `202611190004_launch_readiness.sql`.
- **Reversibility / Rollback Path:** Feature-level changes (remote config flags, `ingestion_run_id` batch expiry via `rollback_ingestion_run`, chain `takedown_chain`) reverse without schema drops. Before applying any destructive DDL in production, take a logical pre-deploy dump (`pg_dump --schema=public --no-owner`) and keep down-SQL tested on staging.
- **Measured Fresh-DB Restore Drill (Local PostGIS/PGlite):** Running `time node supabase/tests/run-schema-tests.mjs` restored all 14 migrations cleanly from empty DB + PostGIS extensions and passed **127/127 pgTAP assertions** in **`3.006s`** wall time.
- **Hosted Supabase PITR Drill (Required before 5% public):** Trigger Supabase Dashboard → Restore PITR into staging project, run `select public.ops_dashboard_metrics();`, and log elapsed minutes in `LAUNCH_READINESS.md`.

---

## 5. Phone Alert Definitions & Monitoring Dashboards

Run `select public.ops_alerts();` and `select public.ops_dashboard_metrics();` every 15 minutes via scheduled GitHub Action / monitoring worker forwarding critical/warning JSON payloads to Pushover / PagerDuty / Slack mobile push:
- `ALERT-API-P95` / `ALERT-API-ERROR-RATE`: Emitted by `promotions-near` when `p95 > 300 ms` or error rate `> 5%`.
- `ALERT-ZERO-RESULTS` / `ALERT-DROP-50PCT`: Emitted by `scripts/promo_ingest/pipeline.py` when a chain returns 0 offers or `> 50%` drop.
- `ALERT-FRESHNESS-48H`: Emitted by `ops_alerts()` if any enabled chain lacks an active verified offer within `48h`.
- `ALERT-REVIEW-SLA-24H`: Emitted by `ops_alerts()` if any auto-hidden/reported offer waits `> 24h` in review.
- `ALERT-HIGH-REPORT-RATE`: Emitted by `ops_alerts()` if reports exceed `5 / 1,000` views in `24h`.
- Cloud Billing / Backup / Key Expiry Alerts: Configured in Supabase billing (`50%/80%/100%`), Apple Push APNs / Play Keystore expiry calendar (`T-30d` reminder).

---

## 6. First-Week Launch Checklist (Day 0 to Day 7)

| Day | Morning Check (09:00 EET) | Escalation Trigger | Emergency Contact |
|---|---|---|---|
| **Day 0 (Launch)** | Verify `ops_dashboard_metrics()`, test `/p/<id>` deep link, verify `5%` rollout enabled. | Crash-free `< 99%`, `5xx > 2%`, or privacy report | Founder / On-call Eng (`support@promomap.ro`) |
| **Day 1–2 (`5%`)** | Inspect Crashlytics/Supabase logs (`PrivacyLogSanitizer`: confirm 0 coordinate leaks), review queue `< 24h`. | `ALERT-API-P95` or `ALERT-HIGH-REPORT-RATE` | On-call Eng -> Halt Rollout |
| **Day 3–4 (`20%`)** | Check billing burn `< 50%`, check chain freshness (`ALERT-FRESHNESS-48H`), triage inbox (`<= 3 days`). | Chain scraper layout broken (`ALERT-ZERO-RESULTS`) | Data Ops -> Fix source / `takedown` |
| **Day 5–6 (`50%`)** | Review 50 random live prices for `>= 95%` accuracy; audit moderation appeals. | Accuracy `< 95%` or brigade flag | Catalog Ops -> `rollback-run` |
| **Day 7 (`100%`)** | Review Day-7 retention, notification opt-in/open rate, expand or stabilize. | Any Stop Rule breach | Founder -> Halt & post Status notice |

### Status Page Incident Template (`web/site/status.html` + `maintenance_banner`)
> **[Investigating / Identified / Resolved] — [Timestamp EET]:** We detected `[brief issue description, e.g., elevated latency / outdated flyer prices for Chain X]`. Affected deals have been temporarily paused while we verify fresh data. User location privacy and accounts remain unaffected. Next update at `[HH:MM EET]`.
