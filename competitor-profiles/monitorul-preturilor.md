# Monitorul Prețurilor (Romania Competition Council) & First-Party Chain Apps — Benchmark Profile

**URL**: https://www.monitorulpreturilor.info/ (plus `Lidl Plus`, `Kaufland`, `MyCLUB Auchan`)
**Generated**: 2026-12-17
**Depth**: Benchmark profile

---

## At a Glance

| Platform | Operator | Scope | Consumer Cost | Primary Weakness Reported |
|---|---|---|---|---|
| **Monitorul Prețurilor** | Consiliul Concurenței (Romanian Government) | Standard food basket + Carburanți (fuel stations) | Free (public utility) | Outdated/clunky mobile UX, price mismatch vs shelf, limited SKU scope |
| **Lidl Plus / Kaufland XTRA / MyCLUB Auchan** | Official retailers | Single chain loyalty cards, digital coupons, weekly catalog | Free (requires account + loyalty card scan) | Must juggle 3–6 apps; frequent forced logouts at checkout; older-phone OS cutoffs; bloat/slow load |

---

## Detailed User Complaints & Flaws (Observed across Reddit `r/Romania`, Google Play, Avocatnet)

### A. Monitorul Prețurilor
1. **Stale prices vs. flash store changes:** Retailers update feeds every 1–3 days; rapid flash promos or price changes don't match checkout prices.
2. **Rigid search & product naming mismatch:** Each chain names items differently, making cross-store search frustrating and inaccurate.
3. **Outdated mobile app maintenance:** Repeated OS compatibility bugs, crashes/freezes on newer Android/iOS versions, and sluggish UI caused users on `r/Romania` to abandon it despite liking the fuel tracker.
4. **Closed/rebranded store listings:** Stale store directory entries still appearing after stores close or rebrand.

### B. Official Chain Apps (`Lidl Plus`, `Kaufland`) — *Why users want a unified aggregator like PromoRO*
1. **Forced logouts right at the cash register (`Lidl Plus`):** Users rage-review getting logged out or blocked by mandatory Terms-acceptance loops while standing in line at checkout.
2. **Locked-out older devices:** Strict minimum Android/iOS OS requirements lock budget shoppers out of digital discounts entirely.
3. **Private DNS / Ad-blocker breakage (`Lidl Plus`):** Fails to connect on phones with Private DNS or ad/tracker blocking enabled (similar complaint to `Flipp`).
4. **Heavy bloated UI (`Kaufland`):** Excessive banners, mini-games, and coupon clutter make the app slow on low-end Android phones.
5. **App fatigue:** Shoppers hate installing and maintaining 4–6 heavy retail apps just to compare prices across Lidl, Kaufland, and Auchan.

---

## Competitive Implications for PromoRO

- **PromoRO's Structural Opportunity:**
  - Shoppers want a **lightweight, fast, zero-login catalog/map browser** that works cleanly even on older/mid-range Android devices (`APK direct`) and doesn't break when a user runs a DNS ad-blocker (zero ad SDKs!).
  - Explicitly remind users that **chain loyalty card prices (e.g. Lidl Plus / Kaufland Card) and shelf tags prevail** so PromoRO earns trust through honesty rather than false promises.

---

## Raw Data Sources

- `competitor-profiles/raw/monitorul-preturilor/2026-12-17/scrapes/homepage.md` (`HTTP 200`, `2026-12-17`)
- Search & Google Play / `r/Romania` review synthesis (`2026-12-17`)
