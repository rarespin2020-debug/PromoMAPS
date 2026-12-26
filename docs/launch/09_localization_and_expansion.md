# Deliverable 9 — Localization & Expansion Plan

> **Current Anchor:** **Satu Mare, Romania** (`RO` primary, `HU` strong local minority language in Satu Mare County `~32%` `[VERIFY latest INS census stats]`, `EN` secondary). Expansion roadmap starts within **North-West Romania** (`Baia Mare`, `Oradea`, `Cluj-Napoca`, already partially seeded in `town_promotions.json`) before neighboring **CEE countries** (`Hungary`, `Moldova`, `Poland`).

---

## 1. Languages, Currencies & Number/Date Formats

| Market | Languages (UI Priority) | Currency & Formatting (`ICU`) | Number & Decimal Rules | Date & Promotion Validity Format |
|---|---|---|---|---|
| **Romania (`Satu Mare` Launch + `NW RO`)** | 1. **Romanian (`ro_RO`)** — *priority #1 for public launch*<br>2. **English (`en`)** *(currently built)*<br>3. **Hungarian (`hu`)** *(high local goodwill in Satu Mare / Bihor / Transylvania — add Phase 2)* | **`RON` (`lei`)**<br>Show symbol cleanly as `10,99 lei` or `RON 10.99` (display unit prices `RON/kg`, `RON/L` with tabular numerals). | Romanian locale uses **comma `,`** for decimals and **space/dot** for thousands (`1 234,50 lei` -> localize via `intl` `NumberFormat.currency(locale: 'ro_RO', name: 'RON')`). | Day-first **`dd.MM.yyyy`** (`Expiră Sâm, 22 nov.` / live countdown `< 24h`: `Expiră în 5 ore`). |
| **Hungary (`Debrecen / Nyíregyháza` — Cross-border future)** | **Hungarian (`hu_HU`)** + `EN` | **`HUF` (`Ft`)** (no decimals on shelf prices: `1 490 Ft`) | Comma decimal only on unit prices (`Ft/kg`), space thousands separator (`hu_HU`). | **`yyyy. MM. dd.`** |
| **Republic of Moldova (`Chișinău`)** | **Romanian (`ro_MD`)** + `RU` | **`MDL` (`lei`)** | `ro_MD` comma decimal | `dd.MM.yyyy` |
| **Rest of Eurozone (`e.g. Slovakia / Baltics`)** | Local official + `EN` | **`EUR` (`€`)** | Locale-specific via `intl` | `dd.MM.yyyy` |

### Localization Implementation Checklist (App Code Gaps Remaining)
- Externalize UI strings into `flutter_localizations` + `.arb` files (`app_ro.arb`, `app_en.arb`, optional `app_hu.arb` later) and wire the **`Language` selector** in `mobile/lib/features/settings/settings_screen.dart` (currently hardcoded text `"English — More languages will be available in a later version"`!).
- Keep promotion database content localized cleanly (`title`, `description` preserved in retailer's local language, while app chrome, category names, `"Ends in X h"`, `"Verified <7d"`, and units adapt to selected locale).

---

## 2. Criteria for Opening a Second City (`Baia Mare` -> `Oradea` -> `Cluj-Napoca`)

**Rule:** Never open City #2 until City #1 (**Satu Mare**) passes all **4 Quantitative Gates for 2 Consecutive Weeks**:

| Criterion | Required Threshold Before Opening City #2 (`Baia Mare`, `51 km` away) | Why / What Breaks If Ignored |
|---|---|---|
| **1. Data Coverage in Target City** | **`>= 85%` of major supermarkets** in target city bounding box mapped via OSM (`>= 10` stores) with **at least 100 audited offers at `>= 95%` accuracy** and zero unpermitted `robots.txt` blocks. | Launching an empty or inaccurate map destroys word-of-mouth on Day 1. *(Note: Baia Mare already has `8` real OSM stores / `16` deals in catalog as seed base; needs full active chain breadth before promo push.)* |
| **2. Organic Pull / Demand Signal** | **Existing `demand_areas` cluster** OR **`>= 150` local waitlist sign-ups** in City #2 (triggered automatically when visitors tap `"Notify me"` / share outside Satu Mare). | Confirms real pull instead of guessing where to spend marketing & QA hours. |
| **3. Unit Cost & Burn Headroom** | Current infrastructure + AI ingestion burn stays **`< 70%` of monthly budget** (`< 600 RON/mo` op burn), with incremental city cost **`< 150 RON/mo` `[ESTIMATE]`** (most chain JSON-LD feeds in Romania share national `.ro` URLs!). | Adding a second Romanian city reuses the same national chain parsers (`Kaufland, Lidl, Carrefour, Penny, Auchan`), keeping marginal ingestion cost near zero except regional/store-specific pricing! |
| **4. Operations Review Workload** | Current weekly ops & review queue stays **`<= 6 hours/week`** with queue SLA **`< 24 hours`** and wrong-price report rate **`< 5 / 1,000 views`**. | Prevents solo-founder burnout (`Risk #6`) while doubling store count. |

> **Recommended Expansion Order:**  
> 1. **Satu Mare (`W1–W12 Launch`)** -> 2. **Baia Mare** (`51 km` east, natural regional commuter link, zero national parser rework) -> 3. **Oradea** (`130 km` south-west, strong cross-border retail density) -> 4. **Cluj-Napoca** (`high competition, requires rock-solid automated quality first`).

---

## 3 Decisions You Must Make Before Week 8 (Localization & Expansion)
1. **Will v1.0 launch bilingual (`Romanian default + English toggle`) in `App Store / Play` for Satu Mare, pushing Hungarian (`HU`) to Phase 2?**  
   *Blocks:* Creating `app_ro.arb` / `app_en.arb` and wiring the `Language` dropdown in `settings_screen.dart` prior to Beta Week 8.
2. **Confirm keeping City #2 (`Baia Mare`) locked behind the `2 consecutive green weeks` gate rather than promoting both cities on Day 1?**  
   *Blocks:* Marketing copy, press pitch scope, and store count focus in Weeks 6–12.
3. **Standardize all unit price displays to Romanian `RON/kg` & `RON/L` (`comma or dot separator` cleanly localized)?**  
   *Blocks:* Smart Basket & Deal Card formatter polish in Beta Week 8.
