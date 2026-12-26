# Deliverable 2 — Business & Legal Pack (`Romania`)

> **Disclaimer:** Not legal or tax advice. Every Romanian corporate, tax (`Codul Fiscal`), consumer protection (`ANPC / OG 99/2000`), GDPR (`Autoritatea Națională de Supraveghere` / `ANSPDCP`), and database-rights point below specifies **who must verify it** (`Romanian Contabil` or `Romanian Avocat`).

---

## 1. Company Setup Options in Romania (`PFA` vs `SRL`)

| Option | Pros (General Features — **verify exact 2026 thresholds with Contabil**) | Cons / Risks | Best When |
|---|---|---|---|
| **PFA** (*Persoană Fizică Autorizată*) | Faster & cheaper setup at ONRC; simpler single-entry accounting; direct access to net funds after tax declarations (`Declarația Unică`); easy pause/closure. | **Unlimited personal liability** if a retailer/user files a legal claim; less trusted by enterprise supermarket chains when signing B2B feed/ad contracts; CAEN code limits (`verify eligible IT/publishing CAEN codes under Rev.2 / Rev.3`). | Only during early zero-revenue validation/testing *before* signing commercial retailer contracts or paid promotion placements `[RECOMMEND: switch to SRL before commercial revenue]`. |
| **SRL Micro-enterprise / Profit** (*Societate cu Răspundere Limitată*) | **Limited liability** shields personal assets (vital for price aggregation & takedown claims); preferred legal counterparty for Carrefour/Kaufland/Lidl/agency B2B invoices; supports co-founders & equity later. | Monthly mandatory accountant (`contabil autorizat`), dividend payout rules (`verify 2026 dividend & micro-enterprise tax rates`), higher ONRC registration & closure cost. | Prior to public App Store / Google Play commercial launch (Apple/Google corporate account + merchant billing + liability shield). |

### Exact Questions to Ask a Romanian Accountant (*Contabil*) Before Registering
1. *"Under current **2026 Romanian Fiscal Code** rules (`Legea 227/2015` as amended), what are the exact income thresholds, employee requirements (`1+ salaried employee` vs none), and `1% / 3%` turnover vs `16%` profit tax rates for a software/publishing **SRL** vs a **PFA**?"* **— Verify with `Romanian Contabil`**
2. *"Which exact **CAEN Rev.3** codes (`6201` custom software, `6312` web portals, `7311` advertising) allow micro-enterprise status vs mandatory `16%` profit tax in 2026?"* **— Verify with `Romanian Contabil`**
3. *"What is your monthly bookkeeping fee while PromoMap has 0–10 invoices/month (`fără TVA` initially vs `TVA intracomunitar` for Google Ads / Apple App Store Connect / Supabase USD invoices)?"* **— Verify with `Romanian Contabil` (crucial: EU/US B2B reverse-charge VAT `cod special TVA intracomunitar`)**
4. *"Do I trigger personal **CAS/CASS** contributions if I take zero salary as sole administrator (`contract de mandat` vs 1 part-time/full-time employee) or wait until annual dividend distribution?"* **— Verify with `Romanian Contabil`**
5. *"Can an initial **SRL** social capital + 250 EUR cloud/developer expenses be booked as founder loan (`creditare firmă`) and repaid tax-free when revenue arrives?"* **— Verify with `Romanian Contabil`**

---

## 2. Name, Domain & Trademark Check Procedure + 5 Name Ideas

### 5-Step Availability Procedure (Must Run Before Registering Company or Submitting Stores)
1. **ONRC Name Reservation:** Check **ONRC** (`portal.onrc.ro`) for company name uniqueness (`3 variants`). Avoid identical prefixes with existing local retail entities.
2. **Romanian & EU Trademarks:** Search **OSIM** (`osim.ro` — Romania Classes **9** software/apps, **35** retail price comparison/advertising, **42** SaaS) AND **EUIPO eSearch Plus** (`euipo.europa.eu`) + **WIPO Madrid Monitor**.
3. **Domain Check (`.ro` & `.com`):** Check **ROTLD** (`rotld.ro`) for `.ro` exact match + hyphen/no-hyphen defense. Verify `DNS` & `WHOIS`.
4. **App Store & Google Play Handle Check:** Search both Romanian storefronts (`GL=RO`) for conflicting bundle IDs and exact app titles.
5. **Social Handle & Retailer Confusion Check:** Confirm Instagram/TikTok/Facebook handles are free AND ensure the name never implies affiliation with Lidl, Kaufland, Carrefour, etc.

### 5 Shortlist Name Ideas (Availability `[UNVERIFIED — run 5-step check]`)
1. **`PromoMap` / `PromoMap România`** *(Working brand)* — Clear descriptive promise; **risk:** generic words `"Promo"` + `"Map"` exist widely in EU/US Class 9/35; **must check OSIM/EUIPO conflicts carefully**.
2. **`HartaOferte`** (`hartaoferte.ro`) — 100% Romanian descriptive clarity (`"Map of Deals"`); easy word-of-mouth in Satu Mare; check ROTLD & OSIM Class 35/9.
3. **`CoșLaPreț`** (`coslapret.ro`) — Ties directly to Smart Basket + price savings in RON; distinctive phrasing; check diacriticless `coslapret.ro`.
4. **`RaftMap`** (`raftmap.ro`) — Short 7 letters (`"Shelf Map"`), memorable icon potential (shelf tag + pin); low risk of colliding with UK/US `"Promo..."` apps.
5. **`ReduceriLângăTine`** *(Waitlist tagline rather than app name)* or **`PretLoca`** (`pretloca.ro`) — Short 8-letter coined brand combining *Preț* + *Local*; strongest trademarkability `[VERIFY OSIM/EUIPO]`.

---

## 3. First 12 Months Budget (`RON` + `EUR`, All Cost Lines `[ESTIMATE]`)

Assumptions: `1 EUR ≈ 5.0 RON` `[ESTIMATE]`; Months 1–3 build/pilot in Satu Mare (`< 2,000 MAU`), Months 4–9 Satu Mare + Baia Mare (`2,000–10,000 MAU`), Months 10–12 regional expansion (`10,000–25,000 MAU`).

| Budget Line | Low Case (12 mo) | Expected Case (12 mo) | High Case (12 mo) | Notes / Cost Basis |
|---|---|---|---|---|
| **Map tiles (`OpenFreeMap` / `MapTiler` / `Protomaps`)** | 0 RON (`0 €`) | 600 RON (`120 €`) | 3,000 RON (`600 €`) | Free tier / self-hosted PMTiles on R2 (`High`: MapTiler Flex/Pro `[ESTIMATE]`). |
| **Database & Auth (`Supabase`)** | 0 RON (`0 €`) | 1,125 RON (`225 €`) | 2,500 RON (`500 €`) | Free tier Months 1–3; Supabase Pro ~$25/mo × 9 mo (`High`: compute add-on `[ESTIMATE]`). |
| **Hosting & Waitlist (`Cloudflare Pages / Workers`)** | 0 RON (`0 €`) | 150 RON (`30 €`) | 400 RON (`80 €`) | Static waitlist + legal site free tier; `.ro` domain ~60–100 RON/yr `[ESTIMATE]`. |
| **AI Model Calls (Flyer extraction backup)** | 100 RON (`20 €`) | 500 RON (`100 €`) | 1,500 RON (`300 €`) | Capped by `max_eur_per_run: 2.0` (`~10 RON/run`); structured JSON-LD avoids LLM cost. |
| **App Store & Play Console Fees** | 625 RON (`125 €`) | 625 RON (`125 €`) | 625 RON (`125 €`) | Google Play `$25` (~125 RON) one-time + Apple Developer `$99/yr` (~500 RON) `[VERIFY current USD/EUR fees]`. |
| **Legal Review (Privacy, Terms, DB rights)** | 1,500 RON (`300 €`) | 3,500 RON (`700 €`) | 7,500 RON (`1,500 €`) | Template review vs bespoke Romanian counsel + OSIM filing `[VERIFY quote with Avocat]`. |
| **Accounting + Company Setup (`ONRC` + `Contabil`)** | 2,400 RON (`480 €`) | 5,400 RON (`1,080 €`) | 9,000 RON (`1,800 €`) | PFA low case vs SRL setup + ~350–600 RON/mo bookkeeping `[VERIFY with Contabil]`. |
| **Marketing & Growth (QR flyers + local ads)** | 250 RON (`50 €`) | 2,000 RON (`400 €`) | 6,000 RON (`1,200 €`) | Waitlist QR cards + targeted Satu Mare / Baia Mare campaigns `[ESTIMATE]`. |
| **Tools (`Sentry`, `Resend`, Workspace email)** | 0 RON (`0 €`) | 450 RON (`90 €`) | 1,200 RON (`240 €`) | Free tiers for Sentry Developer (`5k errors/mo`), FCM (`0`), Resend (`3k emails/mo`), custom email `[ESTIMATE]`. |
| **TOTAL (12 Months)** | **4,875 RON (`~975 €`)** | **14,350 RON (`~2,870 €`)** | **31,725 RON (`~6,345 €`)** | **Cash burn before any revenue.** |

### Monthly Burn Chart — Expected Case (`14,350 RON` Year 1 `[ESTIMATE]`)
| Month | Key Spend Drivers | Monthly Burn (RON) `[ESTIMATE]` | Cumulative Burn (RON) |
|---|---|---|---|
| **M1** | QR validation cards + Meta waitlist test + `.ro` domain | `350` | `350` |
| **M2** | SRL setup (`~1,200`) + Legal template review (`2,000`) + Google Play (`125`) + Contabil (`350`) | `3,675` | `4,025` |
| **M3** | Apple Developer (`500`) + Contabil (`350`) + remaining Legal review (`1,500`) + Launch flyers (`300`) | `2,650` | `6,675` |
| **M4** | Contabil (`350`) + Supabase Pro (`125`) + AI/Model (`50`) + Ads (`300`) | `825` | `7,500` |
| **M5–M9** | Steady ops (`~850/mo`: Contabil `350`, Supabase `125`, Tiles `75`, Email/Tools `50`, Growth `250`) | `850 / mo` | `11,750` (by M9) |
| **M10–M12** | Second-city expansion ops + Baia Mare/Cluj ads (`~867/mo`) | `867 / mo` | **`14,350`** |

---

## 4. Revenue Plan (3 Options + Break-Even + First Test)

Steady-state Expected Monthly Fixed Burn (Months 4–12 excluding one-offs) is **`~850 RON / month` (`~170 EUR/mo`) `[ESTIMATE]`**; amortized Year 1 average is **`~1,196 RON / month`**.

| Option | Pricing Model `[ESTIMATE]` | Break-Even Volume (for `850 RON/mo` op burn / `1,196 RON/mo` amortized) | Pros & Risks |
|---|---|---|---|
| **Option A — Sponsored / Featured Local Deals** (Clearly labeled `"Promovat"` slot for independent stores or regional chains) | `150 RON / week` or `450 RON / month` per featured store slot (non-intrusive badge, must still pass `<7d` & price rules). | **2–3 paying merchants/month** (`2 × 450 = 900 RON`; **3** covers full amortized Year 1). | **Pro:** Fast to sell once `1,000+ WAU` in Satu Mare exist; local bakeries, butcher shops, pharmacies want foot traffic. **Risk:** Never let paid slots override true unit-price sorting without clear `"Sponsorizat"` disclosure! |
| **Option B — Merchant Analytics & Portal SaaS Subscription** | `99 RON / month` Starter (upload store deals + see view & `Navigate` counts) / `249 RON / month` Pro (multi-branch + watchlist alerts). | **9 Starter or 4 Pro merchants** (`9 × 99 = 891 RON/mo`). | **Pro:** Recurring MRR; builds direct data supply (`Profi` / local grocers!). **Risk:** Requires proven shopper demand (`>= 1,500 WAU`) before store managers pay monthly. |
| **Option C — Affiliate / Cost-Per-Click (`EPC` / Online Grocery & Electronics Lead Fees)** | `0.25 – 0.60 RON / qualified click` or `1–3%` CPA via RO affiliate networks (`2Performant`, `Profitshare` `[UNVERIFIED exact category rates]`). | At `0.35 RON/click`: **`2,430`–`3,420` outbound clicks/month** (requiring `~12,000–20,000` active users since PromoMap focuses on **in-store** groceries!). | **Pro:** Passive once integrated. **Risk:** PromoMap prioritizes **in-store** local groceries where shoppers drive/walk rather than checkout online; low conversion early in one city. |

> **Which Option to Test First (Month 4–5):** **Option A (1-month Featured Local Store Trial at `250 RON` intro price -> `450 RON` standard)** paired with **Option B free onboarding** for independent Satu Mare shops. Reason: you only need **2–3 local merchants** in Satu Mare to cover ongoing cloud + accounting burn, whereas Affiliate requires 10x more traffic.

---

## 5. Document Drafts for Lawyer Review (Ready to Hand to Romanian *Avocat*)

> **Notice:** Marked **DRAFT FOR LEGAL REVIEW — VERIFY WITH ROMANIAN COUNSEL (`Avocat` specializing in GDPR, E-Commerce & Consumer Law)** before publishing.

### 5A. Privacy Policy Draft (Summary Clause Sheet — GDPR EU 2016/679)
- **Controller:** `[COMPANY NAME SRL]`, CUI `[FILL IN]`, Reg. Com. `[FILL IN]`, `[ADDRESS, SATU MARE, ROMANIA]`, DPO/Contact: `[privacy@DOMAIN.ro]`.
- **Data Processed & Lawful Basis:**
  1. **Search Area / Coarse Location (`Art. 6(1)(b)` Performance of service):** Exact GPS stays on the user's device; searches snap to a `~500 m` privacy grid (`snapToPrivacyGrid`) before querying backend endpoints. No historical user location trail is persisted on PromoMap servers.
  2. **Optional Email Account & Saved/Watchlist Items (`Art. 6(1)(b)`):** Stored in Supabase (`EU region preferred — verify eu-central-1 provisioning`) strictly to sync saved promotions and watchlist alerts. User can permanently delete all account data in-app (`Settings -> Account -> Delete account` -> `delete_my_account` RPC).
  3. **Anonymous Telemetry & Crash Diagnostics (`Art. 6(1)(a)` Explicit Opt-In Consent):** Disabled until toggled on; toggling off deletes previously submitted telemetry (`set_telemetry_consent` RPC).
  4. **Waitlist Email (`Art. 6(1)(a)` Explicit Consent):** Stored only to send beta launch invitation; retained max `[6 months]` or until withdrawal.
- **Data Subject Rights:** Access, rectification, erasure, restriction, portability, objection, plus right to complain to **ANSPDCP** (`dataprotection.ro`).

### 5B. Terms of Use Draft (Key Clauses)
1. **Nature of Service:** PromoMap is an independent informational price-and-promotion discovery index aggregating public retailer offers (`last_verified_at <= 7 days`) and direct merchant submissions. PromoMap is **not** the seller and does not process checkout payments.
2. **No Guarantee of Shelf Stock or Price Accuracy:** Prices are reported *"Price as reported by [Store] · verified [Date]"* with direct source links. Shelf price and in-store availability at the cash register always prevail.
3. **Permitted & Prohibited User Conduct:** Personal non-commercial shopping use only; automated scraping, spam reporting, or false merchant submissions are prohibited.
4. **Limitation of Liability (Verify Romanian Civil Code & Law 365/2002 enforceability with Avocat):** PromoMap disclaims liability for sold-out stock, store closure hours, or retailer typos, to the maximum extent permitted by Romanian consumer law.

### 5C. Merchant Terms Draft (Key Clauses)
1. **Eligibility & Authority:** Merchant warrants they represent the listed store (`OSM verified` / `Nominatim coordinates`) and hold authority to publish discounts.
2. **Truthful Discount Pricing (`VERIFY OG 99/2000 & EU Omnibus Directive 2019/2161 transposition in Romania with Avocat`):** Regular reference price (`preț anterior`) must reflect the genuine lowest price applied in the store over the statutory lookback window (typically 30 days under Omnibus transposition — **verify exact wording with Romanian lawyer**). Fake percentage markups are rejected (`PromotionActualiser`).
3. **Moderation & Removal:** All merchant imports enter `review` queue first; 3 independent user inaccuracy reports auto-hide a deal pending manual audit.

### 5D. Takedown & Removal SLA Procedure
1. **Dedicated Intake Channel:** `support@[DOMAIN].ro` & `legal@[DOMAIN].ro` (checked twice daily).
2. **Response & Execution SLA:** Acknowledge within **4 business hours**; execute technical kill switch (`python3 scripts/promo_ingest_cli.py --config sources.romania.json takedown <chain-slug>` -> sets `enabled = false` + `public.takedown_chain()` expiring all rows) within **max 24 hours (target < 15 minutes)**.
3. **Confirmation:** Send UTC timestamped takedown confirmation (`LAUNCH.md` Template) and archive ticket in incident log.

### 5E. Vendor Data Processing Agreement (DPA) Checklist
Before going live in Production (`prod`), execute standard GDPR Art. 28 DPAs + verify **EU-US Data Privacy Framework / SCCs** and server region for:
- [ ] **Supabase** (Database, Auth, Edge Functions — confirm **EU region `eu-central-1` Frankfurt** at project creation, sign DPA in Org Settings)
- [ ] **Google Firebase / FCM** (Push notifications + Crashlytics if enabled — accept Firebase Data Processing and Security Terms)
- [ ] **Sentry** (Error tracking — sign DPA, confirm EU data residency `de.sentry.io`, scrub IP/email PII)
- [ ] **Anthropic** (Only if LLM flyer parsing is used — zero PII sent, only public retailer flyer PDFs; sign DPA / opt out of training)
- [ ] **Map Tile / Hosting Provider (`Cloudflare` / `MapTiler`)** & **Email Provider (`Resend` / `Postmark`)** (sign standard DPAs; minimize IP logging)

### 5F. Legal Notice / Imprint (*Date de identificare conform Legii 365/2002 — Verify exact mandatory fields with Avocat*)
- Entity Name: `[LEGAL ENTITY NAME SRL]`, CUI `[FILL IN]`, Reg. Com. `[J30/XXXX/2026]`
- Registered Address: `[Street, No., Satu Mare, Jud. Satu Mare, Romania]`
- Support & Legal Email: `support@[DOMAIN].ro` · Phone: `[FILL IN]`
- Mandatory Consumer Links in Footer & In-App (`LegalScreen`): **ANPC** (`https://anpc.ro/`), **SAL** (`https://anpc.ro/ce-este-sal/`), **EU ODR/SOL** (`https://ec.europa.eu/consumers/odr`).

---

## 6. Per-Chain Source Review Sheet (`sources.romania.json` — Live Verified `2026-11-19`)

Live `python3 scripts/promo_ingest_cli.py --config sources.romania.json check-robots` run performed on **`2026-11-19`**:

| Chain | Offer / Store URL | `robots.txt` Result (`2026-11-19`) | Terms-of-Use & Legal Notes (`Verify with Avocat before enabling auto-ingest`) | Config Decision | Date & Reviewer |
|---|---|---|---|---|---|
| **Lidl** (`lidl-ro`) | `https://www.lidl.ro/cataloage` | **`allowed`** | `[NEEDS LAWYER REVIEW]` Check Lidl RO Terms regarding automated indexing & EU database rights (`sui generis`). Store pins from OSM (`© OpenStreetMap`). | **Public structured data + attribution (`enabled: true`); ask official feed permission** | `2026-11-19` · Ops/Repo Audit |
| **Kaufland** (`kaufland-ro`) | `https://www.kaufland.ro/oferte.html` | **`allowed`** | `[NEEDS LAWYER REVIEW]` Check Kaufland RO Terms against automated extraction; weekly flyer starts Wednesday. | **Public structured data + attribution (`enabled: true`); ask official feed permission** | `2026-11-19` · Ops/Repo Audit |
| **Carrefour** (`carrefour-ro`) | `https://carrefour.ro/cataloage` | **`allowed`** | `[NEEDS LAWYER REVIEW]` Verify Carrefour RO Terms & catalog linking attribution requirements; affiliate/API options available `[UNVERIFIED]`. | **Public structured data + attribution (`enabled: true`); request official feed** | `2026-11-19` · Ops/Repo Audit |
| **Penny** (`penny-ro`) | `https://www.penny.ro/oferte` | **`allowed`** | `[NEEDS LAWYER REVIEW]` Check PENNY / REWE Romania Terms of Use; weekly flyer starts Wednesday. | **Public structured data + attribution (`enabled: true`); request official feed** | `2026-11-19` · Ops/Repo Audit |
| **Profi** (`profi-ro`) | `https://www.profi.ro/oferte` | **`blocked`** *(Live check `2026-11-19`!)* | **`robots.txt` disallows automated fetch of `/oferte`.** Do **not** scrape `profi.ro/oferte`. Updated `sources.romania.json` to mark `"blocked"` & `"enabled": false` on `profi-ro-offers`. | **`permission-requested` (`profi-ro-offers` disabled); OSM locations + manual/partner feed only** | `2026-11-19` · Live Audit |
| **Auchan** (`auchan-ro`) | `https://www.auchan.ro/cataloage` | **`allowed`** | `[NEEDS LAWYER REVIEW]` Check Auchan Romania / ATAC Hiper Discount Terms & store-specific exclusions. | **Public structured data + attribution (`enabled: true`); request official feed** | `2026-11-19` · Ops/Repo Audit |
| **Mega Image** (`mega-image-ro`) | `https://www.mega-image.ro/promotii` | **`allowed`** | `[NEEDS LAWYER REVIEW]` Check Mega Image (Ahold Delhaize) Terms of Use; Thursday flyer cycle (note: limited Satu Mare presence vs Cluj-Napoca — confirm active local branches). | **Public structured data + attribution (`enabled: true`); request official feed** | `2026-11-19` · Ops/Repo Audit |

*(Note: Live `check-robots` also hit an SSL handshake error from Python LibreSSL to `https://overpass-api.de/api/interpreter` — Overpass OSM store imports run interactively/periodically per OSM Overpass usage policy, never continuously per user.)*

---

## 3 Decisions You Must Make Before Month 2 (Business & Legal Pack)
1. **Legal structure (`PFA` for early cheap experiment vs `SRL` before app store release)?**  
   *Blocks:* Accountant engagement, ONRC filing, D-U-N-S / Apple corporate account, and merchant B2B contracts.
2. **Choose final brand name & `.ro` domain after running OSIM + EUIPO + ROTLD search?**  
   *Blocks:* Bundle ID lock (`com.example.localpromotions` -> production ID), app store titles, legal notices, and social handles.
3. **Approve legal review budget (`1,500–3,500 RON`) to verify Romanian `Terms + GDPR + sui generis database right / ToS compliance` on the 6 `allowed` chains (and pursue written permission from Profi)?**  
   *Blocks:* Enabling automated production ingestion beyond curated manual/partner feeds.
