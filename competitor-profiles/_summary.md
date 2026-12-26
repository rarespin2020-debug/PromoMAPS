# Cross-Competitor Summary: Romanian Supermarket Deals & Price Aggregators

**Generated**: 2026-12-17  
**For**: PromoRO (`https://promomap-satumare-d7c1e.web.app/`)  
**Profiles Reviewed**: `Blix RO`, `Kimbino RO`, `Tiendeo RO (ShopFully)`, `Promoscore`, `LaRaft`, `RadarPreturi`, `Monitorul Prețurilor`, plus 1st-party chain apps (`Lidl Plus`, `Kaufland`) and `Flipp` (US/CA reference).

---

## 1. Landscape Overview (Are other apps doing what PromoRO does?)

**Yes — 3 clear competitor clusters operate in Romania right now, plus 1st-party retailer apps:**

1. **Digital Flyer Aggregators (`Blix`, `Kimbino`, `Tiendeo / ShopFully`, `Catalog-AZ`, `ReduceriApp`):** Show digital page-scans of weekly brochures (`Lidl`, `Kaufland`, `Auchan`, `Penny`, `Carrefour`, `Profi`, etc.) with local city/store pickers and basic shopping lists.
2. **Modern Smart-Basket & Price-History Comparators (`Promoscore`, `LaRaft`, `RadarPreturi`, earlier `BonMic`):** Parse SKU prices across supermarkets to optimize total shopping baskets and detect fake discounts via multi-week/year price history. *(Observed on `2026-12-17`: `bonmic.ro` currently centers on online promo voucher codes.)*
3. **Official Public Utility (`Monitorul Prețurilor`):** Romanian Competition Council app covering standard food prices + fuel stations.
4. **First-Party Loyalty Apps (`Lidl Plus`, `Kaufland`, `MyCLUB Auchan`):** Required at checkout for card-only discounts, which creates app fatigue and drives consumers toward multi-store aggregators.

**PromoRO's distinct positioning today:** Lightweight, ad-free, no-account-required **structured deal cards + real OpenStreetMap store pinning** across `42` Romanian county capitals (focusing currently on Kaufland, Lidl, and Auchan).

---

## 2. Comparison Matrix

| App / Platform | Core Format | Store Map / City Focus | Smart Basket | Ads / Paywall | Top User Complaint |
|---|---|---|---|---|---|
| **PromoRO (Yours)** | Structured deal cards + native/web explorer | `42` cities + exact OSM store coordinates | Quick savings basket | **Free, 0 ads, no forced login** | Currently `3` chains (`Kaufland`, `Lidl`, `Auchan`), no Play Store listing yet |
| **Blix RO** | Raster flyer viewer + loyalty wallet | City selector + nearby stores | Basic list from flyers | Ad-supported | Pop-up ads, slow zoom/lag on older phones, occasional late flyers |
| **Kimbino / Tiendeo** | Digital flyer viewer + mall/store maps | Strong city/local store SEO & geo-alerts | Basic shopping list | Heavy ads (`Kimbino` ~\$0.99/mo ad-free) | Forced ads blocking prices, battery drain from background GPS (`Tiendeo`), misplaced pins |
| **Promoscore** | SKU price history (`A–E` score) + flyers | Geolocation + shared family lists | Equivalent basket comparison | Free consumer app | Complex multi-buy promo parsing (`2nd -50%`), account prompt, minor UI bugs |
| **LaRaft** | SKU price comparison + `60d+` history | National online/chain index | Optimal 1-store basket + share link | Freemium (free search cap + Premium) | Missing images (`32%`), scraper pack-size mismatch (`400g` vs `500g`), search caps |
| **RadarPreturi** | Multi-vertical (Food + Fuel + DIY + Pharma) | Fuel by station + chain prices | Paste-list basket optimizer | Free (voluntary support) | Out-of-stock local stores, SKU matching gaps across retailers |
| **Monitorul Prețurilor** | Government food & fuel price table | City / store map | No cross-store smart optimizer | Free (state utility) | Outdated shelf prices, clunky UX, closed/rebranded stores still listed |

---

## 3. The 8 Recurring Mistakes Users Hate (What PromoRO Must Avoid)

Synthesized across verified Google Play, Apple App Store, and Romanian `r/roFrugal` / `r/Romania` complaints (`2026-12-17`):

1. **Ad overload & ads covering prices (`Kimbino`, `ShopFully`, `Blix`):** Forced interstitials before opening a deal or sticky banners hiding prices are the #1 reason users leave 1-star reviews and uninstall. **Rule:** If PromoRO ever monetizes, keep deals readable with zero interstitials and zero banners overlapping prices.
2. **Breaking under ad-blockers / Private DNS (`Flipp`, `Lidl Plus`):** Tech-savvy Android users run Private DNS (`NextDNS` / `AdGuard`). Avoid ad/telemetry dependencies that crash the app or return blank screens when blocked.
3. **Raster PDF/flyer zoom pixelation & high data usage (`Blix`, `Flipp`):** Scrolling giant flyer images lags on budget phones and wastes mobile data. Keep PromoRO's structured text + product thumbnail architecture fast and lightweight.
4. **Inaccurate unit/pack matching (`LaRaft`, `RadarPreturi`, `Monitorul Prețurilor`):** Comparing `"lapte"` across mismatched weights (`400g` vs `500g` or baby formula vs milk) destroys trust. Always display unit/package size clearly (`kg`, `L`, `g`) and calculate **price per unit** (`lei/kg`, `lei/L`) cleanly rather than fuzzy-merging different SKUs.
5. **No clear data freshness timestamp & expired deals (`Monitorul Prețurilor`, `Kimbino`, `ShopFully`):** Users get furious when they walk into a store and the promo expired yesterday. PromoRO's strict `valid_to >= today` filter + visible `"Valabil până la YYYY-MM-DD"` + update timestamp is a major trust differentiator — make update time even more prominent.
6. **Misplaced or closed stores on the map (`Tiendeo`, `Monitorul Prețurilor`):** Tiendeo explicitly maintains a *"Magazin localizat incorect pe hartă"* form because stale pins ruin map apps. Add a 1-tap **"Raportează magazin / preț greșit"** button on deal/store views pointing cleanly to `/support.html` (pre-filled with deal/store ID).
7. **Continuous background GPS battery drain (`Tiendeo`):** Requesting always-on background location triggers OS battery warnings and uninstalls. Stick to manual `42`-city selection + foreground-only location when the user opens the map.
8. **Forced login / mandatory terms walls / OS lockouts (`Lidl Plus`, `Kaufland`, `LaRaft` caps):** Forcing account creation or capping basic product searches turns away first-time users, and cutting off older Android versions locks out budget shoppers (the core audience for grocery discounts!).

---

## 4. High-Leverage Opportunities Identified for PromoRO

1. **"Actualizat azi la HH:MM" + Preț per kg/L:** Show exact catalog refresh time prominently and display normalized unit price (`lei/kg`, `lei/L`) on deals where weight/volume is available — directly answering `r/roFrugal`'s biggest complaint about comparators.
2. **Real-Discount Verification Badge (`Istoric / Scor` lite):** Without building full `7`-year Promoscore complexity, tracking even `30–60` days of price snapshots in `promotions.json` lets PromoRO verify *"Cel mai mic preț din ultimele 30 de zile"* (directly mirroring Romania's legal OG 99/2000 reference price expectations).
3. **Silent Card-Condition Flagging:** Clearly mark deals requiring **Lidl Plus / Kaufland Card** when known, so users aren't surprised at checkout (`Kaufland` / `Promoscore` pain point).
4. **Expand Beyond 3 Chains (`Penny`, `Carrefour`, `Profi`, `Mega Image`) cleanly:** Users on `r/roFrugal` overwhelmingly compare `7–10` chains; expanding even to `Penny` + `Carrefour` next unlocks `>75%` of neighborhood discount coverage across Romania.
5. **1-Tap Bad-Pin / Wrong-Price Report + Store-Open Hours:** Keeps OSM store locations pristine without manual auditing across `42` cities.
