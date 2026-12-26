# PromoMap — Launch Readiness & Operations (`LAUNCH.md`)

**Target Launch Area:** Satu Mare, Romania (`47.785258, 22.872799` · `mobile/assets/promo_map_config.json`; North-West RO expansion: Baia Mare, Oradea, Cluj-Napoca)  
**Target Launch Chains (`7`):** Lidl, Kaufland, Carrefour, Penny, Profi *(partner/manual-only while `robots.txt` blocks `/oferte`)*, Auchan, Mega Image (`sources.romania.json`)  
**Currency:** `RON` (with multi-currency `EUR / HUF / MDL` localization roadmap)  
**Full Operator Playbook (`Deliverables 1–10`):** [docs/launch/README.md](docs/launch/README.md) · **Waitlist Page:** [web/waitlist/index.html](web/waitlist/index.html)

---

## 1. Launch Checklist (with Owner & Status)

| Section | Item | Owner | Status | Notes / Evidence |
|---|---|---|---|---|
| **4.0 Validation** | 12–15 Satu Mare shopper interviews, waitlist landing page (`web/waitlist/index.html`), 200-signup gate (`End of Week 3`) | Founder | **Playbook Ready; Pending Execution** | See [docs/launch/01_validation_pack.md](docs/launch/01_validation_pack.md) and [docs/launch/10_next_14_days.md](docs/launch/10_next_14_days.md). |
| **4.1 Legal & Policy** | Per-chain onboarding & permission records (`permission.basis`, `reviewed_on`, `contact_asked`, `robots_txt`, `terms_notes`, `flyer_weekday`, `currency`, `scope`) enforced in code | Legal / Data Ops | **Live Checked (`2026-11-19`); Pending Counsel Review** | Enforced in `scripts/promo_ingest/config.py`. Live `check-robots` verified `profi.ro/oferte` is `blocked` (disabled in `sources.romania.json`). See [02_business_legal_pack.md](docs/launch/02_business_legal_pack.md). |
| **4.1 Legal & Policy** | Legal review of Terms of Use & EU/RO database rights (`sui generis` + OG 99/2000 + Omnibus) for each active chain | Romanian *Avocat* | **Open** | Drafts prepared in [docs/launch/02_business_legal_pack.md](docs/launch/02_business_legal_pack.md) and wired in-app at `/legal` (`legal_screen.dart`). |
| **4.1 Legal & Policy** | Privacy Policy, Terms of Use, Legal Notice (`ANPC / SAL / SOL`), GDPR Record of Processing Activities (RoPA) | Romanian *Avocat* / Founder | **Drafted + In-App `/legal`; Pending HTTPS Hosting** | Host public HTTPS URLs alongside entity CUI/Reg.Com. details before store submission. |
| **4.1 Legal & Policy** | GDPR consent screen, data deletion (`delete_my_account` RPC), and telemetry opt-out erasure (`set_telemetry_consent` RPC) | Mobile / Backend Eng | **Complete** | Implemented in `settings_screen.dart`, `account_screen.dart`, `legal_screen.dart`, and `202611110001_initial_platform.sql`. |
| **4.1 Legal & Policy** | Data Processing Agreements (DPAs) signed with Supabase (`eu-central-1`), Firebase (FCM), Sentry (EU), Resend, and Tile CDN | Founder / Ops | **Open** | Checklist in [docs/launch/02_business_legal_pack.md](docs/launch/02_business_legal_pack.md). |
| **4.1 Legal & Policy** | Price-claim wording ("Price as reported by `<store>` · verified `<date>`") and retailer offer source link | Mobile Eng | **Complete** | Implemented in `mobile/lib/features/promotions/promotion_detail_screen.dart`. |
| **4.2 Store Accounts** | Apple Developer Program (`$99/yr`, D-U-N-S verification) & Google Play Console (`$25` one-time, identity + 14-day / 12-tester rule if personal) | Release Manager | **Open** | Complete verification at least 3 weeks before planned launch date. |
| **4.2 Store Listings** | RO App name, subtitle, description, 30 keywords, 5 screenshots, feature graphic, support/marketing/privacy URLs | Product / Design | **Copy Ready; Pending Screenshots** | Full listing copy & screenshot captions in [docs/launch/06_growth_pack.md](docs/launch/06_growth_pack.md). |
| **4.2 Privacy Disclosures** | Apple Privacy Nutrition Labels & Google Play Data Safety form matching actual collection (coarse 500 m snapped location, optional email auth, opt-in diagnostics) | Release Manager | **Open** | Location is snapped to ~500 m cells (`snapToPrivacyGrid`) and never stored as history on the server. |
| **4.2 App Review Path** | In-app account deletion, user reporting (`reports` table + 3-report auto-hide), manual area picker, and forced-update version gate (`min_app_version`) | Mobile Eng | **Complete** | Manual picker in `onboarding_screen.dart`; `/legal` & `/account`; forced update in `launch_config.dart` + `app.dart`. |
| **4.3 Infrastructure** | Separate `dev`, `staging`, and `prod` Supabase projects (`eu-central-1`); production MapTiler / R2 `.pmtiles` style URL (replacing OSM/public dev tiles) | Backend Eng | **Built (Migrations); Pending Prod Provisioning** | All 9 SQL migrations verified via `run-schema-tests.mjs`; tile policy details in [03_technical_decisions_memo.md](docs/launch/03_technical_decisions_memo.md). |
| **4.3 Infrastructure** | Secrets only in environment variables (`SUPABASE_SERVICE_ROLE_KEY`, `PROMOMAP_ANTHROPIC_API_KEY`); service-role key never in mobile app | Backend / Security | **Complete** | Enforced in `mobile/lib/core/config.dart` and `scripts/promo_ingest/sinks.py`. |
| **4.3 Infrastructure** | Automated daily database backups and tested point-in-time restore on staging | DevOps | **Open** | Enable Supabase PITR / daily backups and run one restore drill before launch. |
| **4.3 Infrastructure** | CI pipeline running Flutter analysis/tests, pgTAP schema tests, and Python ingestion tests; scheduled cron for ingestion & expiry | DevOps | **Complete (CI); Pending Prod Cron** | Schedule `promo_ingest_cli.py --config sources.romania.json run --schedule` and `expire_stale_ingested_promotions()` daily. |
| **4.3 Infrastructure** | Spend caps & billing alerts for map tiles, Supabase DB, CDN, and Anthropic model spend (`max_eur_per_run`) | Ops / Backend Eng | **Complete (Code Cap); Pending Cloud Billing Alerts** | `max_eur_per_run` (`2.0 €`) enforced in `scripts/promo_ingest/flyer.py` (`INGEST-402`). |
| **4.4 Quality** | Unit tests (parsing, validation, ranking), offline fixture tests, 100k-row `promotions_near` load test (`p95 < 300 ms`), Flutter widget/range tests | QA / Eng | **Complete** | 25 Python ingestion tests, 88 pgTAP assertions, 100k load test (`p50 = 2.8 ms`, `p95 = 28.4 ms`), 43 Flutter tests. |
| **4.4 Quality** | Real-device pass on >= 3 Android phones (including 3 GB RAM device) and >= 2 iPhones; accessibility pass (TalkBack / VoiceOver) | QA | **Partial (Emulator Verified); Pending Physical Devices** | Android emulator verified (`PromoMap-android.apk`); run physical device pass before Closed Beta Gate. |
| **4.4 Quality** | Closed beta via TestFlight & Google Play closed track with 30–50 real shoppers in Satu Mare + in-app feedback & survey | Product / QA | **Open** | In-app feedback screen (`feedback_screen.dart`) is built and wired. |
| **4.5 Content & Ops** | All permitted chains loaded with `<7d` offers, >= 85% of Satu Mare supermarkets on map, **100 human-reviewed promotions at >= 95% accuracy** | Catalog Ops | **Open (Gate 2 — W7)** | Run `promo_ingest_cli.py --config sources.romania.json` + weekly audit sample in [05_operations_pack.md](docs/launch/05_operations_pack.md). |
| **4.5 Content & Ops** | Monitored support email, response templates, incident runbooks, and daily review queue owner for Month 1 | Catalog Ops | **Complete (Playbook Ready); Pending Roster Assignment** | Full weekly ops calendar + 6 runbooks + 5 templates in [05_operations_pack.md](docs/launch/05_operations_pack.md). |

---

## 2. Incident Runbooks (Section 4.5)

### Runbook A: A Chain Requests Removal / Takedown (SLA: < 24 Hours, Target: < 15 Minutes)
1. **Immediate Kill Switch & Expiry (< 5 min):**
   ```bash
   export SUPABASE_URL=https://YOUR_PROJECT.supabase.co
   export SUPABASE_SERVICE_ROLE_KEY=YOUR_SERVICE_ROLE_KEY
   python3 scripts/promo_ingest_cli.py --config sources.romania.json takedown <chain-slug>
   ```
   This sets `enabled = false` in configuration and invokes `public.takedown_chain(chain_id, reason)` in Postgres, which:
   - Sets `chains.enabled = false` and records `takedown_at` in `chains.onboarding`.
   - Marks all `active` and `review` promotions for that chain as `expired`.
   - Refreshes `active_promotions` and `store_promo_counts` materialized views immediately.
2. **CDN / Edge Cache Purge (< 10 min):**
   - Redeploy or restart the `promotions-near` Edge Function / purge CDN cache tags so cached cells expire immediately (max TTL is 10 minutes even without manual purge).
3. **Verification & Reply:**
   - Verify zero results for that chain via `promotions_near` and `promotions_in_bbox`.
   - Send confirmation to the retailer contact using the Takedown Response Template below.

### Runbook B: Retailer Source Layout Changes or Returns 0 / >50% Drop
1. **Detection:** `run_chain` emits `ALERT-ZERO-RESULTS` or `ALERT-DROP-50PCT` in `ingestion_runs.report.alerts`.
2. **Containment:** Existing active promotions remain visible until their `valid_to` date (or 7 days if undated). Broken sources never crash other chains or wipe valid existing offers.
3. **Diagnosis & Fix:**
   - Inspect `ingestion_runs` report JSON for the affected `chain_slug`.
   - Update dotted-path mappings in `sources.romania.json` (`items_path`, `price_path`, etc.) — no code deploy needed for structured JSON changes.
   - Run `python3 scripts/promo_ingest_cli.py --config sources.romania.json run --dry-run` to verify extraction counts before running live.

### Runbook C: A Wrong Price Goes Viral
1. **Automatic Protection:** 3 independent user reports in the app automatically trigger `reports_auto_hide_after_insert`, moving the promotion from `active` to `review` and dirtying `active_promotions_state` so the next read refreshes the view.
2. **Manual Immediate Rejection:**
   - Reject the promotion permanently via SQL / Review Admin:
     ```sql
     select public.review_ingested_promotion('<promotion-uuid>'::uuid, 'rejected');
     select public.refresh_active_promotions();
     ```
   - Because `upsert_ingested_promotions` never revives a `status = 'rejected'` row (`dedupe_key` lock), re-runs of the ingestion worker will never republish the wrong price.

---

## 3. Support Response Templates

### Retailer Takedown / Inquiry Response
> Subject: Re: PromoMap listing inquiry — `[Chain Name]`  
> Hello `[Name]`,  
> Thank you for reaching out. PromoMap indexes publicly published store locations and promotional metadata with attribution and direct links back to `[Chain Name]`'s official pages.  
> Per your request, we have disabled `[Chain Name]` in our ingestion configuration and removed all associated offers from the PromoMap application as of `[Timestamp UTC]`.  
> Best regards,  
> PromoMap Operations (`support@promomap.example`)

### Shopper Wrong-Price Report Response
> Subject: Thanks for your PromoMap report  
> Hi there,  
> Thank you for flagging an issue with `[Promotion Title]` at `[Store Name]`. We have removed the offer from the map while our catalog team verifies the current in-store price.

---

## 4. Launch Success Metrics & Go / No-Go Criteria for Widening Beyond Launch Area

| Metric | Target (First 30 Days in Launch Area) | Source |
|---|---|---|
| **Catalog Accuracy** | `>= 95%` on weekly human-audited sample of `>= 100` active promotions | Manual audit + `reports` table |
| **Supermarket Coverage** | `>= 85%` of supermarkets in launch bounding box mapped | `stores` vs OSM baseline |
| **Data Freshness** | `100%` of enabled chains refreshed within 7 days; `0` expired offers shown | `public.freshness_dashboard()` |
| **Search Performance** | `p95 < 300 ms` on `promotions_near` | `load-test-promotions-near.mjs` / logs |
| **User Reports Rate** | `< 5` wrong-price reports per `1,000` `promotion_view` events | `reports` / `analytics_events` |
| **Engagement** | `>= 2.5` `map_open` per WAU; `>= 15%` `promotion_view` → `navigate_tap` conversion | `analytics_events` (opt-in) |

**Go / No-Go Criteria for Expanding to Next Area (`demand_areas` Top Cell):**
- **GO** if all 4 hold for 2 consecutive weeks:
  1. Audited promotion accuracy `>= 95%`.
  2. Wrong-price report rate `< 5` per `1,000` views.
  3. Unresolved review queue backlog `< 24 hours`.
  4. Zero unresolved retailer compliance/takedown incidents.
- **NO-GO** if accuracy drops below `92%`, any chain scraper fails for `> 48h` without fallback, or model spend exceeds budget.
