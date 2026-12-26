# Third-Party Data, Maps, Fonts, and Software Licences (`LICENSES.md`)

> **Disclaimer:** This document inventories external data sources, map services, fonts, and software dependencies used by PromoMap so you can review them with qualified IP / Open-Source legal counsel. It is **not legal advice**.

---

## 1. OpenStreetMap Data Used & Stored

| Aspect | What PromoMap Uses | Licence | Stored vs Transient |
|---|---|---|---|
| **Store POIs & Metadata** | `osm_type`, `osm_id`, store `name`, `address`, `latitude` / `longitude`, and `opening_hours` queried via Overpass API ([osm.py](file:///Users/dumitrut/Documents/test%20claudiu/scripts/promo_ingest/osm.py)) | **Open Database License (ODbL 1.0)** · © OpenStreetMap contributors | **Stored** in Postgres `public.stores` with `location_source = 'OpenStreetMap'` and `source_attribution = '© OpenStreetMap contributors · ODbL'`, and bundled as verified store coordinates in `mobile/assets/town_promotions.json`. |
| **Promotions / Flyer Prices** | Retailer product names, prices, discounts, validity windows, official product images, and offer source URLs ([tv_ads.py](file:///Users/dumitrut/Documents/test%20claudiu/scripts/promo_ingest/tv_ads.py)) | Retailer public terms + attribution link (`source_url`) | **Stored** in `public.promotions` independently of OSM geometry (`store_id` foreign key joins offer to store). |
| **Vector Map Tiles** | `https://tiles.openfreemap.org/styles/positron` & `/dark` rendered in [config.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/core/config.dart) | **OpenFreeMap** (OSM ODbL data + BSD/CC styles) + **MapLibre GL** (`BSD-2-Clause` / `BSD-3-Clause`) | **Transiently rendered & cached by OS/MapLibre SDK** on device (not republished as a competing tile API). |
| **Satellite Imagery (Optional Toggle)** | `server.arcgisonline.com/.../World_Imagery` | **Esri, Vantor, Earthstar Geographics, GIS User Community** | **Transiently rendered** only when user toggles Satellite view; requires commercial/production quota verification if traffic grows. |
| **Fonts & Icons** | Flutter `Material` & `CupertinoIcons` (`MIT`), OS platform system UI fonts | `Apache-2.0` / `BSD-3-Clause` / `MIT` / OS system | Bundled system & Flutter assets (no third-party tracking font CDNs). |

### In-App Reachability
- **Always reachable on the Map:** Floating `'© OpenStreetMap contributors'` chip on [map_screen.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/features/map/map_screen.dart) (`Semantics(button: true)`) opens `/about` ([about_attribution_screen.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/features/settings/about_attribution_screen.dart)), and long-pressing opens `https://www.openstreetmap.org/copyright`.
- **In Settings:** `About & data attribution` (`/about`) + `Third-party licences` (`/licences`) + [web/site/attribution.html](file:///Users/dumitrut/Documents/test%20claudiu/web/site/attribution.html).

### Questions for a Lawyer (OpenStreetMap ODbL & Retailer Terms)
1. **ODbL Produced Work vs. Derivative Database:** Does joining our independently sourced retailer promotion rows (`public.promotions`) to OSM-derived `public.stores` (`osm_id`, coordinates) create a Produced Work (attribution only) or a Derivative Database requiring share-alike publication of matched store tables?
2. **Retailer Merchandising & OSM Boundaries:** If merchants submit custom store corrections through the Merchant Portal, must edits be kept in a separate non-OSM table or contributed back to OpenStreetMap under ODbL Section 4.6?
3. **Production Map Tiles Policy:** Before exceeding free-tier traffic, does commercial app distribution on Google Play / App Store require switching `MAP_STYLE_URL` from public `OpenFreeMap` / `Esri World Imagery` to a commercial agreement (e.g., MapTiler Flex / Protomaps `.pmtiles` on Cloudflare R2)?
4. **Romanian Retail Flyer Indexing:** Verify per [docs/launch/02_business_legal_pack.md](file:///Users/dumitrut/Documents/test%20claudiu/docs/launch/02_business_legal_pack.md) whether linking individual shared deal web cards (`/p/<id>`) with `noindex` complies with EU Database Directive (`sui generis`) and Romanian copyright exceptions.

---

## 2. Software Dependencies Audit (`mobile/pubspec.yaml` & `pubspec.lock`)

PromoMap locks **17 direct packages** (`158` total locked transitive packages in [mobile/pubspec.lock](file:///Users/dumitrut/Documents/test%20claudiu/mobile/pubspec.lock)). At runtime, `ThirdPartyLicencesScreen` ([about_attribution_screen.dart](file:///Users/dumitrut/Documents/test%20claudiu/mobile/lib/features/settings/about_attribution_screen.dart)) reads Flutter's `LicenseRegistry.licenses` and pins any package matching **copyleft keywords (`GPL`, `AGPL`, `LGPL`, `MPL-2.0`, `EUPL`)** to the top of Settings → Third-party licences.

| Direct Package | Purpose | Primary Licence | Restrictive Flag? |
|---|---|---|---|
| `flutter` | UI Framework | `BSD-3-Clause` | No |
| `cupertino_icons` | iOS-style icons | `MIT` | No |
| `drift` | Local SQLite persistence | `MIT` | No |
| `sqlite3_flutter_libs` | SQLite native binaries | `MIT` (wrapper) / Public Domain (SQLite) | No |
| `firebase_core`, `firebase_messaging` | Opt-in push delivery | `BSD-3-Clause` | No |
| `flutter_riverpod` | State management | `MIT` | No |
| `go_router` | Deep links & routing | `BSD-3-Clause` | No |
| `maplibre_gl` | Vector map rendering | `BSD-2-Clause` | No |
| `geolocator` | Location permission & updates | `MIT` | No |
| `supabase_flutter` | Auth, PostGIS RPC client | `MIT` | No |
| `http`, `path`, `path_provider`, `share_plus`, `url_launcher`, `uuid` | Networking, files, sharing, links | `BSD-3-Clause` / `MIT` | No |

> **Action before release build:** Open Settings → **Third-party licences** in the release APK/IPA build (where all native iOS/Android transitive notices are bundled) and verify zero flagged transitive `GPL`/`AGPL`/`LGPL` components exist in Pods/Gradle.
