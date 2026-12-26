# PromoRO — Legal & Compliance Checklist (Romania & EU)

> **Important:** Software hardening reduces technical and regulatory risk substantially, but **no codebase can guarantee immunity from lawsuits**. Before monetizing PromoRO (ads, affiliate links, paid subscriptions, or merchant billing), have a licensed Romanian lawyer (*avocat*) review your legal entity setup and retailer agreements.

---

## 1. Hardened in Code Today (Verified)

### GDPR (Reg. UE 2016/679), Law 190/2018 & ePrivacy (Law 506/2004)
- **Accurate Processor Disclosure (`privacy.html` & `LegalScreen`):** Lists the real infrastructure actually in use (**Google Firebase Auth & Hosting**, **OpenStreetMap / OpenFreeMap / Esri**, **Google Drive**, retailer CDNs). Removed stale Supabase references.
- **Zero Tracking / Advertising Cookies:** No ad SDKs, no marketing pixels, no cross-site cookies — only strictly necessary local storage for auth sessions and text-size accessibility.
- **On-Device Location Privacy:** GPS coordinates are snapped to a ~500 m privacy grid on-device; exact GPS history is never stored on servers.
- **16+ Minimum Age Gate (Art. 8 GDPR / Law 190/2018):** Both web signup (`cont.html`) and mobile signup (`account_screen.dart`) explicitly require 16+ confirmation.
- **Self-Service Data Portability & Deletion (Art. 15–20):** Instant JSON export and immediate irreversible account deletion in-app (`Settings -> Account`), online (`/cont.html`), and documented at `/delete-data.html` (Google Play & Apple App Store compliant).
- **ANSPDCP Right to Complain:** Linked and cited (`https://www.dataprotection.ro/`) on both website and mobile app.

### Consumer Protection (ANPC / SAL / EU Omnibus Directive 2019/2161)
- **Mandatory Romanian Consumer Links:** Clickable links to **ANPC** (`https://anpc.ro/`), **SAL** (`https://anpc.ro/ce-este-sal/`), and the updated **EU Consumer Redress Portal** (`https://consumer-redress.ec.europa.eu/`, replacing the retired ODR platform).
- **Informational-Only & Not-a-Seller Disclaimers:** Every deal detail screen (`promotion_detail_screen.dart`), website Terms, and deal terms explicitly state that PromoRO does not sell products and that shelf prices, store stock, and loyalty-card conditions (e.g., Kaufland Card, Lidl Plus) prevail.
- **Conservative Dynamic-Price Windows:** Retailers without explicit end dates (Auchan VTEX) use a conservative 2-day window with explicit dynamic-price wording.
- **Zero Expired Deals:** Automated daily pipeline enforces `valid_from <= today <= valid_to` and revokes expired IDs.

### Intellectual Property, Trademarks & Scraping Compliance
- **Explicit Non-Affiliation & Trademark Ownership Notices:** Prominently displayed in `terms.html`, `attribution.html`, website footer, mobile `LegalScreen`, and every mobile promotion detail screen.
- **Direct Traffic Attribution:** Every promotion includes a direct link back to the retailer's official public offer page.
- **Live `robots.txt` Enforcement:** `scripts/auto_catalog/fetch_live_sales.py` and `fetch_lidl_campaigns.py` check `robots.txt` (`urllib.robotparser`) before every request and automatically skip any disallowed path.
- **Working `< 24h` Remote Kill Switch (`disabled_chain_ids`):** Adding a retailer's chain ID or name to `web/site/catalog/config.json` immediately hides all of that chain's deals across:
  1. Mobile app (`PromotionRepository` wired to `remoteLaunchConfigProvider`)
  2. Website (`web/site/site.js` landing grid & `/p/<id>` pages)
  3. Daily auto-updater (`build_and_verify_catalog.py` skips disabled chains & revokes old IDs)
- **EU Digital Services Act (DSA — Reg. UE 2022/2065):** Single point of contact (`support@promomap.ro`, RO/EN) and Notice-and-Action procedure published in `terms.html` and `LegalScreen`.
- **Map & Open-Source Attribution:** `© OpenStreetMap contributors` (ODbL 1.0), OpenFreeMap / MapLibre GL (BSD-3-Clause), Esri satellite attribution, and Flutter OSS license viewer (`showLicensePage`).

---

## 2. Mandatory Non-Code Legal Steps Before Commercial Launch / Monetization

Before earning revenue (ads, PromoRO+ subscriptions, affiliate links, or B2B merchant fees), complete these 5 real-world legal actions:

1. **Register a Legal Entity (PFA or SRL in Romania):**
   - Replace the non-commercial operator notice in `web/site/terms.html`, `privacy.html`, and `mobile/lib/features/settings/legal_screen.dart` with your registered **Company Name, CUI, Trade Register No. (Jxx/...), and Registered Address** (required by Romanian Law 365/2002 Art. 5 and ANPC Order 449/2022).
2. **Monitor `support@promomap.ro` (Real Working Inbox!):**
   - Ensure `support@promomap.ro` (or replace it with an active inbox you actually check daily!) receives emails reliably so any retailer takedown or GDPR deletion request is handled within `< 24h`.
3. **Retailer Product Images & Affiliate Agreements (Highest IP Risk When Monetizing):**
   - Hotlinking copyrighted retailer product photos for a *commercial* app carries copyright risk under Romanian Law 8/1996 unless authorized. Before monetizing:
     - Join official Romanian affiliate networks (e.g., **2Performant**, **Profitshare**) or request written feed/image permission from each chain; **OR**
     - Use official partner product feeds / licensed generic category icons for any chain without written image permission.
4. **App Store & Google Play Declarations:**
   - Complete Google Play **Data Safety** and Apple **App Privacy** forms matching `privacy.html` (Email for optional account, approximate location on-device only, no ad tracking).
   - Provide `/delete-data.html` as the mandatory Google Play Account Deletion URL.
5. **Final Counsel Review & Tax Compliance:**
   - Have a Romanian attorney review your commercial Terms, Privacy Policy, and **PromoRO+** subscription auto-renewal/withdrawal terms (OUG 34/2014 14-day digital withdrawal waiver) before charging users.
