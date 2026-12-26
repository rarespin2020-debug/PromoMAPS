# Deliverable 5 — Operations Pack (`Weekly Ops, Incident Runbooks, Support, Moderation & Metrics`)

---

## 1. Weekly Operations Calendar (~`4.5 – 6.0 hours / week` `[ESTIMATE]`)

| Day | Task | Concrete Steps | Est. Time `[ESTIMATE]` |
|---|---|---|---|
| **Mon AM** (09:00) | **Lidl Flyer Cycle + Review Queue** | Check automated Lidl Monday ingestion run; review pending merchant & flagged deals (`Settings -> Review store offers`); clear backlog `< 24h`. | `45 min` |
| **Tue AM** (09:00) | **Chain Source & `robots.txt` Check** | Run `python3 scripts/promo_ingest_cli.py --config sources.romania.json check-robots`; verify 0 unexpected blocks or layout shifts. | `20 min` |
| **Wed AM** (10:00) | **Kaufland / Carrefour / Penny Flyer Cycle** | Verify Wednesday leaflet refresh counts; spot-check top 25 deals against official `.ro` flyers (`actualise_promotions` expired = `0`). | `60 min` |
| **Thu AM** (09:30) | **Mega Image Cycle + Accuracy Audit Sample** | Spot-check **25 active promotions** (`100/month`) vs live websites/store receipts for price, unit, and end date; aim `>= 95%` accuracy. | `60 min` |
| **Fri AM** (09:30) | **Expiry Check, Cost Check & Support Inbox** | Run `public.freshness_dashboard()`; verify zero deals `> 7d` old; check Sentry / Supabase / Anthropic `max_eur_per_run` spend; reply to support/press emails. | `45 min` |
| **Sat / Daily (10m)** | **Triage Urgent Reports / Takedowns** | Scan `support@[DOMAIN].ro` + 3-report auto-hide alerts; trigger `takedown` in `< 24h` if any retailer requests removal. | `10 min/day` |

---

## 2. Six Production Incident Runbooks

### Runbook 1 — Chain Website Layout Changes (`ALERT-ZERO-RESULTS` / `ALERT-DROP-50PCT`)
1. **Detect:** `ingestion_runs.report.alerts` raises zero results or `> 50%` drop for a chain slug.
2. **Contain:** Existing valid promotions remain live until `valid_to` (`<= 7d`); other chains stay untouched.
3. **Fix:** Run `python3 scripts/promo_ingest_cli.py --config sources.romania.json run --dry-run`; inspect fetched HTML/JSON-LD structure; update dotted selectors in `sources.romania.json` (no mobile app update required); verify dry-run accuracy before live write.

### Runbook 2 — A Chain Requests Removal / Takedown (`SLA < 24h`, Target `< 15 min`)
1. **Run Kill Switch Immediately:**
   ```sh
   python3 scripts/promo_ingest_cli.py --config sources.romania.json takedown <chain-slug>
   ```
   *(Sets `chains.enabled = false`, marks `active`/`review` offers `expired`, refreshes `active_promotions` materialized view.)*
2. **Purge Cache:** Wait/redeploy Edge Function `promotions-near` (`10 min` max cell cache TTL) and confirm empty query return.
3. **Confirm in Writing:** Reply with UTC timestamp using Email Template 5C (`0` unresolved legal escalations).

### Runbook 3 — A Wrong Price Spreads (Viral Wrong Price Report)
1. **Auto-Hide Trigger:** 3 independent reports trigger `reports_auto_hide_after_insert`, moving the offer from `active` to `review`.
2. **Permanent Lockout:** Reject via SQL/admin:
   ```sql
   select public.review_ingested_promotion('<promotion-uuid>'::uuid, 'rejected');
   select public.refresh_active_promotions();
   ```
   *(Because `rejected` locks `dedupe_key`, ingestion re-runs will never re-publish the wrong price.)*
3. **Post-Mortem:** Audit parser unit/weight extraction (`RON/kg` vs `100 g` pack!) before approving replacement.

### Runbook 4 — Data Source Goes Down (Timeout / HTTP 5xx / DNS)
1. **Contain:** `client.py` retries politely up to configured backoff and logs `INGEST-502` without purging valid cached offers already in DB.
2. **Verify Freshness:** If outage lasts `< 48h`, keep offers within `< 7d` window; if outage exceeds **48 hours**, mark affected chain `"Degraded"` in ops log, switch temporarily to official weekly PDF/manual CSV import, or disable stale offers past `7d`.

### Runbook 5 — Costs Spike (Map Tiles / Supabase / AI Extraction)
1. **Detect:** Billing alert hits `50%` / `80%` monthly threshold (`~15 €` in pilot, `~60 €` at 10k MAU).
2. **Mitigate in < 10 min:**
   - **AI spend:** `max_eur_per_run` (`2.0 €`) caps flyer parser automatically; disable `flyer` fallback in `sources.romania.json` temporarily.
   - **Map tiles:** Swap `MAP_STYLE_URL` remotely (via Supabase `launch_config`) to backup `R2 PMTiles` or throttle heavy anonymous calls via Cloudflare rate limits.
   - **Database:** Verify geohash cache (`precision 5/7`) and `10 min` TTL are active; block abusive scraping IPs at Edge gateway.

### Runbook 6 — Vendor Outage (Supabase, FCM, or Tile CDN)
1. **Contain:** Mobile Drift cache continues serving previously loaded `< 7d` deals cleanly offline (`Actualisation` runs locally on cached deals via `PromotionActualiser.verifyPromotion`).
2. **Communicate:** Post status banner via remote config or waitlist social page if outage `> 30 min`; update `min_app_version` only if client-side patch is mandatory.

---

## 3. Five Support Email Templates (`support@[DOMAIN].ro`)

### Template A — Bug Report
> **Subject:** Re: PromoMap bug report — `[Ticket #]`  
> Bună `[Name]`, mulțumim că ne-ai scris! Am înregistrat problema cu `[summary]` pe `[Android/iOS, model]`. Lucrăm la rezolvare în următorul update; dacă vrei, ne poți spune ce versiune ai în `Settings` ca să verificăm mai rapid.  
> Echipa PromoMap

### Template B — Wrong Price Report
> **Subject:** Mulțumim pentru sesizarea de preț — `[Product]`  
> Salut `[Name]`, am verificat sesizarea ta pentru `[Promotion Title]` la `[Store Name]` și am scos/corectat oferta pe hartă. Acuratețea prețurilor e prioritatea noastră #1 — mulțumim că ajuți comunitatea din Satu Mare!

### Template C — Retailer Removal Request (`SLA < 24h`)
> **Subject:** Re: Solicitare eliminare / actualizare oferte — `[Chain Name]`  
> Bună ziua `[Name]`, confirmăm că am dezactivat `[Chain Name]` și am eliminat toate ofertele asociate din aplicația PromoMap la ora `[YYYY-MM-DD HH:MM UTC]`. Dacă doriți ulterior să activăm un feed oficial cu aprobarea dumneavoastră, ne puteți răspunde direct la acest email.

### Template D — GDPR Privacy / Data Deletion Request
> **Subject:** Confirmare cerere confidențialitate GDPR — PromoMap  
> Bună ziua `[Name]`, confirmăm primirea solicitării dumneavoastră privind `[ștergere cont / acces date]`. Puteți șterge instant contul din aplicație (`Settings -> Account -> Delete account`), iar la cererea dumneavoastră am șters toate datele asociate acestui email (`[Timestamp UTC]`). Datele de contact ANSPDCP: `dataprotection.ro`.

### Template E — Local Press / Media Inquiry
> **Subject:** Re: PromoMap Satu Mare — informații presă  
> Bună ziua `[Reporter Name]`, mulțumim pentru interes! PromoMap este aplicația gratuită creată pentru cumpărătorii din Satu Mare care compară pe hartă reducerile reale (<7 zile vechime) din supermarketurile locale. Vă trimitem atașat capturi de ecran la rezoluție mare și date despre economiile medii la coș; putem programa un apel de 10 minute azi la `[ora]`.

---

## 4. User-Report Moderation Policy
1. **Threshold:** `3` distinct user reports on a deal -> automatic move `active` -> `review` (`reports_auto_hide_after_insert`).
2. **Urgent Priority (`< 4h`):** Any report citing `wrong price > 20%`, `expired at shelf`, `wrong store pin`, or `spam/offensive merchant text`.
3. **Single-Strike Merchant Rule:** Confirmed intentionally deceptive `"% off"` markup (`regular_price` inflated above recent shelf price) -> immediate offer rejection + written warning -> second violation = merchant account suspension.
4. **Abuse Defense:** Limit each authenticated account to `<= 10 reports / 24h` (`VERIFY RLS/RPC rate guard`) to prevent competitor sabotage.

---

## 5. Metrics Sheet & Weekly Review Template

| Metric | Exact Definition | Target (First 60 Days) | Where Measured |
|---|---|---|---|
| **WAU** (Weekly Active Users) | Distinct app opens / active devices per 7d | `250 -> 1,000+` (`Satu Mare`) | Store consoles + opt-in `map_open` |
| **Map Opens / WAU** | `map_open` events ÷ active opt-in users/week | `>= 2.5 / wk` | `analytics_events` |
| **Deal Views / WAU** | `promotion_view` events ÷ active opt-in users/week | `>= 8.0 / wk` | `analytics_events` |
| **Navigate Taps Conversion** | `navigate_tap` ÷ `promotion_view` | `>= 15%` | `analytics_events` |
| **Notification Open Rate** | Watchlist push opens ÷ pushes delivered | `>= 18%` (`pause rule if opt-out > 5%`) | FCM / APNs console |
| **Reports / 1,000 Views** | `(wrong_price + expired reports) ÷ promotion_view × 1,000` | **`< 5.0`** (Red alert `> 8.0`) | `reports` / `analytics_events` |
| **Data Freshness** | `% active deals with last_verified_at <= 7d and valid_to >= today` | **`100%`** (`0 expired`) | `public.freshness_dashboard()` |
| **D7 / D30 Retention** | Users active on Day 7 / Day 30 post-install | **D7 `>= 25%` · D30 `>= 12%`** `[ESTIMATE]` | Play Console / App Store Analytics |

### Weekly Review Template (Copy Every Friday)
- **Week ending:** `YYYY-MM-DD` · **Active city:** `Satu Mare`
- **WAU:** `___` · **D7 Retention:** `___%` · **Navigate conversion:** `___%`
- **Accuracy Audit (n=25–100):** `___% verified accurate` · **Reports / 1k views:** `___`
- **Broken sources / Takedowns:** `___` · **Monthly Cloud/AI Burn:** `___ RON`
- **Top 1 blocker to fix next week:** `_________________________________`

---

## 3 Decisions You Must Make Before Week 6 (Operations Pack)
1. **Who is the primary daily/weekly ops on-call owner for the 4.5–6 h/week review & Wednesday/Thursday flyer checks?**  
   *Blocks:* Publishing launch readiness roster and setting up support inbox forwarding.
2. **Keep the `3-report auto-hide` threshold at launch (`safer for accuracy`) or lower to `2` during Week 1–2 low-traffic beta?**  
   *Blocks:* Minor SQL parameter tweak in moderation trigger before closed beta.
3. **Which alert destination receives instant `ALERT-ZERO-RESULTS` & `Sentry` errors (`personal email` vs dedicated `Telegram/Slack bot`)?**  
   *Blocks:* Alert webhook provisioning in Week 7.
