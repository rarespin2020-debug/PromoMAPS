# PromoRO — Expanded Live Grocery Feeds Design (5 Chains, Zero UI Clutter)

**Date:** 2026-12-20  
**Status:** Ready for Approval  
**Scope:** Project — Backend catalog ingestion, 42-city OSM store coverage, backward-compatible two-tier sharded catalog delivery, and website 5-chain UI for **Kaufland, Lidl, Auchan, Carrefour, and Penny**.

---

## 1. Intent & Why

PromoRO currently publishes `638` active promotions across `42` Romanian county cities (`12–40` deals/city) from `3` grocery chains (`Kaufland`, `Lidl`, `Auchan`). That feels thin for a nationwide Romanian app — especially when shoppers search for everyday staples (`lapte`, `cafea`, `ulei`, `detergent`).

PromoRO's advantage is being a **fast, clean, grocery-first local deals app** (not an overcrowded online electronics tracker like Compari.ro / Altex). The goal is to **4×–6× real, live, non-catalog-only grocery & household deals across Romania** while keeping the UI calm and uncluttered, protecting Firebase Spark's `10 GB/mo` quota, and upgrading all already-installed `v1.0.1` mobile apps automatically via OTA with zero app reinstall required.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
1. **Deepen live extraction from existing 3 chains** (beyond flyers/TV ads):
   - **Auchan:** Paginate Auchan's live public VTEX e-commerce API (`auchan.ro/api/catalog_system/pub/products/search`) across pages `0..249` (5 pages × 50 items) instead of stopping at page 1 (`36` items / `28` cap), prioritizing groceries & household essentials (`100–160` unique deals).
   - **Kaufland:** Stop discarding two-thirds of Kaufland's `200+` live web JSON offers (lift `pick_kaufland` cap `64` → `180`) and merge unique offers across weekly + TV/weekend/Kaufland Card public endpoints.
   - **Lidl:** Scan up to `40` `robots.txt`-allowed live offer campaign pages (`oferte-de-luni`, `oferte-de-joi`, `super-weekend`, `piata-lidl`, `brutaria-lidl`, `lidl-plus`, active food theme weeks) and lift `pick_lidl` cap `36` → `100`.
2. **Add 2 high-reach Romanian grocery chains: Carrefour & Penny:**
   - **Penny (`penny.ro/oferte`):** Parse structured SSR offers from `__NUXT_DATA__` (`robots.txt` has zero disallow rules; target `40–100` unique deals).
   - **Carrefour (`carrefour.ro/bacanie-carrefour/...`):** Parse live online grocery/household discounts from public category pages (strictly respecting `robots.txt` disallows on `/catalogsearch`, `/catalog/product`, `/customer`; target `60–120` unique deals).
   - Map real verified OpenStreetMap (OSM) store locations for **Carrefour** and **Penny** across all `42` county cities (`scripts/auto_catalog/osm_all_42_cities.json` + `mobile/assets/verified_stores.json`).
3. **Two-tier catalog delivery (Web full depth + Zero-update mobile upgrade):**
   - **Website:** Serves the full **`~3,000–4,200` deals across all 5 chains** via compact per-city shards (`/catalog/cities/<slug>.json`, `~10–18 KB` gzip/city) + `/catalog/index.json` + `/catalog/promotions-full.json`.
   - **Mobile (`v1.0.1` existing installs):** Continues syncing `/catalog/promotions.json`, now strictly bounded at **`<= 1.80 MB` raw** (`~1,200–1,400` balanced deals across all 5 chains & 42 cities — double today's `638` with **zero app update/reinstall required**!).

### Non-Goals
- **No Mega Image** (explicitly excluded by user).
- **No electronics-only megastores** (Altex, Media Galaxy, Flanco, eMAG).
- **No Profi** (`www.profi.ro` sits behind a Cloudflare bot challenge; PromoRO never bypasses bot/CAPTCHA challenges).
- **No mobile `v1.0.2` APK rebuild or city-aware mobile sync rewrite in this phase** (chosen by user: defer to a later `v1.0.2` release).
- **No crowd-sourced / shelf-clearance user posting** yet.

### Anti-Goals
- **Overcrowded UI:** Burying groceries under clutter, extra map pin color noise, or repeated duplicate cards.
- **Non-grocery spam:** Letting toys, ornaments, or random general merchandise from Auchan/Carrefour drown out food & household staples.
- **Silent OTA breakage:** Letting `/catalog/promotions.json` exceed `2.0 MB` raw and breaking OTA updates on existing `v1.0.1` installs.
- **Broken images or expired deals:** Any deal with `valid_to < today`, invalid discount, or non-200 image URL reaching production.

---

## 3. Constraints

1. **Strict `robots.txt` Compliance:** Every fetched URL passes live `urllib.robotparser` checks for both `PromoROBot` and `*` before fetching. Zero bot/CAPTCHA bypasses.
2. **Legacy `v1.0.1` Payload Cap (`<= 1.80 MB` raw):** `/catalog/promotions.json` MUST NEVER exceed `1,887,436` bytes (`1.80 MB`) raw and `revoked_ids <= 250` so `v1.0.1` phones (`_maxPayloadBytes = 2 MB`) always sync cleanly.
3. **Firebase Spark Bandwidth (`10 GB/mo`):** Per-city shards stay compact (`~10–18 KB` gzip/city). Website homepage loads `/catalog/index.json` (`< 10 KB` gzip) and lazy-loads only the user's chosen city shard.
4. **Atomic Safety Gates:** Before overwriting any live catalog file, enforce: `42/42` cities covered, `>= 3` active chains (target `5/5`), `0` expired deals, `0` future-only deals, `0` invalid prices, `100%` HTTP-verified HTTPS product images, and `promotions.json <= 1.80 MB`.

---

## 4. Approaches Considered

| Approach | Summary | Trade-offs | Decision |
| :--- | :--- | :--- | :---: |
| **Option 1 — Deepen Existing 3 Chains Only** | Paginate Auchan VTEX API, uncap Kaufland & Lidl live web feeds, lift `12`-deal city caps. | Fastest, zero new scrapers — *but* limited to 3 chains. | Folded into chosen plan |
| **Option 2 + Option 1 (Web/Backend Full + Instant OTA Mobile Upgrade)** | Deepen Kaufland/Lidl/Auchan + add Carrefour & Penny (no Mega Image); website serves full `3,000–4,200` deals via city shards, while existing `v1.0.1` mobile apps automatically jump to `~1,200–1,400` 5-chain deals via `<= 1.80 MB` `promotions.json`. | Keeps scope tight, ships zero-reinstall mobile win immediately, defers `v1.0.2` mobile city-shard sync to later. | **Chosen by user** |
| **Option 2 + Mobile `v1.0.2` City-Shard Rewrite Now** | Same as above + rewrite `LiveCatalogSyncService` for per-city mobile sync and ship `v1.0.2` APK/IPA now. | Larger scope and requires rebuilding/distributing new binaries before launch. | Deferred by user |
| **Option 3 — Crowd / Local Shelf Clearance** | Shoppers & local shops post in-store-only discounts. | Cold-start problem with 0 registered accounts today. | Deferred |

---

## 5. Architecture & Decided Details

### 5.1 Live Data Ingestion (`scripts/auto_catalog/`)
1. **Auchan (`fetch_live_sales.py`):** Paginate VTEX search (`_from=0..249`, 5 × 50 items, `0.5s` polite delay, `robots.txt` checked). Score/filter to prioritize real groceries & household staples (`>= 75%` of pool), filtering out seasonal ornaments/toys. Target **`100–160`** unique deals.
2. **Kaufland (`fetch_live_sales.py`):** Merge unique discounted offers from `saptamana-curenta.html` (`200+` live offers) + `oferte-saptamanale-tv.kloffers.storeName=RO1000.json` + additional public weekly/weekend offer sections when `robots.txt`-allowed. Lift `pick_kaufland` cap `64` → **`180`**.
3. **Lidl (`fetch_lidl_campaigns.py`):** Expand campaign scan up to `40` `robots.txt`-allowed live offer pages on `lidl.ro`; lift `pick_lidl` cap `36` → **`100`**.
4. **Penny (`fetch_penny_offers.py`):** Check `penny.ro/robots.txt`, fetch `https://www.penny.ro/oferte` (and linked active offer subpages), decode `__NUXT_DATA__` SSR payload for promo price, regular/strike price, validity dates, verified HTTPS product image, and source link. Target **`40–100`** unique deals.
5. **Carrefour (`fetch_carrefour_offers.py`):** Check `carrefour.ro/robots.txt`, fetch curated public grocery & household category pages under `https://carrefour.ro/bacanie-carrefour/alimente/...` (strictly avoiding disallowed `/catalogsearch` & `/catalog/product`). Target **`60–120`** unique deals.
   - *(Designer call)* **Online-price validity:** Because Magento category cards do not publish a promo end date, assign Carrefour online deals the same proven **2-day rolling window (`today .. today+2d`)** and online-price disclaimer used by Auchan (`"Preț online verificat azi; prețurile dinamice pot varia la raft sau pe site-ul comerciantului. PromoRO nu vinde acest produs."`).
6. **42-City OSM Store Coverage (`osm_all_42_cities.json` + `verified_stores.json`):**
   - Harvest real OSM coordinates & addresses for **Carrefour** and **Penny** across all `42` Romanian county cities (up to `2` stores/chain/city; `3` in Bucharest & Satu Mare) and merge into `osm_all_42_cities.json`, `TOWN_STORES`, and `mobile/assets/verified_stores.json`.
   - *(Designer call)* **Carrefour store format:** Restrict OSM harvest to **Carrefour Hypermarket & Carrefour Market** (explicitly excluding **Carrefour Express** convenience stores where shelf prices differ from hypermarket/online offers).
7. **Graceful Partial-Chain Degradation *(Designer call)*:**
   - If any 1–2 chains fail to fetch or parse on a given morning run (e.g., transient 503 or layout change), `build_and_verify_catalog.py` carries forward that chain's still-valid (`valid_to >= today`, `<= 7d` old, live-image-verified) deals from the previous live `/catalog/promotions-full.json` (or local fallback) instead of wiping the chain or aborting the entire update.
   - The safety gate requires `>= 3` active chains symmetrically (no single chain can take down the other 4).
8. **Loyalty-Card-Only Offers *(Designer call)*:**
   - When a parsed offer is explicitly flagged as member-only (`Kaufland Card`, `Lidl Plus`, `PENNY Card`), append a clear plain-text indicator (e.g. `(cu Kaufland Card)` / `(cu Lidl Plus)` / `(cu PENNY Card)`) to the deal's `terms` (and concise tag in description) so shoppers see the condition immediately without breaking `v1.0.1` JSON schema. Full structured loyalty badges remain in `PREMIUM_ROADMAP.md`.

### 5.2 Two-Tier Catalog Sharding (`build_and_verify_catalog.py`)
1. **Per-City Shards (`/catalog/cities/<slug>.json`) — Full Depth (`~3,000–4,200` nationwide):**
   - Balanced chain weights across available chains in each city (`Kaufland`, `Lidl`, `Carrefour`, `Penny`, `Auchan`), targeting `~100–120` deals in Bucharest/Satu Mare, `~80–90` in Tier-1 cities (Cluj, Timișoara, Iași, Brașov, Constanța, Craiova), and `~60–75` in all other county capitals.
2. **Full Nationwide Feed (`/catalog/promotions-full.json`):**
   - Contains the complete `~3,000–4,200` verified deals for website nationwide search (`"Toate orașele"`), `/carrefour.html`, `/penny.html`, and `/p/<id>` deal lookups.
3. **Compact Index (`/catalog/index.json`, `< 10 KB` gzip):**
   - City manifest (`42` cities with counts, store counts, shard URLs), `by_chain` across all 5 chains, and top `30` balanced featured deals across all 5 chains for instant homepage paint.
4. **Legacy Mobile Feed (`/catalog/promotions.json`, strictly `<= 1.80 MB` raw):**
   - Automatically selects the top balanced deals across all `5` chains and all `42` cities (`~1,200–1,400` deals), dynamically trimming proportionally per city if serialized bytes would exceed `1,887,436` bytes (`1.80 MB`). Keeps `revoked_ids <= 250` and updates `mobile/assets/town_promotions.json` in lockstep.

### 5.3 Website & Mobile UI (Clean, Uncluttered)
1. **Website (`web/site/`):**
   - Add **Carrefour** and **Penny** filter pills to `#chain-pills` in `index.html` + clean WCAG-AA brand badges in `styles.css`.
   - Add dedicated SEO pages `web/site/carrefour.html` and `web/site/penny.html`, and update `sitemap.xml`, `index.html` JSON-LD `ItemList`, and footer links.
   - Update `web/site/site.js`:
     - Homepage still loads `/catalog/index.json` first and lazy-loads `/catalog/cities/<slug>.json` on city selection.
     - Nationwide `"Toate orașele"` search/filtering, chain landing pages, and `/p/<id>` shared deal lookups load `/catalog/promotions-full.json` (with fallback to `/catalog/promotions.json`) so every sharded deal opens cleanly when shared.
     - Keep 12-card pagination + nationwide title deduplication so results stay scannable.
     - Bump JS/CSS cache-busters cleanly (`site.js?v=16`, `styles.css?v=19`).
2. **Mobile App *(Designer call — minimal, zero clutter)*:**
   - Do **not** rebuild `LiveCatalogSyncService`, add rainbow map pin colors, or crowd the map with new filter chips in this phase. Mobile's existing dynamic chain dropdown (`map_screen.dart:3810`) automatically lists Carrefour and Penny as soon as OTA `/catalog/promotions.json` syncs!
   - Update only static chain attribution text (e.g., `mobile/lib/features/settings/legal_screen.dart` / `about_attribution_screen.dart`) so Carrefour & Penny are cleanly attributed in code for the next build.

---

## 6. Verification & Rollout

- Live `robots.txt` check logs `ALLOWED` for all 5 chains.
- Atomic pipeline gate verifies: `42/42` cities, `>= 3` chains (target `5/5`), `0` expired, `0` future, `0` bad prices, `100%` live HTTP 200/206 `image/*`, and `promotions.json <= 1.80 MB`.
- Run `scripts/auto_catalog/run_auto_update.sh` end-to-end, run `node --check web/site/site.js`, run `cd mobile && flutter test --no-pub && flutter analyze --no-pub`, deploy to Firebase Hosting, and verify live `index.json`, `promotions.json`, `promotions-full.json`, `/carrefour.html`, `/penny.html`, and sample city shards.

---

## 7. Left to the Builder

- Exact HTML/JSON traversal details for Penny `__NUXT_DATA__` and Carrefour Magento category cards.
- Exact grocery-vs-non-grocery keyword scoring weights for Auchan VTEX pagination.
- Exact WCAG-AA badge colors for Carrefour and Penny in light & dark mode CSS.
- Whether Carrefour & Penny fetchers live in standalone helper scripts (`fetch_carrefour_offers.py`, `fetch_penny_offers.py`) invoked by `run_auto_update.sh` or modular functions inside `fetch_live_sales.py`.
