# LaRaft (`laraft.ro`) & RadarPreturi (`radarpreturi.ro`) — Competitor Profiles

**URLs**: https://laraft.ro/ · https://radarpreturi.ro/
**Generated**: 2026-12-17
**Depth**: Deep profile (grouped indie Romanian `r/roFrugal` comparators)

---

## At a Glance

| Metric | LaRaft (`laraft.ro`) | RadarPreturi (`radarpreturi.ro`) |
|---|---|---|
| **Tagline (Observed)** | *Compari rapid prețurile și cumperi mai ieftin* | *Compară prețuri: magazine, benzină, farmacii* |
| **Coverage (Observed)** | `88k+` products across `8` supermarkets (`Kaufland`, `Lidl`, `Penny`, `Carrefour`, `Auchan`, `Mega Image`, `Profi`, `Metro`), `68%` with images | Supermarkets (`10+` chains), DIY (`Dedeman`, `Leroy Merlin`, etc.), Fuel stations (`Petrom`, `OMV`, `Rompetrol`, `MOL`), Pharmacies (`Catena`, `Dr. Max`, etc.) |
| **Timestamp transparency (Observed)** | Live footer stamp (`Ultima actualizare: 17 decembrie la 10:41`) | SPA (`5` static chunks; details via search sources) |
| **Pricing (Observed)** | **Freemium:** Free (daily search caps) + Monthly **Premium** via Polar.sh / Google Play Billing | **Free** (voluntary community/user backing; no mandatory paywall observed) |
| **SEO Metrics** | Unavailable (SEO MCP not connected) | Unavailable (SEO MCP not connected) |

*(Note: Another Reddit-famous project checked live on `2026-12-17`, **BonMic (`bonmic.ro`)**, currently redirects primarily to online promo/voucher codes — `Cupoane și coduri de reducere online` — rather than an active supermarket circular catalog.)*

---

## Positioning & Features

- **LaRaft (`laraft.ro`):** Privacy-first (`"fără reclame"`, markets zero GA tracking bloat), smart basket calculator comparing 1-store total, `60+` day price history, dedicated *"Creșteri"* (price-hike tracker) tab to catch shrinkflation/fake discounts, and shareable shopping lists — usable *"Fără cont"* initially before hitting free search caps.
- **RadarPreturi (`radarpreturi.ro`):** Broad daily-life savings utility spanning food, fuel per liter/station, hardware, and pharmacies, with paste-a-list smart basket optimization, custom price alerts, weekly catalogs, and loyalty card wallet.

---

## Flaws & User Complaints (Observed on `r/roFrugal` & Developer Threads)

1. **Product-matching distortions across chains (`Critical complaint`):** Different naming and pack weights cause false comparisons (e.g., matching a `400g` pack at Retailer A against a `500g` pack at Retailer B, or generic `"lapte"` mixing baby formula with `1L` UHT milk).
2. **Missing local stock & regional assortment gaps:** Retailers lack public store-level inventory APIs; a low price listed online often isn't in stock at the user's physical neighborhood store.
3. **Fragile scraping & missing images (`68%` with images on LaRaft):** Even LaRaft openly shows on its homepage that `32%` of its `88k+` items lack product images (`Cu imagini: 68%`), and indie scrapers suffer periodic breakage when supermarket sites change markup or block bots.
4. **Paywall friction for power users (`LaRaft`):** Limiting daily searches for free accounts frustrates heavy weekly planners unless they upgrade to Premium.

---

## Competitive Implications for PromoRO

- **What LaRaft gets RIGHT (worth adopting selectively):**
  - Timestamp transparency (`Actualizat azi la HH:MM`) builds immediate trust that deals aren't stale.
  - Zero-account instant trial (`"Fără cont"`) + clean privacy stance.
- **Mistakes to avoid:**
  1. Never match products blindly across stores without normalizing pack weight (`per kg / per L`) or verifying exact SKU parity.
  2. Never gate basic search/browsing behind tight daily query limits.
  3. Maintain high image quality + graceful fallbacks (PromoRO already hides broken images cleanly).

---

## Raw Data Sources

- `competitor-profiles/raw/laraft-ro/2026-12-17/scrapes/homepage.md` (`HTTP 200`, `2026-12-17`)
- `competitor-profiles/raw/radarpreturi-ro/2026-12-17/scrapes/homepage.md` (`HTTP 200`, `2026-12-17`)
- `competitor-profiles/raw/bonmic-ro/2026-12-17/scrapes/homepage.md` (`HTTP 200`, `2026-12-17`)
- Reddit (`r/roFrugal`) & search synthesis (`2026-12-17`)
