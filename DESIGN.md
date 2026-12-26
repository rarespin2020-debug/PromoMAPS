# PromoMap Design System & Interface Guide (`DESIGN.md`)

## 1. Brand & Product Promise
- **Brand Name**: **PromoMap**
- **One-Line Product Promise**: *"See what is on sale near you, right now."*
- **Three-Second Clarity Goal**: Within 3 seconds of opening the app, a shopper immediately sees:
  1. **Where the deals are** (category-colored store pins with active deal counts on the map),
  2. **How good each deal is** (warm coral `-31%` discount badge, bold tabular promo price, struck-through regular price, and normalized `RON/kg` or `RON/L` shrinkflation unit price),
  3. **How long it lasts** (`Ends in 5 h` live countdown for < 24h offers or `Ends Sat`, plus `Last verified 2 h ago · Flyer`).

---

## 2. Design Tokens ([design_tokens.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/core/design_tokens.dart))

All colors, typography styles, spacing, corner radii, elevation shadows, and motion durations live in `DesignTokens` and are wired into light and dark `ThemeData` in [app_theme.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/core/app_theme.dart).

### 2.1 Color Palette & WCAG AA Contrast Matrix
- **Neutral 10-Step Slate Scale**:
  - `neutral50` (`#F9FCFF`) · `neutral100` (`#F3F9FD`) · `neutral200` (`#EAF6FE`) · `neutral300` (`#D8EAF5`) · `neutral400` (`#B7D9EC`) · `neutral500` (`#5B7487`) · `neutral600` (`#425B6D`) · `neutral700` (`#304856`) · `neutral800` (`#203441`) · `neutral900` (`#111E27`) · `neutral950` (`#0C1820`)
- **Primary Accent Scale (Confident Ocean Blue)**:
  - Light primary: `accent600` (`#0E71AD`, **5.25:1** contrast on `neutral50`)
  - Dark primary: `accent300` (`#8BD1F5`, **10.6:1** contrast on `neutral900`)
- **Warm Deal Highlight Scale (Used ONLY for discounts & "Ending soon")**:
  - Light deal text/badge: `deal600` (`#B8390E`) on `deal50` (`#FFF1EC`) — **5.6:1** WCAG AA contrast
  - Dark deal text/badge: `deal300` (`#FF9E7D`) on `deal900` (`#3A1305`) — **8.4:1** WCAG AA contrast
- **Semantic Status Colors**:
  - `successLight` (`#146C43`) / `successDark` (`#75E0A7`) — used for `Open now` and `Verified <7d` badges
  - `warningLight` (`#8A4B08`) / `warningDark` (`#FEC84B`)
  - `errorLight` (`#B42318`) / `errorDark` (`#FDA29B`)

### 2.2 Typography Scale (8 Styles + Tabular Figures)
- Font family: `Plus Jakarta Sans` with system fallbacks (`Inter`, `.SF UI Text`, `Roboto`).
- **8 Styles**:
  1. `displayStyle` (28 sp, w800)
  2. `titleStyle` (20 sp, w700)
  3. `sectionStyle` (16 sp, w700)
  4. `bodyStyle` (15 sp, w400)
  5. `bodySmallStyle` (13 sp, w500)
  6. `labelStyle` (13 sp, w700)
  7. `priceStyle` (16–24 sp, w800, `FontFeature.tabularFigures()`)
  8. `captionStyle` (12 sp, w500, `FontFeature.tabularFigures()`)
- Supports system text scaling up to **200%** (`TextScaler.linear(2.0)`) using `Wrap` and flexible rows so prices and badges reflow instead of clipping.

### 2.3 Spacing, Radius, Elevation & Motion
- **Spacing (8 dp grid + 4 dp detail)**: `4, 8, 12, 16, 20, 24, 32, 40, 48 dp`. Minimum touch target: **48 × 48 dp** (`DesignTokens.minTapTarget`).
- **Corner Radius Scale**: `8, 12, 20, 28 dp`.
- **Elevation**: 3 subtle shadow levels (`elevation1`, `elevation2`, `elevation3`) paired with 1 dp `outlineVariant` borders.
- **Motion**: `150 ms` (fast), `200 ms` (normal), `250 ms` (slow) with `Curves.easeOutCubic`. Automatically collapses to `Duration.zero` when `MediaQuery.maybeDisableAnimationsOf(context)` is enabled.

---

## 3. Component Library ([design_components.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/core/design_components.dart)) & Catalog Screen ([widget_catalog_screen.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/features/design_system/widget_catalog_screen.dart))

To open the interactive component catalog in the app:
- Navigate to **Settings → Design system catalog** (route `/catalog`), where you can toggle **Light / Dark theme** and **100% / 150% / 200% text scaling** live.

| Component | Purpose & States |
| --- | --- |
| `PromoBrandWordmark` | Original flat pin + warm deal tag icon + wordmark, legible at 29 px. |
| `PromoPriceBlock` | Bold tabular promo price, struck-through regular price, `RON/kg` unit price, and `PromoDiscountBadge`. |
| `PromoDiscountBadge` | Warm coral badge (`-31%`) reserved strictly for discounts. |
| `PromoCountdownBadge` | Warm coral `Ends in 5 h` when <= 24h left; neutral `Ends Sat` + `Last verified 2 h ago · Flyer`. |
| `PromoStorePinWidget` | Category-colored store pin with icon, 2–3 char chain code, active count badge, warm ring (<24h), selected & dimmed states, and full screen-reader label (`"Lidl Satu Mare, 16 deals, 350 meters away"`). |
| `PromoClusterPinWidget` | Circular cluster badge (`>= 48 dp`) scaling logarithmically with deal count. |
| `PromoStoreCompactCard` | Selected-store preview card in the sheet (chain avatar, `Open now` badge, distance, top 3 deals, and full-store button). |
| `PromoCategoryChip` | 48 dp height filter pill (`default`, `selected`, `deal highlight`, `disabled`). |
| `AutoActualisationBadge` | Live trust badge (`Verified <7d · 68 active · 0 expired`) with tap-to-refresh. |

---

## 4. Map, Sheet & Anti-Fake Auto-Actualisation Rules

### 4.1 Map & 3-Snap Bottom Sheet
- The bottom sheet on `MapScreen` provides three snap points:
  - **Peek (`16%`)**: summary header (`Worth a look`, radius summary, deal count pill, `AutoActualisationBadge`).
  - **Half (`48%`)**: scrollable deal cards while keeping the map and selected store pins visible above.
  - **Full (`88%`)**: full-screen scrollable list (complete screen-reader alternative to the map).
- Map attribution (`© OpenStreetMap contributors`) and floating `My area` control remain padded clear of the sheet.

### 4.2 Auto-Actualisation System (< 7 Days Old, Zero Fake or Expired Sales)
Enforced across all three layers ([auto_actualise.py](file:///Users/dumitrut/Documents/test%20claudiu/scripts/promo_ingest/auto_actualise.py), [202611140002_promo_near_functions.sql](file:///Users/dumitrut/Documents/test%20claudiu/supabase/migrations/202611140002_promo_near_functions.sql), and [town_promotions_catalog.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/data/town_promotions_catalog.dart)):
1. **No Expired Sales**: Any promotion with `valid_to < today` is immediately purged/expired.
2. **Not Older Than a Week (`max_age_days = 7`)**: Any promotion whose `valid_from` or `last_verified_at` is older than 7 days is automatically expired and removed.
3. **No Fake Discounts**: Every deal must have `promo_price > 0`, a verified `regular_price > promo_price`, honest discount math within 5 percentage points of `(regular - promo) / regular * 100`, a realistic discount ceiling (`<= 85%`), valid store coordinates, and an attributed `https://` source URL.

---

## 5. Five Key Design Decisions & Three User-Testing Scenarios

### 5 Design Decisions & Why
1. **Strict Warm-Coral Budget (`deal600` / `deal300`)**: Warm coral is used *only* for discount badges (`-31%`) and `< 24h` countdowns (`Ends in 5 h`). Everything else uses calm slate and ocean blue so real urgency and savings pop at a glance without visual spam.
2. **Normalized Unit Price (`RON/kg`, `RON/L`) Next to Pack Price**: Shoppers comparing a `200g` butter pack (`RON 9.99`) against a `250g` butter pack (`RON 10.99`) see `RON 49.95/kg` vs `RON 43.96/kg` immediately on the card and in the Smart Basket.
3. **Visible Auto-Actualisation Trust Pill (`Verified <7d · 0 expired`)**: Instead of hiding data freshness, the sheet header surfaces how many offers were verified within the last 7 days and lets the user tap to re-verify on demand.
4. **Three-Snap Bottom Sheet + Floating One-Hand Controls**: Keeping the sheet at `16% / 48% / 88%` and the `My area` button on the lower-right lets a shopper pan the map, tap a pin, and start navigation with one thumb in under 20 seconds.
5. **Wrap-Based Price & Metadata Layouts for 200% Text Scaling**: Using `Wrap` instead of rigid `Row`s inside `PromotionCard`, `PromoPriceBlock`, and `PromoCountdownBadge` prevents text truncation or overflow at 200% accessibility font sizes.

### 3 Scenarios to User-Test
1. **20-Second First-Run Deal-to-Navigation Task**: Hand the phone to a first-time shopper in Satu Mare and time how quickly they find the cheapest butter per kg, open the deal, and tap **Navigate** (target: `< 20 seconds`).
2. **1-Stop vs 2-Store Basket Trade-Off**: Ask shoppers with a 5-item list to choose between **Best 1-Stop Store (Lidl)** and **Best 2-Store Combo (Kaufland + Lidl)** and observe what minimum extra `RON` savings justifies a second stop.
3. **Shrinkflation Unit-Price Comprehension**: Show shoppers two competing butter or milk offers with different pack sizes (`200g` vs `250g`, `1L` vs `1.5L`) and verify they pick the lower `RON/kg` or `RON/L` offer within 3 seconds.
