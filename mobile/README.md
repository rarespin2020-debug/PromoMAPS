# Flutter app

The mobile app is Flutter/Dart, Material 3, and supports system light/dark mode.
It uses Riverpod, `go_router`, an adapter-based MapLibre map, Supabase Auth and
Postgres, Drift for offline promotion caching, and Firebase Cloud Messaging.

## Frontend experience

The app opens with a short first-run welcome tour, then a full-screen promotions
map with a draggable local-deals panel. Its custom PromoMap identity uses a
white and sky-blue palette, a branded area/search header, deal-first offer
cards, and a floating rounded Explore / Search / Saved / Settings dock rather
than standard navigation-app controls. Category and radius filters, text
search, saved offers, watchlist settings, promotion details, and store details
remain available. Promotion pins are grouped and show counts; selected offers
and categories are identified with icons and labels as well as color. The
interface includes loading placeholders, actionable empty states, accessible
labels, and large tap targets. The system theme controls light and dark
appearance.

## Requirements and native project setup

Use Flutter 3.22 / Dart 3.4 or newer. Android Studio/SDK is required for
Android builds, and full Xcode is required for iOS builds. This generated iOS
runner uses Swift Package Manager; install CocoaPods only if a plugin you add
requires it. Generate the platform runners once from this folder:

```sh
flutter create --platforms android,ios --org com.example .
flutter pub get
dart run build_runner build --delete-conflicting-outputs
```

The repository CI pins Flutter 3.47.9 and Java 21. It runs `flutter analyze`,
the Flutter tests, and an Android arm64 debug compile without any project
credentials. Local development may use a newer compatible stable Flutter
version.

The current Android application ID and iOS bundle ID are both
`com.example.localpromotions`; these are temporary development placeholders,
not reserved identifiers. Before Firebase setup or distribution, choose a
unique reverse-DNS ID under a domain or organization you control (for example,
`com.yourcompany.localpromotions`), use it consistently for Android and iOS,
and register both apps with those exact IDs in Firebase. Update the Android
`applicationId` and iOS `PRODUCT_BUNDLE_IDENTIFIER` values to match.

The app renders its own startup screen before initializing plugins and local
storage. Firebase initializes after the main app UI, so missing push setup does
not hold the map behind the native splash. A startup timeout or error shows a
stable error code and retry button instead of leaving the splash displayed
indefinitely.

In Firebase Console, create a Firebase project, add an Android app with the
exact Android application ID and an iOS app with the exact iOS bundle ID, then
download their config files to the paths below. For iOS push, configure an
Apple Push Notification authentication key in the Firebase project's Cloud
Messaging settings. You need an Apple Developer account/team to create and
configure the production app identifier and APNs credentials.

Enable anonymous sign-in in Supabase Auth for browsing. Registered-only
features use Supabase email OTP; configure email Auth and SMTP to deliver codes.
Put the Firebase app config in `android/app/google-services.json` and
`ios/Runner/GoogleService-Info.plist` using Firebase's setup instructions;
those credentials are intentionally not committed. Enable APNs for the iOS
Firebase app and Android FCM for the Android app.

Supply Supabase configuration at build/run time. The map defaults to satellite
imagery; `MAP_STYLE_URL` is optional and can replace it with a style URL from
your chosen provider:

```sh
flutter run \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
```

Use the Supabase publishable/anon key only in the app; never put the service
role key, FCM service account, or push-dispatch secret in Dart code or a
`--dart-define`. The launch city and allowed chains live in
`assets/promo_map_config.json`; the checked-in defaults are London and
Independent. Edit that file to change the launch area or chain filter.
`.env.example` lists the build-time values, but Flutter does not automatically
load `.env` files.

The default satellite layer uses Esri World Imagery and displays its source
credit on the map. Review [Esri's World Imagery terms](https://goto.arcgisonline.com/maps/World_Imagery)
and current provider limits before distribution; for production, use a
satellite provider and plan licensed for your expected traffic, then set
`MAP_STYLE_URL` to that provider's MapLibre style URL. Google Maps and Waze
data is not copied into the app.

### Install a local Android test build

With the local Supabase stack running, build a debug APK for an Android phone
on the same trusted Wi-Fi network. Replace the LAN address with the Mac's
current address (`ipconfig getifaddr en0`) and use the local `ANON_KEY` from
`supabase status` (never `SERVICE_ROLE_KEY`):

```sh
flutter build apk --debug --target-platform android-arm64 \
  --dart-define=SUPABASE_URL=http://192.168.1.14:56321 \
  --dart-define=SUPABASE_ANON_KEY=YOUR_LOCAL_ANON_KEY \
  --dart-define=ALLOW_INSECURE_HTTP_FOR_LOCAL_TESTING=true
```

The explicit insecure-HTTP option is honored only by debug builds and only for
RFC1918 IPv4 addresses. The debug Android manifest permits cleartext traffic;
the release manifest does not. Keep the phone and development Mac on a trusted
network and do not expose the local Supabase ports to the Internet. Share
`build/app/outputs/flutter-apk/app-debug.apk` with the phone, install it, and
allow installation from that file source when Android prompts. Firebase is
optional for this local test: the map and backend work, while push alerts
report `APP-012` until Firebase is configured. Keep the Supabase stack running
and connect the phone to the same Wi-Fi as the Mac. The current test APK points
at the Mac's current LAN address and includes one demo promotion near London;
rebuild it if that address changes.

To use a different map, `MAP_STYLE_URL` must be an HTTPS MapLibre style URL
from a provider whose terms permit your use. If that style uses OSM data, keep
its visible attribution and follow the
[OSM tile usage policy](https://operations.osmfoundation.org/policies/tiles/);
do not use `tile.openstreetmap.org` as a production tile CDN. The map
implementation is isolated behind `PromotionMapAdapter` so a Google Maps or
Mapbox adapter can replace MapLibre.

## Supabase backend

From the repository root, link the Supabase project and apply migrations:

```sh
supabase login
supabase link --project-ref YOUR_PROJECT_REF
supabase db push
```

The migrations create promotions, chains, stores, PostGIS viewport search,
private watchlists and saved items, reports, device tokens, RLS policies,
consent-gated telemetry, feedback, and the daily push outbox. The
`promotions_in_bbox` RPC expands chain-wide offers to stores in the viewport.
The legacy Python ingestion/admin scripts still use their SQLite database;
migrate or publish promotions through a trusted service-role backend before
treating Supabase as the production source of truth. Never expose the
service-role key to the mobile app. The local Supabase config enables
anonymous sign-in for app testing; configure and enable anonymous Auth
separately in a hosted project.

### Merchant submissions and website offers

After signing in with email, a store owner can open **Settings → Submit store
promotions**, submit business details, a full street address, and the store's
coordinates (the location button is intended to be used while at the store).
They also enter the store's chain/brand name; staff verifies it when approving
the application. Add approved chain names to `assets/promo_map_config.json` if
they should appear in the map's chain filter.
Applications and offers are private and pending until an administrator reviews
them. Website imports are limited to HTTPS pages on the merchant's staff-verified
domain. The importer reads Schema.org `Product`/`Offer` JSON-LD, caps each page
at 1.5 MB and 50 candidates, does not follow redirects, and queues results for
review instead of publishing them automatically.

### Real store catalog and retailer offers

The separate server-side catalog importer loads named shops in the configured
bounds from OpenStreetMap, retaining OSM IDs, addresses, coordinates, opening
hours and attribution. Store website URLs from OSM are explicitly marked
unverified; verified merchant or retailer domains are marked as official.
Website offers are imported only from pages configured by an administrator on
the exact verified HTTPS domain, then appear in **Settings → Review merchant
submissions** for approval. There are no retailer offer sources configured by
default, so the app will not claim live sales until you add and verify official
pages.

See the repository [README](../README.md#real-store-catalog-and-verified-retailer-offers)
for the required migration, server environment variables, configuration format
and import command. The service-role key must remain on the server. Every
catalog import attempt is logged in `catalog_import_runs`, and transient source
failures are retried up to three times.

Apply the migrations and deploy the importer before enabling this flow:

```sh
supabase db push
supabase functions deploy import-merchant-offers
```

In Supabase Authentication, assign the `admin` value in the user's **app
metadata** (`{"role":"admin"}`), not user-editable metadata. The
**Review merchant submissions** screen then appears in Settings. Verify a
merchant's identity, store address and website ownership before approving.
Mark a website verified only after checking control of that domain. Approving
an application creates its public store; approving an offer publishes it to
the map. Rejections remain private to the submitting merchant. Never grant the
admin app-metadata role to merchant accounts. Sign out and back in after
changing an administrator's app metadata so the new claim is present in its
session token.

Large stores should publish valid Product/Offer JSON-LD on their own website.
The merchant submits a page URL from that website; imports are restricted to
the verified host and require evidence of a promotion (sale wording, a
valid-through date, or an aggregate price range). This is not a general-purpose
web crawler and does not import arbitrary domains or ordinary product listings.

### Store locations, roads, and directions

The approved store address and its latitude/longitude are saved together. Map
positions use the store coordinates. **Navigate** offers Google Maps, Waze, or
Apple Maps, with a geo-URI fallback. Satellite imagery is the default; road
names and navigation routes come from the user's external navigation app, not
from satellite imagery.

During store registration, merchants can explicitly search a full address
using OpenStreetMap's Nominatim service, choose a result, and verify the
coordinates at the storefront. Searches are user-triggered, limited to five
results, and rate-limited to one request per second on the device. Results are
attributed to OpenStreetMap contributors. The public Nominatim service is
capacity-limited and not a production geocoding backend; before opening
registration broadly, use a cached, rate-limited proxy or a provider/service
you operate. Follow the
[Nominatim usage policy](https://operations.osmfoundation.org/policies/nominatim/).
Do not copy Google Maps or Waze addresses or place data into the database.

The demo seed still contains fictional offers and sample locations; it must
not be treated as a real merchant directory or production address data. Real
store locations are added through verified merchant applications. Do not
associate sample promotions with actual businesses.

Run the local schema/behavior suite from the repository root with:

```sh
cd supabase/tests
npm ci
npm test
```

Seed 50 clearly fictional local offers and five sample stores after applying
migrations:

```sh
docker exec -i supabase_db_local-promotions \
  psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres < supabase/seed.sql
```

The seed is idempotent and intended for local evaluation only. Never apply
fictional prices to a production project.

This runs the migration and pgTAP assertions on PGlite/PostgreSQL with the
PostGIS and pgTAP extensions, including real PostGIS radius calculations. The
test harness supplies a minimal local `auth` schema; it is not the Supabase
Auth service or a deployment. For end-to-end Supabase Auth, RLS, and Edge
Function integration, use the Supabase CLI with Docker and a separate local
stack. This project uses local ports 56320–56327 so it can run alongside
another Supabase development stack using the CLI defaults.

Deploy the FCM Edge Function and configure secrets:

```sh
supabase secrets set PUSH_DISPATCH_SECRET=LONG_RANDOM_SECRET \
  FCM_SERVICE_ACCOUNT='{"project_id":"...","client_email":"...","private_key":"..."}'
supabase functions deploy dispatch-push
```

Schedule `dispatch-push` from Supabase Cron or another trusted scheduler, and
send `Authorization: Bearer LONG_RANDOM_SECRET`. The function claims each
daily notification before sending. A failed/interrupted FCM attempt is not
retried, to honor the per-user daily at-most-once rule.

For a running local Supabase stack, apply pending migrations without resetting
the database:

```sh
npx supabase@latest migration up --local
```

The Android debug APK can be installed from
`mobile/build/app/outputs/flutter-apk/app-debug.apk`. If the app cannot reach
the development backend, confirm the phone and Mac are on the same Wi-Fi and
rebuild with the Mac's current LAN address. The app renders before guest
authentication, so backend unavailability should not prevent the interface
from opening. Radius filtering uses the center of the visible map bounds; the
app sends the viewport bounds, not a separate exact device location.

## Release readiness

The checked-in Android ID is a development placeholder and release signing is
not configured. Do not distribute a release build until you have selected a
unique Android application ID and iOS bundle ID, configured the matching
Firebase apps, installed production HTTPS Supabase/map configuration, and
created a private Android upload keystore. Keep signing credentials outside
source control.

For Android, create `android/key.properties` (already ignored by Git) with
`storeFile`, `storePassword`, `keyAlias`, and `keyPassword`, and store the
keystore outside the source tree or in a protected signing location. Use a
unique application ID with
`-PlocalPromotionsApplicationId=com.yourorganization.promomap`; the release
build is configured to reject the example ID or missing signing credentials.
The debug APK is for local device testing only and uses the debug signing key
and local network configuration.

Before store submission, also configure production Supabase Auth email
delivery, apply and verify all migrations against the hosted project, set up
FCM/APNs and the trusted push scheduler, review the privacy policy and store
disclosures, and test the signed release on physical Android and iOS devices.
These external accounts, signing material, and hosted credentials are not
available in this workspace, so a store-ready release cannot be produced here.

## Local checks

```sh
dart format lib test
flutter analyze
flutter test
```

The Python SQLite backend tests remain at the repository root and can be run
with `python3 -m unittest -v`.
