# PromoRO Expanded 5-Chain Grocery Feeds & Full UI Audit Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Audit and fix every UI button, login/auth flow, and store-registration flow across every screen of the Flutter app first, then expand PromoRO's live grocery pipeline to 5 chains (`Kaufland`, `Lidl`, `Auchan`, `Carrefour`, `Penny` — no Mega Image) producing `~3,000–4,200` sharded deals on web and `~1,200–1,400` OTA-safe deals on existing mobile apps, packaged into a standalone **test APK** for user verification before public rollout.

**Architecture:** Task 1 builds a comprehensive widget-level button & flow audit covering all 13 production Flutter screens (including Firebase Cloud Auth login/signup/reset/delete and `MerchantScreen` store registration) and fixes any broken interactions. Tasks 2–5 expand `scripts/auto_catalog/` with OSM store data for Carrefour (Hypermarket/Market only) & Penny, multi-page Auchan VTEX + expanded Kaufland/Lidl feeds, Penny `__NUXT_DATA__` + Carrefour `bacanie-carrefour` parsers, graceful per-chain carry-forward, and a two-tier sharded catalog builder (`promotions-full.json` + `/catalog/cities/<slug>.json` + `<= 1.80 MB` `promotions.json`). Tasks 6–7 add Carrefour & Penny to the website and attribution screens, run full verification, and produce a dedicated test APK (`PromoRO-test.apk`) without overwriting the live production installer link until approved.

**Tech Stack:** Flutter 3 / Dart 3, Riverpod, Drift SQLite, GoRouter, Python 3 stdlib + `curl`, Overpass/OSM API, Firebase Hosting, Vanilla JS/CSS.

**Spec:** `docs/superpowers/specs/2026-12-20-expanded-grocery-feeds-design.md`

## Global Constraints

- **Allowed chains (5):** `Kaufland`, `Lidl`, `Auchan`, `Carrefour`, `Penny`. **No Mega Image**, **no Profi** (Cloudflare challenge), **no Altex/Media Galaxy**.
- **Strict `robots.txt` compliance:** Every fetched URL must pass live `urllib.robotparser` checks for both `PromoROBot` and `*`; zero bot/CAPTCHA bypasses.
- **Legacy `v1.0.1` OTA cap:** `web/site/catalog/promotions.json` must stay strictly `<= 1,887,436` bytes (`1.80 MB` raw) with `revoked_ids <= 250`.
- **Per-city shard budget:** Each `/catalog/cities/<slug>.json` stays `<= 25 KB` gzip (target `~10–18 KB` gzip); `/catalog/index.json` stays `< 10 KB` gzip.
- **Atomic safety gates:** `42/42` cities covered, `>= 3` active chains (target `5/5`), `0` expired deals (`valid_to < today`), `0` future deals (`valid_from > today`), `0` invalid prices, `100%` live HTTP 200/206 `image/*` product photos.
- **Carrefour format & validity:** Hypermarket & Market OSM stores only (exclude `Carrefour Express`); online Magento category offers use a 2-day rolling validity window (`today .. today+2d`) with the online-price disclaimer.
- **Loyalty-card offers:** Plain-text disclosure (`(cu Kaufland Card)`, `(cu Lidl Plus)`, `(cu PENNY Card)`) in terms/description; no breaking JSON schema changes for `v1.0.1`.
- **Mobile UI restraint:** Zero new rainbow map pin colors or extra map filter chips; dynamic chain dropdown in `map_screen.dart` surfaces Carrefour & Penny automatically.
- **Test build safety:** Produce a standalone `PromoRO-test.apk` without overwriting live `config.json` download links or live Google Drive binaries until user verifies.

## Review Focus

1. **Broken/dead buttons or unmounted `setState` crashes across all 13 Flutter screens** — tapping any primary/secondary action button, navigation route, login/signup/resend/reset button, or merchant store registration form must produce a visible state change or valid action with zero uncaught exceptions.
2. **Legacy `v1.0.1` `2 MB` OTA cliff under 5-chain expansion** — when `verified` has `3,500+` deals (`~5 MB` raw), `build_legacy_promotions_subset()` must deterministically trim proportionally across all 42 cities and all active chains so `promotions.json` is strictly `<= 1,887,436` bytes and never omits any of the 42 cities.
3. **Transient single-chain outage during unattended 09:00 AM run** — if Carrefour or Penny returns HTTP 503 or empty HTML, `carry_forward_chain_deals()` must retain only prior deals with `valid_to >= today`, age `<= 7d`, and valid image URLs, without aborting the other chains or leaving `/carrefour.html` blank.
4. **Non-grocery catalog pollution from Auchan VTEX / Carrefour** — seasonal ornaments, toys, or electronics with huge discounts must not crowd out groceries (`>= 75%` of each chain's selected pool must be grocery/household/personal-care staples).
5. **Broken `/p/<id>` shared links for sharded-only deals** — sharing a deal that exists in `/catalog/cities/cluj-napoca.json` and `/catalog/promotions-full.json` (but was trimmed out of legacy `promotions.json`) must still hydrate cleanly on `/p/<id>` without falling back to an unrelated deal.

---

### Task 1: Full App UI Button, Login & Store Registration Audit + Fixes

**Files:**
- Create: `mobile/test/full_ui_button_and_flows_audit_test.dart`
- Modify: any screen in `mobile/lib/features/` where a broken/unresponsive button, login edge case, or store-registration defect is uncovered.
- Reference: `mobile/lib/app.dart`, `mobile/lib/core/auth_session.dart`, `mobile/lib/features/account/account_screen.dart`, `mobile/lib/features/merchant/merchant_screen.dart`, `mobile/lib/features/map/map_screen.dart`, `mobile/lib/features/settings/settings_screen.dart`.

**Interfaces:**
- Consumes: `AuthSessionService`, `AppDatabase`, `PromotionRepository`, `PromotionsApp`, all 13 screens under `mobile/lib/features/`.
- Produces: Passing end-to-end widget audit suite verifying every screen's buttons, Firebase Cloud Auth login/signup/verify/reset/delete mechanics, and `MerchantScreen` store registration + geocoding + validation + persistence mechanics.

- [ ] **Step 1: Write comprehensive widget audit test in `mobile/test/full_ui_button_and_flows_audit_test.dart`**

Cover 4 focused `testWidgets` groups:
1. `Firebase Cloud Auth full lifecycle in AccountScreen`: mock `http.Client` for Identity Toolkit (`signUp`, `update`, `sendOobCode`, `signInWithPassword`, `lookup`, `delete`); verify signup validation (weak password, disposable email, wrong human-check math), real signup → verification prompt → unverified login blocked with "Resend verification email" button working → verified login → display-name update → sign out → password reset button → account deletion.
2. `MerchantScreen store registration & address lookup mechanics`: verify guest redirect to Account, signed-in validation errors (missing business/store/address/invalid coords), OSM address lookup button (`OpenStreetMapAddressLookup`) auto-populating coordinates, successful submission persisting locally and showing status card + "Send via email to PromoRO" + "Edit application details" + "Add a store promotion" flow.
3. `MapScreen, PromotionDetailScreen, StoreScreen, SmartBasketPanel & WatchlistScreen interactive buttons`: verify search bar, clear button, filter sheet open/apply/reset, radius selector, category filter chips, chain dropdown, sort selector, save/bookmark toggle, share button, navigate/directions button, report button, smart basket add/toggle/quantity/reset buttons, watchlist add/remove buttons.
4. `SettingsScreen, LegalScreen, AboutAttributionScreen, FeedbackScreen & OnboardingScreen buttons`: verify theme toggle (Light/Dark/System), language toggle (EN/RO), text-scale/accessibility controls, telemetry consent switch, refresh catalog button, legal/attribution navigation links, feedback submission validation & submit button, onboarding completion CTA.

- [ ] **Step 2: Run the new audit test to expose any real UI/mechanism defects**

Run: `cd mobile && flutter test --no-pub test/full_ui_button_and_flows_audit_test.dart`
Expected: Either identifies concrete broken buttons/flows (fix in Step 3) or passes cleanly.

- [ ] **Step 3: Fix every failing button, login defect, or store-registration issue discovered in Step 2**

Keep fixes minimal, surgical, and covered by assertions in `mobile/test/full_ui_button_and_flows_audit_test.dart`.

- [ ] **Step 4: Re-run full Flutter test suite & analyzer**

Run: `cd mobile && flutter analyze --no-pub && flutter test --no-pub`
Expected: `No issues found!` and `All tests passed!` (zero regressions across all existing + new audit tests).

---

### Task 2: 42-City OSM Store Harvest for Carrefour & Penny

**Files:**
- Create: `scripts/auto_catalog/harvest_osm_carrefour_penny.py`
- Modify: `scripts/auto_catalog/osm_all_42_cities.json`
- Modify: `scripts/promo_ingest/auto_actualise.py` (`TOWN_STORES` for Satu Mare, Baia Mare, Cluj-Napoca)
- Modify: `mobile/assets/verified_stores.json`
- Test: `tests/test_expanded_grocery_feeds.py`

**Interfaces:**
- Consumes: Existing 42 city centers from `scripts/auto_catalog/osm_all_42_cities.json` and `TOWN_STORES`.
- Produces: `filter_carrefour_osm_store(tags: dict) -> bool` (excludes `Express`), updated `osm_all_42_cities.json` with `"Carrefour"` and `"Penny"` lists per city (max 2/chain, 3 in Bucharest/Satu Mare), and updated `mobile/assets/verified_stores.json`.

- [ ] **Step 1: Write failing unit tests in `tests/test_expanded_grocery_feeds.py` for Carrefour Express exclusion and OSM store record normalization**

```python
def test_carrefour_filter_excludes_express_and_keeps_hypermarket_market():
    assert filter_carrefour_osm_store({"name": "Carrefour Express Unirii", "shop": "convenience"}) is False
    assert filter_carrefour_osm_store({"name": "Carrefour Market", "shop": "supermarket"}) is True
    assert filter_carrefour_osm_store({"name": "Carrefour", "shop": "supermarket"}) is True
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m unittest tests/test_expanded_grocery_feeds.py -v`
Expected: FAIL (`ModuleNotFoundError` / missing function).

- [ ] **Step 3: Implement `scripts/auto_catalog/harvest_osm_carrefour_penny.py`**

Query Overpass API politely per county city (or single country-wide bounding query grouped by nearest county capital within `18 km`), filtering:
- Carrefour: `shop~"supermarket|hypermarket"`, `name~"Carrefour"`, excluding `Express` (`filter_carrefour_osm_store`).
- Penny: `shop~"supermarket"`, `name~"Penny|PENNY"`.
Merge verified OSM coordinates & street addresses into `osm_all_42_cities.json`, add Satu Mare / Baia Mare / Cluj-Napoca Carrefour & Penny entries into `TOWN_STORES`, and append deduplicated entries to `mobile/assets/verified_stores.json`.

- [ ] **Step 4: Run harvest & verify coverage + unit tests**

Run: `python3 scripts/auto_catalog/harvest_osm_carrefour_penny.py && python3 -m unittest tests/test_expanded_grocery_feeds.py -v`
Expected: PASS; `osm_all_42_cities.json` has verified Carrefour and Penny stores across covered Romanian county capitals, 0 `Carrefour Express` entries, valid lat/lng coordinates.

---

### Task 3: Deepen Existing 3 Chains (Auchan VTEX Pagination, Kaufland Full JSON, Lidl Expanded Campaigns)

**Files:**
- Modify: `scripts/auto_catalog/fetch_live_sales.py`
- Modify: `scripts/auto_catalog/fetch_lidl_campaigns.py`
- Test: `tests/test_expanded_grocery_feeds.py`

**Interfaces:**
- Produces:
  - `score_auchan_grocery_item(item: dict) -> tuple[bool, int]` (returns `(keep, priority_score)` rejecting seasonal toys/ornaments when `>= 75%` grocery quota is enforced).
  - `fetch_live_sales.py` saving `kaufland_weekly` (merged unique offers from `saptamana-curenta.html` + `kaufland_tv` + weekend/card tabs), `auchan` (paginated `_from=0..249`, 5 pages × 50 items, `0.5s` delay, `robots.txt` checked).
  - `fetch_lidl_campaigns.py` scanning up to `40` `robots.txt`-allowed campaign pages and tagging `(cu Lidl Plus)` when loyalty text is detected.

- [ ] **Step 1: Add failing unit tests to `tests/test_expanded_grocery_feeds.py`**

Test `score_auchan_grocery_item` (accepts dairy/coffee/detergent with high priority; downranks/filters Christmas baubles/toys so `>= 75%` grocery ratio holds) and Kaufland/Lidl loyalty-card tag detection (`detect_loyalty_tag(text) -> str | None`).

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m unittest tests/test_expanded_grocery_feeds.py -v`
Expected: FAIL (`ImportError`).

- [ ] **Step 3: Implement expanded Auchan pagination, Kaufland merge/loyalty detection, and Lidl 40-page scan**

Update `scripts/auto_catalog/fetch_live_sales.py` and `scripts/auto_catalog/fetch_lidl_campaigns.py` with `robots.txt` checks on every URL and polite `0.5s` inter-page pacing for Auchan VTEX.

- [ ] **Step 4: Run unit tests + live smoke fetch**

Run: `python3 -m unittest tests/test_expanded_grocery_feeds.py -v && python3 scripts/auto_catalog/fetch_live_sales.py && python3 scripts/auto_catalog/fetch_lidl_campaigns.py`
Expected: PASS; raw pools grow significantly (`Kaufland >= 150`, `Auchan >= 100`, `Lidl >= 50`).

---

### Task 4: Add Live Penny (`__NUXT_DATA__`) & Carrefour (`bacanie-carrefour`) Fetchers

**Files:**
- Create: `scripts/auto_catalog/fetch_penny_offers.py`
- Create: `scripts/auto_catalog/fetch_carrefour_offers.py`
- Test: `tests/test_expanded_grocery_feeds.py`

**Interfaces:**
- Produces:
  - `parse_penny_nuxt_offers(html: str, source_url: str, today: str) -> list[dict]` writing `scripts/auto_catalog/data/live_penny_offers.json`.
  - `parse_carrefour_category_offers(html: str, source_url: str, today: str) -> list[dict]` writing `scripts/auto_catalog/data/live_carrefour_offers.json`.
  - Each deal dict includes `title`, `product`, `promo_price`, `regular_price`, `discount_pct`, `valid_from`, `valid_to`, `image_url`, `source_url`, `category`, optional `loyalty_note`.

- [ ] **Step 1: Add failing unit tests to `tests/test_expanded_grocery_feeds.py`**

Test `parse_penny_nuxt_offers` with a minimal `__NUXT_DATA__` hydration fixture (including PENNY Card loyalty price tagging) and `parse_carrefour_category_offers` with a Magento 2 category card fixture verifying `old-price > special-price`, `2-day` rolling `valid_to`, and rejection of non-discounted items or missing HTTPS images.

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m unittest tests/test_expanded_grocery_feeds.py -v`
Expected: FAIL (`ModuleNotFoundError`).

- [ ] **Step 3: Implement `fetch_penny_offers.py` and `fetch_carrefour_offers.py`**

- Both enforce live `urllib.robotparser` checks (`PromoROBot` + `*`) before any HTTP GET.
- `fetch_penny_offers.py` fetches `https://www.penny.ro/oferte` (and active sub-offer pages linked from it), resolves Nuxt 3 indexed payload references, extracts real discounted items (`10%–78%`), and marks `PENNY Card` offers with `(cu PENNY Card)`.
- `fetch_carrefour_offers.py` fetches curated public grocery & household category pages under `https://carrefour.ro/bacanie-carrefour/alimente/...` and household/detergent categories (never touching disallowed `/catalogsearch` or `/catalog/product`), assigns `valid_from = today`, `valid_to = today + 2d`, and extracts verified `https://` product images.

- [ ] **Step 4: Run unit tests + live fetch for Penny & Carrefour**

Run: `python3 -m unittest tests/test_expanded_grocery_feeds.py -v && python3 scripts/auto_catalog/fetch_penny_offers.py && python3 scripts/auto_catalog/fetch_carrefour_offers.py`
Expected: PASS; `live_penny_offers.json` and `live_carrefour_offers.json` populated with real verified deals.

---

### Task 5: Two-Tier Sharded Catalog Builder, Resilient Carry-Forward & `<= 1.80 MB` Legacy Cap

**Files:**
- Modify: `scripts/auto_catalog/build_and_verify_catalog.py`
- Modify: `scripts/auto_catalog/run_auto_update.sh`
- Test: `tests/test_expanded_grocery_feeds.py`

**Interfaces:**
- Consumes: `live_sales_raw.json`, `live_lidl_extra.json`, `live_penny_offers.json`, `live_carrefour_offers.json`, `osm_all_42_cities.json`, previous `web/site/catalog/promotions-full.json` (or live URL fallback).
- Produces:
  - `carry_forward_chain_deals(chain_name: str, prior_promos: list[dict], today: str, valid_imgs: set[str]) -> list[dict]`
  - `build_legacy_promotions_subset(verified: list[dict], max_bytes: int = 1_887_436) -> list[dict]`
  - Atomic outputs:
    - `web/site/catalog/cities/<slug>.json` (`42` files, `~60–120` deals/city, `~3,000–4,200` total)
    - `web/site/catalog/promotions-full.json` (full 5-chain catalog for web search & `/p/<id>`)
    - `web/site/catalog/index.json` (`< 10 KB` gzip, 5-chain stats + 30 balanced featured deals)
    - `web/site/catalog/promotions.json` & `mobile/assets/town_promotions.json` (strictly `<= 1.80 MB` raw, `revoked_ids <= 250`, all 42 cities & all active chains represented).

- [ ] **Step 1: Add failing unit tests to `tests/test_expanded_grocery_feeds.py`**

Test:
1. `build_legacy_promotions_subset` given `4,000` synthetic deals across `42` cities and `5` chains returns serialized JSON strictly `<= 1,887,436` bytes while preserving all `42` cities and all `5` chains.
2. `carry_forward_chain_deals` retains only `valid_to >= today` deals with valid images and drops expired deals.

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m unittest tests/test_expanded_grocery_feeds.py -v`
Expected: FAIL (`ImportError`).

- [ ] **Step 3: Upgrade `build_and_verify_catalog.py` and `run_auto_update.sh`**

- Lift pool caps (`Kaufland=180`, `Lidl=100`, `Auchan=140`, `Carrefour=120`, `Penny=100`) and per-city quotas (`Bucharest/Satu Mare=110`, Tier-1 cities=`85`, others=`65`).
- Wire `fetch_penny_offers.py` and `fetch_carrefour_offers.py` into `run_auto_update.sh` (non-fatal on single-chain fetch error so carry-forward kicks in).
- Enforce safety gates: `42/42` cities, `>= 3` active chains, `0` expired, `0` future, `0` bad prices, `100%` HTTP-verified images, `len(promotions.json) <= 1_887_436`, `len(revoked_ids) <= 250`.

- [ ] **Step 4: Run unit tests + full live catalog build**

Run: `python3 -m unittest tests/test_expanded_grocery_feeds.py -v && python3 scripts/auto_catalog/build_and_verify_catalog.py`
Expected: PASS; `promotions-full.json` has `~2,500–4,200` deals across `42` cities and `5` chains, `promotions.json <= 1.80 MB`, `index.json < 10 KB` gzip, avg city shard `<= 25 KB` gzip, `0` expired.

---

### Task 6: Website 5-Chain UI & Mobile Attribution Updates

**Files:**
- Create: `web/site/carrefour.html`, `web/site/penny.html`
- Modify: `web/site/index.html`, `web/site/styles.css`, `web/site/site.js`, `web/site/sitemap.xml`
- Modify: `mobile/lib/features/settings/legal_screen.dart`, `mobile/lib/features/settings/about_attribution_screen.dart`

**Interfaces:**
- Consumes: `/catalog/index.json`, `/catalog/cities/<slug>.json`, `/catalog/promotions-full.json`.
- Produces: Carrefour & Penny chain filter pills + WCAG-AA badge classes (`chain-carrefour`, `chain-penny`), `/carrefour.html` & `/penny.html` landing pages, `/p/<id>` resolving from `/catalog/promotions-full.json` (with fallback to `/catalog/promotions.json`), and cache-busters bumped (`site.js?v=16`, `styles.css?v=19`).

- [ ] **Step 1: Add Carrefour & Penny pills, CSS badges, SEO pages, and `site.js` `promotions-full.json` lookup**

- Update `chainCssClass()` in `web/site/site.js` to map `Carrefour` → `chain-carrefour` and `Penny` → `chain-penny`.
- Update `ensureFullCatalogLoaded()` and `/p/<id>` lookup in `web/site/site.js` to load `/catalog/promotions-full.json` with fallback to `/catalog/promotions.json`.
- Update copy in `web/site/index.html` and `site.js` from "Kaufland, Lidl și Auchan" → "Kaufland, Lidl, Auchan, Carrefour și Penny" (dynamically driven from `index.json` `by_chain` where possible).
- Create `web/site/carrefour.html` and `web/site/penny.html` matching `kaufland.html` structure and add them to `sitemap.xml` and `index.html` JSON-LD `ItemList`.
- Update chain attribution mentions in `mobile/lib/features/settings/legal_screen.dart` and `about_attribution_screen.dart`.

- [ ] **Step 2: Validate JS syntax, zero XSS sinks, and Flutter tests**

Run: `node --check web/site/site.js && (grep -rnE "innerHTML|outerHTML|document\.write|eval\(" web/site/*.js && exit 1 || echo "OK") && cd mobile && flutter test --no-pub test/scale_5000_users_test.dart test/security_test.dart`
Expected: `OK` and `All tests passed!`.

---

### Task 7: Build Standalone Test APK (`PromoRO-test.apk`) & End-to-End Verification

**Files:**
- Output: `PromoRO-test.apk` (workspace root — standalone test build for user verification; does NOT overwrite `PromoMap-android.apk` or live `config.json` update links).

**Interfaces:**
- Consumes: Verified Flutter codebase (with Task 1 UI audit fixes + Task 2 `verified_stores.json` + Task 5 `town_promotions.json` + Task 6 attribution updates).
- Produces: Signed release test APK `PromoRO-test.apk` ready to sideload/test on the user's phone, plus verified live web preview / staging check.

- [ ] **Step 1: Run complete verification suite across Python + Flutter**

Run: `python3 -m unittest test_admin.py tests/test_expanded_grocery_feeds.py -v && cd mobile && flutter analyze --no-pub && flutter test --no-pub`
Expected: `0` analyzer issues, `100%` Python and Flutter tests passing.

- [ ] **Step 2: Build standalone test APK**

Run: `cd mobile && flutter build apk --release --dart-define=FIREBASE_WEB_API_KEY=AIzaSyAgIFLCyxFgvFcGzpMHC0gcH-elbh7Wijk && cp build/app/outputs/flutter-apk/app-release.apk ../PromoRO-test.apk`
Expected: `PromoRO-test.apk` built cleanly, signed with release keystore, bundling all 5 chains and verified UI fixes.

- [ ] **Step 3: Report exact test results & verification checklist to the user**

Report exact deal counts by chain & city, payload sizes (`promotions.json <= 1.80 MB`, `index.json`, avg city shard), UI audit findings & fixes, and path to `PromoRO-test.apk` (keeping production hosting/Drive rollout gated on user's go-ahead or deploying web preview if requested).
