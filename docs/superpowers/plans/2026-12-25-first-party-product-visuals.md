# First-Party Product Visual Library Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give 100% of PromoMAPS's ~2,800+ deals clean, appetizing, legally owned studio product visuals across both the website and mobile app (plus a `v1.0.3` mobile update replacing the retailer-domain image pill with `Imagine ilustrativă`).

**Architecture:** Generate 36 unbranded `1:1` studio visuals using `image-generator`, optimize them locally (`sips` + `cwebp`) into `512×512` WebP assets under `web/site/assets/products/`, classify every promotion deterministically via a pure-Python whole-word Romanian taxonomy module (`scripts/auto_catalog/product_visuals.py`), render strictly first-party `promomaps.web.app/assets/products/*` images on web and mobile with `Imagine ilustrativă` labeling, and release `v1.0.3+4` alongside Firebase Hosting deployment.

**Tech Stack:** Python 3.9+ (`unittest`, `re`), macOS `sips` & Homebrew `cwebp`, `image-generator` subagent, Vanilla JS + CSS (`web/site/`), Flutter/Dart (`flutter_test`, `flutter analyze`), Firebase Hosting CLI, `gdrive` CLI.

**Spec:** `docs/superpowers/specs/2026-12-25-first-party-product-visuals-design.md`

## Global Constraints

- Zero third-party `image_url` hosts in any published catalog file (`promotions.json`, `promotions-full.json`, `index.json`, `cities/*.json`, `mobile/assets/town_promotions.json`): 100% MUST start with `https://promomaps.web.app/assets/products/` and map to an existing `.webp` file on disk.
- Every generated `.webp` asset MUST be `512×512`, `<= 60 KB` (target `12–30 KB`), and contain zero text, logos, watermarks, or recognizable third-party brand packaging.
- Legacy OTA payload `web/site/catalog/promotions.json` MUST remain strictly `<= 1,887,436` bytes (`1.80 MB` raw) across all 42 cities and all 5 chains (`Kaufland`, `Lidl`, `Auchan`, `Carrefour`, `Penny`), with `0` expired deals.
- Zero unsafe DOM sinks (`innerHTML`, `outerHTML`, `document.write`, `eval`) in `web/site/*.js`; website must strictly enforce `isAuthorizedFirstPartyImage(url)` before creating any `<img>`.
- Consumer-protection transparency: every published promotion `terms` includes `"Imagine ilustrativă."`, website cards and `/p/<id>` show an `Imagine ilustrativă` badge/caption, and mobile `v1.0.3` replaces the `Source: <retailer>` overlay pill on `PromotionDetailScreen` with `Imagine ilustrativă` when rendering a `promomaps.web.app` image.
- Workspace is not a git repository — record completed task checkpoints in the session SDD ledger rather than running `git commit`.

## Review Focus

- **Ambiguous Romanian ingredient vs. non-food collisions:** e.g., *Fairy Lămâie* (dish soap, not lemons), *Sirop Capri-Sun Fairy Berry* (soft drink, not dish soap), *Ciocolată cu lapte* (chocolate, not milk), *Cremă de brânză* (cheese, not skincare), *Carpathian Fetească Neagră 46% alc. + 2 Pahare* (spirits, not wine or tableware) — pinned in Task 2 & Task 3 tests.
- **Carry-forward loop with first-party URLs:** when a retailer scrape transiently returns 0 deals and `carry_forward_chain_deals` reloads deals from `promotions-full.json`, their `image_url` is already `https://promomaps.web.app/assets/products/...` and must pass verification via local disk check instead of failing external curl — pinned in Task 3 test.
- **Dark-mode & light-mode image framing on web + mobile:** studio images on `#F4F2EE` must sit cleanly inside dark-mode cards without harsh white glare or broken layout when an image fails to load — pinned in Task 4 & Task 5 verification.
- **Unauthorized image URL rejection on website:** if any catalog row ever carries a third-party `https://` image URL, `site.js` must reject it via `isAuthorizedFirstPartyImage()` and render no external `<img>` — pinned in Task 4 check.
- **In-place Android upgrade compatibility (`v1.0.2` → `v1.0.3`):** signed with the existing release keystore, `--dart-define=APP_VERSION=1.0.3`, `--dart-define=FIREBASE_WEB_API_KEY=...`, uploaded in-place to Google Drive ID `1Oqr1P0S4UBL3dinkKlyptsyOwfHNUvtf` BEFORE `config.json` advertises `latest_app_version: "1.0.3"` — pinned in Task 6.

---

### Task 1: Generate & Optimize All 36 First-Party Studio WebP Visuals

**Files:**
- Create: `web/site/assets/products/<slug>.webp` (36 files matching the 36 slugs in Spec §5)

**Interfaces:**
- Consumes: Spec §4 (studio style & zero-text rules) and Spec §5 (exact 36 slug names)
- Produces: 36 verified `512×512` WebP files at `web/site/assets/products/<slug>.webp`, each `> 1 KB` and `<= 60 KB`

- [ ] **Step 1: Generate the 36 unbranded `1:1` studio product visuals in parallel batches**

Use the `image-generator` subagent in parallel batches (6–9 images per turn) with a shared clean editorial studio brief: single centered unbranded grocery/household subject on a soft warm-neutral matte backdrop (`#F4F2EE`), natural soft side lighting, subtle contact shadow, generous 15% margin, **strictly zero text, zero numbers, zero brand labels, zero logos**.

- [ ] **Step 2: Resize to `512×512` and convert all 36 generated images to WebP**

Run a batch script using `/usr/bin/sips -z 512 512` and `/opt/homebrew/bin/cwebp -q 82` to write each asset to `web/site/assets/products/<slug>.webp`.

- [ ] **Step 3: Verify file count, dimensions, byte sizes, and visually inspect sample outputs**

Run a verification command checking all 36 slugs exist, every file is valid RIFF/WEBP, dimensions are `512×512`, max size `<= 60 KB`, total folder size `<= 1.2 MB`, and visually inspect a representative sample with `read_file` to confirm zero text/logos and uniform lighting.

---

### Task 2: Build & Test Romanian Product Visual Taxonomy Classifier

**Files:**
- Create: `scripts/auto_catalog/product_visuals.py`
- Create: `tests/test_product_visuals.py`

**Interfaces:**
- Consumes: 36 `.webp` files in `web/site/assets/products/` (Task 1)
- Produces:
  - `PRODUCT_VISUAL_BASE_URL = "https://promomaps.web.app/assets/products"`
  - `ALL_VISUAL_SLUGS: tuple[str, ...]` (exact 36 slugs)
  - `normalize_ro(text: str) -> str`
  - `resolve_product_visual(title: str, category: str = "groceries") -> tuple[str, str]` returning `(slug, full_https_url)`

- [ ] **Step 1: Write the failing test suite in `tests/test_product_visuals.py`**

Tests to include:
- `test_all_36_slugs_have_existing_optimized_webp_files`: asserts `len(ALL_VISUAL_SLUGS) == 36`, every `web/site/assets/products/<slug>.webp` exists, starts with `b"RIFF"` + `b"WEBP"`, and is `<= 61_440` bytes.
- `test_collision_priority_rules`: asserts exact mappings:
  - `"Fairy Maxpower Detergent de Vase Lamaie"` → `"detergent-vase"`
  - `"Sirop Capri-Sun Fairy Berry, fara zahar, 0.6 l"` → `"suc-racoritoare"`
  - `"Ciocolata cu lapte Milka, 90 g"` → `"ciocolata"`
  - `"Philadelphia Original Crema Branza Simpla 175g"` → `"branza-cascaval"`
  - `"Crema anti-rid Nivea Q10 Collagen Expert, 50 ml"` → `"ingrijire-piele"`
  - `"Carpathian Feteasca Neagra 46% alc., + 2 Pahare, 0.7L"` → `"spirtoase"`
  - `"Budureasca Feteasca Neagra vin dms"` → `"vin"`
  - `"Cafea boabe Julius Meinl Premium Espresso, 1 kg"` → `"cafea-boabe"`
  - `"Capsule cafea Jacobs Lungo 06 Classico"` → `"cafea-capsule"`
  - `"Semana Balsam Blue Whisper 75 Spalari (cu PENNY Card)"` → `"detergent-rufe"`
  - `"Sapun lichid hidratant 500 ml"` → `"igiena-personala"`
  - `""` with `category="groceries"` → `"cos-alimente"`
  - `""` with `category="home_diy"` → `"cos-casa-ingrijire"`
- `test_live_catalog_specific_visual_coverage_at_least_90_percent`: loads all unique `(category, title)` pairs from `web/site/catalog/promotions-full.json` and asserts `>= 90%` map to a specific slug (not `cos-alimente` or `cos-casa-ingrijire`).

- [ ] **Step 2: Run test to verify it fails (TDD RED)**

Run: `python3 -m unittest tests/test_product_visuals.py -v`  
Expected: FAIL with `ModuleNotFoundError: No module named 'scripts.auto_catalog.product_visuals'`.

- [ ] **Step 3: Implement `scripts/auto_catalog/product_visuals.py`**

Implement `normalize_ro`, `ALL_VISUAL_SLUGS`, priority-ordered whole-word regex rules matching Spec §5 (with explicit negative guard so `fairy` excludes `berry`/`sirop`/`capri-sun`, `spirtoase` matches high-ABV `40%–55% alc.` / `carpathian` before `vin`, and `bucatarie-vesela` runs after alcohol), and `resolve_product_visual(title, category) -> tuple[str, str]`.

- [ ] **Step 4: Run tests to verify all pass (TDD GREEN)**

Run: `python3 -m unittest tests/test_product_visuals.py -v`  
Expected: PASS (all tests OK, `>= 90%` specific coverage on real live catalog).

---

### Task 3: Wire First-Party Visuals & Safety Gates into Catalog Builder

**Files:**
- Modify: `scripts/auto_catalog/build_and_verify_catalog.py`
- Modify: `tests/test_expanded_grocery_feeds.py`

**Interfaces:**
- Consumes: `resolve_product_visual` and `PRODUCT_VISUAL_BASE_URL` from Task 2
- Produces: Rebuilt `web/site/catalog/promotions.json` (`<= 1,887,436` bytes), `promotions-full.json`, `index.json`, 42 `cities/*.json`, and `mobile/assets/town_promotions.json`, all with 100% first-party `image_url` and `"Imagine ilustrativă."` in `terms`

- [ ] **Step 1: Add failing tests in `tests/test_expanded_grocery_feeds.py`**

Add tests asserting:
- `infer_category("Sirop Capri-Sun Fairy Berry, fara zahar, 0.6 l") == "groceries"` (and `"Fairy Maxpower Detergent de Vase"` still `== "home_diy"`).
- `make_promo(...)` emits `image_url` starting with `"https://promomaps.web.app/assets/products/"`, ending with `".webp"`, and includes `"Imagine ilustrativă."` in `terms`.
- `verify_image_source(url)` accepts local `https://promomaps.web.app/assets/products/<slug>.webp` when the `.webp` file exists on disk without requiring external HTTP curl (so `carry_forward_chain_deals` works seamlessly).

- [ ] **Step 2: Run tests to verify failure (TDD RED)**

Run: `python3 -m unittest tests/test_expanded_grocery_feeds.py -v`  
Expected: FAIL on the 3 new assertions.

- [ ] **Step 3: Update `scripts/auto_catalog/build_and_verify_catalog.py`**

- Fix `infer_category()` so `fairy` only triggers `home_diy` when not paired with `berry`/`sirop`/`capri-sun`.
- Add `is_local_first_party_visual(url: str) -> bool` checking local existence under `web/site/assets/products/`, and accept it during image verification so carried-forward deals pass cleanly.
- In `make_promo()`: set `"image_url": resolve_product_visual(deal["title"], deal["category"])[1]` and include `"Imagine ilustrativă."` in `terms`.
- Add an atomic safety gate before writing any live file asserting 100% of `verified` deals have `image_url` starting with `https://promomaps.web.app/assets/products/` and existing on disk, alongside existing `LEGACY_MAX_BYTES` (`<= 1,887,436`), `42/42` cities, and `0` expired gates.

- [ ] **Step 4: Run unit tests + rebuild catalog and verify**

Run: `python3 -m unittest test_admin.py tests/test_expanded_grocery_feeds.py tests/test_product_visuals.py -v && python3 scripts/auto_catalog/build_and_verify_catalog.py`  
Expected: All unit tests PASS and `SUCCESS:` with `0` expired, `42/42` cities, `100%` first-party WebP `image_url`, and `LEGACY_OTA <= 1,887,436` bytes.

---

### Task 4: Enable First-Party Visual Rendering & `Imagine ilustrativă` Badges on Website

**Files:**
- Modify: `web/site/site.js`
- Modify: `web/site/styles.css`
- Modify: `web/site/index.html` and all `web/site/**/*.html` cache-busters

**Interfaces:**
- Consumes: `image_url` (`https://promomaps.web.app/assets/products/<slug>.webp`) from Task 3 catalog outputs
- Produces: Clean deal card thumbnails, `/p/<id>` hero visual, and homepage spotlight visual with `Imagine ilustrativă` labels and strict first-party URL filtering

- [ ] **Step 1: Add `isAuthorizedFirstPartyImage(url)` and visual rendering in `web/site/site.js`**

- Add `isAuthorizedFirstPartyImage(url)` returning `true` ONLY for `https://promomaps.web.app/assets/products/*.webp` or `/assets/products/*.webp` (rejecting any third-party host).
- In `renderDeals()`: prepend a `.deal-card-media` container with lazy-loaded `<img>` (eager for first 6 cards, `onerror` hides container cleanly) and subtle `.deal-media-tag` (`"Imagine ilustrativă"`) when `isAuthorizedFirstPartyImage(p.image_url)` is true.
- In spotlight hydration & `/p/<id>` detail hydration: render the verified first-party visual with `"Imagine ilustrativă"` caption/badge when `isAuthorizedFirstPartyImage(match.image_url)` is true.

- [ ] **Step 2: Style `.deal-card-media`, `.deal-media-tag`, and dark-mode balance in `web/site/styles.css`**

- Add clean `aspect-ratio: 16 / 10` (or `4 / 3`) rounded frame with soft neutral surface and subtle dark-mode brightness adjustment (`filter: brightness(0.94)` under `[data-theme="dark"]`) plus high-contrast subtle `.deal-media-tag` pill (`Imagine ilustrativă`).

- [ ] **Step 3: Bump cache-busters across all HTML pages (`styles.css?v=24`, `site.js?v=18`)**

- Update `styles.css?v=...` → `styles.css?v=24` and `site.js?v=...` → `site.js?v=18` across all `web/site/**/*.html` pages.

- [ ] **Step 4: Verify JS syntax and zero unsafe DOM sinks**

Run: `node --check web/site/site.js && ! grep -rnE "innerHTML|outerHTML|document\.write|\beval\(" web/site/*.js`  
Expected: Exit code `0`, zero syntax errors, zero unsafe sinks.

---

### Task 5: Update Mobile `PromotionDetailScreen` Badge (`Imagine ilustrativă`) & Bump to `v1.0.3+4`

**Files:**
- Modify: `mobile/lib/features/promotions/promotion_detail_screen.dart`
- Modify: `mobile/pubspec.yaml`
- Modify: `mobile/test/full_ui_button_and_flows_audit_test.dart`

**Interfaces:**
- Consumes: `Promotion._authorizedImageHosts` (`promomaps.web.app`) and `mobile/assets/town_promotions.json` from Task 3
- Produces: Mobile app `v1.0.3+4` displaying `Imagine ilustrativă` pill on first-party PromoMAPS images instead of `Source: <retailer>`

- [ ] **Step 1: Add failing widget test in `mobile/test/full_ui_button_and_flows_audit_test.dart`**

Pump `PromotionDetailScreen` with a `Promotion` carrying `imageUrl: 'https://promomaps.web.app/assets/products/cafea-boabe.webp'` and `sourceUrl: 'https://www.kaufland.ro/oferte.html'`. Assert:
- `find.text('Imagine ilustrativă')` finds `1` widget.
- `find.text('Source: kaufland.ro')` finds `0` widgets.
- `find.text('View offer on retailer page')` still finds `1` widget.

- [ ] **Step 2: Run widget test to verify failure (TDD RED)**

Run: `cd mobile && flutter test --no-pub test/full_ui_button_and_flows_audit_test.dart`  
Expected: FAIL (`Expected: exactly one matching candidate` for `'Imagine ilustrativă'`).

- [ ] **Step 3: Update `mobile/lib/features/promotions/promotion_detail_screen.dart` and bump `mobile/pubspec.yaml`**

- On the detail image overlay pill: when `safeImageUri.host.toLowerCase() == 'promomaps.web.app'`, display `'Imagine ilustrativă'` instead of `'Source: ${safeOfferUri.host}'` (keeping `'View offer on retailer page'` button unchanged below).
- Bump `mobile/pubspec.yaml` from `version: 1.0.2+3` to `version: 1.0.3+4`.

- [ ] **Step 4: Run `flutter analyze` and full Flutter test suite (TDD GREEN)**

Run: `cd mobile && flutter analyze --no-pub && flutter test --no-pub`  
Expected: `No issues found!` and all Flutter tests pass.

---

### Task 6: Build Signed `v1.0.3+4` APK, Upload to Google Drive, Deploy to Firebase Hosting & Verify Live

**Files:**
- Update: `PromoMap-android.apk` (signed `v1.0.3+4` binary)
- Modify: `web/site/catalog/config.json`, `web/site/update.html`, `web/site/index.html`, `web/site/site.js`

**Interfaces:**
- Consumes: Verified catalog (Task 3), website updates (Task 4), and mobile `v1.0.3+4` (Task 5)
- Produces: Live `promomaps.web.app` hosting all 36 WebP visuals + updated catalog + `v1.0.3` in-app update trigger + updated Google Drive APK

- [ ] **Step 1: Build signed `v1.0.3+4` release APK**

Run: `cd mobile && flutter build apk --release --dart-define=APP_VERSION=1.0.3 --dart-define=FIREBASE_WEB_API_KEY=AIzaSyAgIFLCyxFgvFcGzpMHC0gcH-elbh7Wijk && cp build/app/outputs/flutter-apk/app-release.apk ../PromoMap-android.apk && ls -lh ../PromoMap-android.apk`  
Expected: Release APK built cleanly.

- [ ] **Step 2: Upload signed `v1.0.3+4` APK in-place to Google Drive**

Run: `gdrive mutate update 1Oqr1P0S4UBL3dinkKlyptsyOwfHNUvtf ./PromoMap-android.apk --mime-type application/vnd.android.package-archive` (requesting custom permission if needed).  
Expected: `Updated: PromoRO-android.apk (ID: 1Oqr1P0S4UBL3dinkKlyptsyOwfHNUvtf)`.

- [ ] **Step 3: Update release version metadata to `v1.0.3` and deploy to Firebase Hosting**

Update `web/site/catalog/config.json` (`latest_app_version: "1.0.3"`), `web/site/update.html`, `web/site/index.html`, and `web/site/site.js` to `v1.0.3`, then run:
`npx -y firebase-tools@latest deploy --only hosting --project promomap-satumare-d7c1e --non-interactive`  
Expected: `Deploy complete!`.

- [ ] **Step 4: Verify all live endpoints, WebP images, and run final independent review**

Verify live HTTP 200 on `config.json` (`1.0.3`), `promotions.json` (`<= 1,887,436` bytes, `0` expired, `100%` first-party `image_url`), `index.json`, and sample `https://promomaps.web.app/assets/products/*.webp` (`Content-Type: image/webp`), then dispatch a fresh final reviewer against this spec.
