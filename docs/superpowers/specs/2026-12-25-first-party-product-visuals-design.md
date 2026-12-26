# First-Party Product Visual Library — Design Spec

**Date:** 2026-12-25  
**Project:** PromoMAPS (`https://promomaps.web.app` + Flutter mobile app)  
**Status:** Approved (Option 1 — Website + Catalog + `v1.0.3` Mobile Release)

---

## 1. Intent & Why

Currently, PromoMAPS strips all third-party retailer catalog photos (`image_url: ""` in `build_and_verify_catalog.py`, allowlist restricted to `promomaps.web.app` in `mobile/lib/data/models/promotion.dart`, and image rendering omitted in `web/site/site.js`) to remain 100% compliant with Romanian/EU copyright law (Law 8/1996) and trademark law (Law 84/1998).

While legally clean, blank cards and generic category icons make the catalog harder to scan and less engaging. The user wants **every deal card across the mobile app and website to look clean, scannable, and appetizing** using **illustrative, completely unbranded product visuals** rather than chasing exact branded packshots or third-party licenses.

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- **100% visual coverage** across all ~2,800+ active promotions (all 5 chains: Kaufland, Lidl, Auchan, Carrefour, Penny; all 42 Romanian cities).
- **Zero copyright / trademark liability:** 100% first-party AI-generated studio product imagery owned by PromoMAPS, containing **zero brand names, zero logos, zero readable text, and zero recognizable third-party packaging**.
- **Zero app reinstall required for existing `v1.0.2` users:** Host all visuals on `https://promomaps.web.app/assets/products/<slug>.webp`, which ALREADY satisfies `Promotion._authorizedImageHosts = {'promomaps.web.app'}`. Existing phones receive visuals automatically via OTA catalog sync.
- **Consumer-protection transparency (ANPC / OG 99/2000):** Clearly label illustrative visuals (`Imagine ilustrativă`) on both web cards/detail pages and inside promotion `terms` (and detail view) so no shopper mistakes an illustrative visual for exact brand packaging.
- **High accuracy & zero absurd mismatches:** Deterministic whole-word Romanian keyword classifier with explicit priority ordering (e.g., *cafea* before *cremă*, *detergent* before *lămâie*, *vin/bere/whisky* before *fructe*, *biscuiți/ciocolată* before *lapte*) so e.g. *Fairy Lămâie* shows dish soap, never lemons, and *Ciocolată cu lapte* shows chocolate, never a milk carton.
- **Fast, lightweight delivery:** Optimized 512×512 WebP thumbnails (`~15–30 KB` each, `< 1.1 MB` total across the entire library), cached with `Cache-Control: public, max-age=86400, s-maxage=604800` (already configured in `firebase.json`).

### Non-Goals
- Showing exact branded retail packaging or per-SKU packshots.
- Scraping, proxying, re-hosting, or hotlinking any retailer or Open Food Facts photo.
- Adding a separate paid image CDN or runtime AI generation per deal.

### Anti-Goals
- Never emit any third-party `image_url` host in published catalogs or render non-`promomaps.web.app` URLs on web/mobile.
- Never show misleading food/non-food mismatches (e.g., detergent showing fruit, cream cheese showing skincare, vodka showing water).
- Never break the `<= 1,887,436` bytes (`1.80 MB`) legacy OTA ceiling on `web/site/catalog/promotions.json`.

## 3. Approaches Considered

| Approach | Summary | Trade-offs | Decision |
| :--- | :--- | :--- | :--- |
| **A — First-Party AI Studio Library** | Generate 36 cohesive, unbranded studio-lit product visuals hosted on `promomaps.web.app/assets/products/*.webp`; map via Romanian taxonomy classifier. | Illustrative rather than exact brand packaging; one-time asset generation effort (~10 min). **100% coverage, 0 copyright/attribution risk, uniform luxury look, instant OTA on v1.0.2.** | **Selected (User choice)** |
| **B — Self-Hosted CC0 Stock Photos** | Curate 36 CC0 stock photos from Wikimedia/Unsplash/Pexels. | Inconsistent lighting/backgrounds; hard to find clean CC0 shots for Romanian staples (*cașcaval, cârnați, balsam rufe*); requires per-file provenance tracking. | Rejected |
| **C — Hybrid Open Food Facts + Fallback** | Match Open Food Facts (CC-BY-SA) packshots + fallback. | Casual smartphone snapshots clash visually; title-only matching risks wrong flavor/weight; CC-BY-SA attribution & share-alike obligations. | Rejected |

## 4. Visual Direction (My Call — User May Override)

- **Art style (Builder/Designer call):** **Clean editorial studio photography** — single subject or neat small arrangement centered on a soft, warm-neutral studio surface (`#F4F2EE` subtle gradient) with gentle natural side lighting and soft contact shadow.
- **Why this call:** Matches PromoMAPS's refined editorial light & dark themes, integrates seamlessly inside both light cards and dark-mode elevated cards (framed with subtle rounded corners), and feels immediately trustworthy and appetizing for Romanian grocery shopping.
- **Hard visual rules for every generated image:**
  - Square `1:1` composition with generous ~15% breathing margin so circular/rounded card crops (`60×60` mobile thumbnail, `16:10`/`4:3` web card, `210px` mobile detail banner) never clip the subject.
  - **Zero text, zero numbers, zero brand labels, zero logos, zero watermarks.** Any bottles/boxes/tubes are minimal blank matte glass, kraft paper, ceramic, or plain unbranded containers.
  - Saved as `512×512` WebP (`quality=82`, target `12–30 KB` each) under `web/site/assets/products/<slug>.webp`.

## 5. Product Visual Taxonomy (36 Visuals)

Priority-ordered buckets (higher-specificity / non-food / prepared-item rules match BEFORE generic ingredient words):

### Household, Cleaning, Personal Care & Non-Food (Matched FIRST so scents like "lămâie" or "lapte" never misclassify as food — note beverage/food exceptions like `Capri-Sun Fairy Berry` are guarded before dish soap, and `bucatarie-vesela` runs AFTER alcohol so `+ 2 pahare` gift packs map to spirits/wine)
1. `detergent-rufe` — Laundry detergent & fabric softener (*detergent rufe, persil, ariel, dero, omo, perwoll, balsam rufe, semana, lenor, capsule rufe*)
2. `detergent-vase` — Dishwashing & kitchen cleaner (*detergent vase, fairy (excluding "fairy berry" / syrup / drink context), pur, somat, finish*)
3. `curatenie-casa` — Surface, bathroom, glass & air fresheners (*cif, domestos, bref, clin, ajax, igienizant, dezinfectant, odorizant, glade, bureti, saci menaj*)
4. `hartie-igienica` — Toilet paper, paper towels & tissues (*hârtie igienică, prosop hârtie, șervețele, zewa, milde*)
5. `ingrijire-piele` — Skincare, face/body creams, serums, micellar water (*cremă de față, antirid, ser, serum, apă micelară, nivea, loreal, garnier, elmiplant, dove*)
6. `igiena-personala` — Oral care, deodorant, shower gel, shaving, feminine hygiene (*pastă de dinți, colgate, apă de gură, listerine, deodorant, gel de duș, șampon, săpun, gel de ras, aparat ras, gillette, absorbante, bella*)
7. `bebelusi-scutece` — Baby diapers & wipes (*scutece, pampers, șervețele umede, bebeluș*)
8. `hrana-animale` — Pet food & treats (*hrană câini, hrană pisici, whiskas, pedigree, purina, felix, litieră*)
9. `electrocasnice-casa` — Small electronics, appliances, speakers, remotes, home tools (*boxă, telecomandă, aspirator, perie electrică, fier de călcat, masă de călcat, ecran led, philips, parkside, auto, aditiv*)

### Beverages & Alcohol (Matched BEFORE tableware & generic fruit/dairy words so "+ 2 pahare" gift packs and "Fairy Berry" syrup classify accurately)
10. `cafea-boabe` — Roasted coffee beans, ground & instant coffee (*cafea, espresso, jacobs, lavazza, doncafe, tchibo, julius meinl, melitta, amigo, sirop cafea*)
11. `cafea-capsule` — Coffee capsules & pods (*capsule cafea, nespresso, dolce gusto, tassimo*)
12. `ceai` — Tea & herbal infusions (*ceai, infuzie, mușețel, mentă*)
13. `spirtoase` — Spirits, single-malt, whisky, vodka, gin, rum, cognac, liqueurs (*vodka, whisky, whiskey, coniac, cognac, rom, gin, tequila, lichior, divin, palincă, carpathian, 40%–50% alc., absolut, bacardi, martell, disaronno, glenfiddich, aperitiv*)
14. `vin` — Red, white, rosé & sparkling wine (*vin, prosecco, spumant, frizzante, fetească (when not high-ABV spirit), cabernet, merlot, sauvignon, budureasca, cotnari, cinzano*)
15. `bere` — Beer & cider (*bere, cidru, lager, pils, amstel, moretti, ciucaș, ursus, timișoreana, heineken, leffe, kronenbourg, desperados*)
16. `suc-racoritoare` — Soft drinks, syrups, fruit juices, iced tea, tonics, energy drinks (*suc, sirop, nectar, cola, pepsi, fanta, sprite, mountain dew, apă tonică, energizant, electroliți, capri-sun, băutură carbogazoasă*)
17. `apa-minerala` — Still & sparkling bottled water (*apă minerală, apă plată, borsec, dorna, bucovina, aqua carpatica*)
18. `bucatarie-vesela` — Tableware, cookware, glasses, home goods (*serviciu de masă, farfurii, pahare, tigaie, oală, cratiță, luminarc, tefal*)

### Sweets, Bakery & Snacks (Matched BEFORE milk/fruit words)
19. `ciocolata` — Chocolate bars, pralines, truffles (*ciocolată, milka, lindt, heidi, praline, bomboane de ciocolată, choco*)
20. `tort-prajituri` — Cakes, pastries, croissants, muffins, donuts, ice cream (*tort, prăjitură, brioșe, croissant, plăcintă, cozonac, desert, profiterol, înghețată, blat de tort, aluat*)
21. `biscuiti-dulciuri` — Biscuits, wafers, cookies, candies, gummies (*biscuiți, napolitane, fursecuri, bomboane, jeleuri, acadele, halva*)
22. `chipsuri-snacks` — Chips, pretzels, popcorn, nuts, seeds (*chipsuri, lay's, chio, covrigei, toortitzi, popcorn, arahide, alune, fistic, migdale, semințe, crochete, snacks*)
23. `paine-brutarie` — Fresh bread, baguettes, rolls (*pâine, baghetă, chifle, lipie, franzelă, toast*)

### Fresh Meat, Fish, Dairy & Produce
24. `carne-porc-vita` — Fresh pork, beef & minced meat (*porc, ceafă, spată, cotlet, mușchiuleț, costiță, fleică, carne tocată, vită, mânzat, burtă, ficat*)
25. `carne-pui` — Fresh chicken, turkey & poultry (*pui, piept de pui, pulpe, aripi, curcan*)
26. `mezeluri-carnati` — Sausages, salami, ham, bacon, hot dogs (*cârnați, salam, șuncă, cabanos, crenvurști, bacon, kaizer, mușchi file, parizer, pate*)
27. `peste-fructe-mare` — Fresh/frozen fish, caviar, seafood (*pește, somon, macrou, hering, păstrăv, ton, icre, creveți, fructe de mare*)
28. `lapte-vegetal` — Milk, UHT milk, oat/almond plant milk, cream (*lapte, băutură din ovăz, băutură vegetală, frișcă, smântână, cremă pentru desert*)
29. `iaurt-desert-lactat` — Yogurt, kefir, sana, ayran (*iaurt, chefir, sana, ayran, lapte bătut*)
30. `branza-cascaval` — Cheese, telemea, cașcaval, cream cheese, butter (*brânză, cașcaval, telemea, mozzarella, parmezan, cremă de brânză, philadelphia, hochland, unt, margarină*)
31. `fructe-proaspete` — Fresh fruit (*mere, pere, banane, portocale, clementine, mandarine, lămâi, struguri, căpșuni, zmeură, afine, kiwi, rodii, avocado, curmale, ananas, mango, fructe*)
32. `legume-proaspete` — Fresh vegetables & mushrooms (*roșii, castraveți, ardei, cartofi, ceapă, usturoi, morcovi, varză, salată, ciuperci, dovlecei, vinete, fasole verde, legume*)

### Pantry Staples & Clean Fallbacks
33. `paste-orez-faina` — Pasta, rice, flour, sugar, cornmeal, oats, cereals (*paste, spaghetti, penne, farfalle, orez, făină, mălai, zahăr, cereale, musli, ovăz, griș*)
34. `ulei-conserve-sosuri` — Cooking oil, olive oil, vinegar, canned goods, sauces, spices (*ulei, oțet, conserve, bulion, pastă de tomate, sos, ketchup, maioneză, muștar, măsline, murături, condimente, miere, dulceață, gem, cacao*)
35. `cos-alimente` — General grocery fallback (fresh unbranded grocery basket)
36. `cos-casa-ingrijire` — General home/pharmacy/other fallback (minimal household essentials)

## 6. Architecture & Integration

1. **Asset Generation & Optimization Pipeline (Builder call):**
   - Generate the 36 `1:1` visuals via the built-in `image-generator` subagent (Nano Banana, zero external API keys/costs), then resize to `512×512` using macOS `/usr/bin/sips` and encode to WebP (`quality=82`) using `/opt/homebrew/bin/cwebp`, saved at `web/site/assets/products/<slug>.webp`.
   - Visually inspect generated samples to guarantee zero garbled text, zero brand logos, and cohesive lighting.
2. **Taxonomy Classifier (`scripts/auto_catalog/product_visuals.py`):**
   - Pure Python module with diacritic-normalized whole-word regex matching (`normalize_ro`), priority-ordered rules (the 36 slugs above), and `resolve_product_visual(title: str, category: str) -> tuple[str, str]` returning `(slug, "https://promomaps.web.app/assets/products/<slug>.webp")`.
   - Full unit test suite in `tests/test_product_visuals.py`:
     - Verifies every single slug in the taxonomy maps to an existing `.webp` file under `web/site/assets/products/` with size `<= 60 KB`.
     - Verifies tricky collision cases (*Fairy Lămâie* → `detergent-vase`, *Sirop Capri-Sun Fairy Berry* → `suc-racoritoare`, *Ciocolată cu lapte* → `ciocolata`, *Cremă de brânză* → `branza-cascaval`, *Nivea Cremă antirid* → `ingrijire-piele`, *Carpathian Fetească Neagră 46% alc., + 2 Pahare* → `spirtoase`, *Budureasca Fetească Neagră vin* → `vin`, *Cafea boabe* → `cafea-boabe`, *Capsule cafea* → `cafea-capsule`, *Săpun lichid* → `igiena-personala`).
     - Verifies `>= 90%` of real titles in `web/site/catalog/promotions-full.json` hit a specific product slug (not the generic fallback).
3. **Catalog Builder (`scripts/auto_catalog/build_and_verify_catalog.py`):**
   - Keep existing upstream retailer image/link liveness checks as an ingestion quality signal (skipping external HTTP verification for carried-forward `promomaps.web.app/assets/products/` URLs by checking local disk presence instead).
   - Fix `infer_category()` so *Capri-Sun Fairy Berry* / syrups classify as `groceries` instead of `home_diy` (`fairy` only triggers `home_diy` when not paired with `berry`/`sirop`/`capri-sun`).
   - Set `"image_url": resolve_product_visual(title, category)[1]` on every published promotion.
   - Include `"Imagine ilustrativă."` in `terms` (keeping `terms` full legal copy intact).
   - Enforce a new safety gate asserting 100% of published `image_url` values start with `"https://promomaps.web.app/assets/products/"` and exist on disk.
   - Keep `LEGACY_MAX_BYTES = 1_887_436` (`1.80 MB`) strictly unchanged (accepting automatic trimming of the legacy OTA subset from ~1,307 to ~1,225 balanced deals across all 42 cities & 5 chains so `v1.0.1` installs remain 100% safe; *my call*).
   - Leave legacy unused `scripts/promo_ingest/auto_actualise.py` & `mobile/lib/data/town_promotions_catalog.dart` fallback tables untouched in this phase (*my call*).
4. **Website Rendering (`web/site/site.js`, `web/site/styles.css`, `web/site/index.html`):**
   - Add `isAuthorizedFirstPartyImage(url)` in `site.js` strictly accepting `https://promomaps.web.app/assets/products/` (or relative `/assets/products/`).
   - Render `.deal-card-media` / `.deal-img-wrap` cleanly inside each `.deal-card` (lazy-loaded after first 6 cards, with subtle corner pill `Imagine ilustrativă` on `/p/<id>` and caption/badge on the catalog grid), plus update the `/p/<id>` detail image box and homepage spotlight visual.
   - Ensure dark mode & light mode card frames have soft studio contrast without harsh white boxes in dark mode (`border-radius`, subtle border, gentle brightness balance).
   - Bump cache-busters cleanly past current versions (`styles.css?v=24`, `site.js?v=18`) across all HTML pages.
5. **Mobile App Enhancement (`mobile/lib/features/promotions/promotion_detail_screen.dart`):**
   - Existing `v1.0.2` installs ALREADY accept `https://promomaps.web.app/assets/products/*.webp` via `Promotion._authorizedImageHosts`, **NOTE:** `promotion_detail_screen.dart:421-442` currently overlays `Source: <retailer host>` (from `safeOfferUri.host`) on top of the detail image.
   - Update `PromotionDetailScreen` to replace that image overlay with a clean `Imagine ilustrativă` badge when `safeImageUri.host == 'promomaps.web.app'` (keeping the `"View offer on retailer page"` button directly below), and ship **`v1.0.3+4`** alongside the web + catalog rollout (**Option 1 — Approved**).

## 7. Left to the Builder
- Exact wording of the per-slug `image-generator` studio prompts (must enforce zero text/logos and uniform warm-neutral lighting).
- Exact WebP compression settings (`512×512`, `quality=80-84`) to balance crisp retina clarity and `< 30 KB` per file.
- Exact CSS spacing/aspect ratio for `.deal-img-wrap` on desktop & mobile grids.
