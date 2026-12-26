# Deliverable 8 — Risk Register (Top 12 Risks)

| # | Risk | Probability | Impact | Early Warning Sign | Concrete Mitigation |
|---|---|---|---|---|---|
| **1** | **Data access refused / `robots.txt` block** *(already live on `profi.ro/oferte`!)* | **High** | **High** | `check-robots` returns `blocked`, HTTP 403/429, or C&D email | Keep `robots.txt` hard-gate in `sources.romania.json`; run proactive Partner Email Sequence (`Pack 4`); pivot blocked chains to official feeds or manual weekly CSV/in-app merchant submissions. |
| **2** | **Legal objection** (`sui generis` DB right, ToS, trademark collision, ANPC price wording) | **Medium** | **Critical** | Lawyer flags high-risk clause or retailer legal notice arrives | Clear `Romanian Avocat` review at **Week 4** before launch; OSIM/EUIPO search in **Week 1**; attribution + official source URL on every card; `< 24h` kill switch (`takedown_chain`). |
| **3** | **Inaccurate / stale prices at shelf** (trust erosion) | **High** | **High** | Accuracy audit drops `< 95%` or reports `> 5 / 1,000 views` | Enforce `< 7d` `PromotionActualiser`, `3-report` auto-hide trigger, permanent `dedupe_key` lock on rejected items, and weekly 25–100 promo audit. |
| **4** | **Low consumer usage / retention** ("nice to look at once, doesn't stick") | **Medium** | **High** | `< 200` waitlist at W3, `D7 retention < 15%`, or `< 2.5` map opens/wk | Gate 1 validation before full build; Wed 17:00 flyer digest tied to Smart Basket unit savings (`RON/kg`) + Watchlist alerts. |
| **5** | **High infrastructure / AI extraction costs** | **Low–Med** | **Medium** | Cloud/AI spend hits `> 50%` of monthly budget (`~15 €` pilot) | `max_eur_per_run` hard cap in Python pipeline; prioritize free JSON-LD over LLM PDF calls; self-host Romania `.pmtiles` on R2 (`$0` egress) before scaling map loads. |
| **6** | **Founder / solo operator burnout** | **High** | **High** | Weekly ops + manual QA exceeds `> 8 h/wk` or misses Wednesday flyer window | Strict v1.0 feature freeze; keep Satu Mare scope (`1 city, 7 chains`) until automation handles `>= 80%` of weekly refreshes; calendar 4.5–6 h ops ceiling. |
| **7** | **App Store / Google Play rejection or KYC delay** | **Medium** | **High** | Apple 4.3 spam/aggregator rejection, privacy label mismatch, or Play 14-day test stall | Ship real offline UX + manual location picker (`built`), in-app delete account (`built`), real native Store pages & Smart Basket; allocate full **1-week review buffer** (`W11–W12`) + verify D-U-N-S early (`W4`). |
| **8** | **Vendor lock-in or breaking third-party outage** (`MapTiler / OpenFreeMap / Supabase`) | **Medium** | **Medium** | Map tiles throttled/blocked (`OSM tile policy`) or vendor price hike | Swappable `PromotionMapAdapter` + remote `MAP_STYLE_URL`; standard Postgres SQL migrations (portable off Supabase); `Overpass`/Drift local cache keeps existing users running offline. |
| **9** | **Privacy complaint or ANSPDCP GDPR inquiry** | **Low** | **High** | User asks where GPS data goes or challenges telemetry | Client-side `~500 m` grid snap (`snapToPrivacyGrid`), zero historical GPS log on server, opt-in telemetry with cascade erase (`set_telemetry_consent`), signed vendor DPAs (`eu-central-1`). |
| **10** | **Competitor response** (`Kimbino / Ofertolino` copies map view or local retailers push loyalty exclusivity) | **Medium** | **Medium** | Incumbent launches map view or chain moves all top promos app-only (`Lidl Plus` exclusive) | Differentiate on **Smart 1-stop vs 2-store Basket math (`RON/kg`)**, `< 7d` anti-stale trust, and direct hyper-local Satu Mare merchants (`non-chain` loyalty gap). |
| **11** | **Key-person dependency** ("bus factor = 1" on founder/ops keys) | **High** | **High** | Only 1 person holds Supabase/Play/Apple/Domain 2FA or knows ingestion scripts | Password manager emergency vault + documented runbooks (`LAUNCH.md` + `Pack 5`), reproducible CI scripts, backup admin role documented before M3. |
| **12** | **Scraper / flyer layout breakage on Wednesday refresh** | **High** | **Medium** | `ALERT-ZERO-RESULTS` or `ALERT-DROP-50PCT` alert triggers | Existing `< 7d` promos stay visible rather than wiping DB; config-driven selectors in `sources.romania.json` fix in `< 1h` without app release; dry-run gate before live DB write. |

---

## 3 Decisions You Must Make Immediately (Risk Register)
1. **Treat `profi.ro` as Partner-Feed / Manual-Only unless written permission arrives (`keeping robots.txt compliance unbroken`)?**  
   *Blocks:* Risk #1 & #2 exposure in Production Romania launch.
2. **Pre-assign a trusted backup contact / emergency password vault access for Apple/Play/Cloudflare/Supabase?**  
   *Blocks:* Risk #11 operational continuity if you are traveling or sick during launch week.
3. **Commit to hard-stopping expansion to Baia Mare / Cluj-Napoca whenever catalog accuracy drops below `95%` or ops time exceeds `8 h/week`?**  
   *Blocks:* Preventing Risk #3 + Risk #6 compounding during Growth.
