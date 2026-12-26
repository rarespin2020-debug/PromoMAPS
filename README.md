# Flyer promotion ingestion

## Local Setup (Docker & Local Supabase)

Develop and verify all changes against a local Supabase instance (Docker) or the embedded PostGIS/PGlite test runner before touching any hosted project:

```sh
# 1. Start local Supabase stack (requires Docker Desktop / Engine running)
supabase start
supabase db reset   # applies all migrations in supabase/migrations/ + seed.sql

# 2. Or run the self-contained PostGIS + pgTAP schema suite and 100k-row load test (no Docker daemon needed)
node supabase/tests/run-schema-tests.mjs
node supabase/tests/load-test-promotions-near.mjs

# 3. Check robots.txt compliance for all configured chain URLs
python3 scripts/promo_ingest_cli.py --config sources.example.json check-robots

# 4. Run the polite ingestion worker in dry-run or against local Supabase
python3 scripts/promo_ingest_cli.py --config sources.example.json run --dry-run
python3 scripts/promo_ingest_cli.py --config sources.example.json run --schedule

# 5. Disable a chain immediately (kill switch + takedown)
python3 scripts/promo_ingest_cli.py --config sources.example.json takedown example-market --dry-run
```

See [LAUNCH.md](LAUNCH.md) for the launch readiness checklist, owners, incident runbooks, and go/no-go criteria, and [scripts/promo_ingest/README.md](scripts/promo_ingest/README.md) for the ingestion source ladder and configuration format.

## Mobile app and Supabase

The Flutter Android/iOS application and Supabase/PostGIS backend live in
[mobile/](mobile/) and [supabase/](supabase/). Start with
[mobile/README.md](mobile/README.md) for SDK setup, Firebase configuration,
migrations, and run commands. The app uses Material 3, Riverpod, go_router,
MapLibre behind a swappable map adapter, Drift caching, Supabase Auth/RLS, and
Firebase Cloud Messaging.

GitHub Actions runs Flutter analysis/tests and an Android debug compile, the
PostGIS schema/behavior suite, Python backend tests, and the admin JavaScript
syntax check on pushes and pull requests. The workflow uses placeholder build
configuration only; it does not deploy or validate hosted Supabase, Firebase,
or release signing credentials.

The flyer-PDF ingestion worker and local review panel below still use SQLite.
The separate real-store catalog importer writes to Supabase using a server-only
service key; it does not expose scraping or database credentials to the app.

The mobile app now includes a merchant application and promotion review flow.
Store owners can search an address using OpenStreetMap's Nominatim, verify its
coordinates at the store, and submit it for approval before offers can be
published. Verified merchants can import Schema.org Product/Offer JSON-LD from
their own HTTPS website, and all imported offers require moderation before
appearing on the map. The map defaults to attributed satellite imagery and
opens turn-by-turn directions in an external navigation app. See
[mobile/README.md](mobile/README.md#merchant-submissions-and-website-offers)
for migration, review, satellite tile licensing, and address lookup policy.
Google Maps/Waze data is not copied, and seed data remains fictional and is
not suitable as a real store directory.

## Real store catalog and verified retailer offers

The configured store-catalog importer queries OpenStreetMap (OSM) for named
shops in a small configured bounding box, preserves each OSM feature ID for
idempotent updates, imports addresses, coordinates, opening hours and listed
websites, and records OSM attribution in the database. Data coverage depends
on the OSM map in the selected area; confirm addresses and locations before
relying on them. OSM website entries are shown as unverified. Only a configured
and staff-verified retailer domain is labeled as an official website.

The current example bounds cover a small part of central London and are in
[store_catalog_config.json](store_catalog_config.json). Apply the migration,
set the server-only environment variables, then run:

```sh
supabase db push
export SUPABASE_URL=https://YOUR_PROJECT.supabase.co
export SUPABASE_SERVICE_ROLE_KEY=YOUR_SERVER_ONLY_SERVICE_ROLE_KEY
export PROMOMAP_IMPORT_CONTACT=operator@example.com
python3 scripts/import_store_catalog.py
```

Never put the service-role key in the Flutter app, a checked-in file, or
`store_catalog_config.json`; replace the example contact with a monitored
operator email for public Overpass use. The importer limits an area to 0.1 square degrees,
an import to 500 stores, page downloads to 1.5 MB, and each configured retailer
page to 50 offers. It retries transient source failures up to three times.
Every run is recorded in `catalog_import_runs`; OSM imports can be repeated
safely using the OSM type and ID.

Retailer offers are read only from explicitly listed HTTPS pages on a
staff-verified official domain. To add one, first verify the retailer and page
manually, then add an `offer_sources` item with `chain`, `website_url`,
`page_url`, `"verified": true`, `currency`, and `category`. An optional
`store_osm` object (`{"type":"node","id":123}`) limits its offers to one
previously imported store; omit it for chain-wide offers. The importer accepts
structured Schema.org Product/Offer price data with sale evidence and never
publishes candidates automatically. Admins review and approve candidates in
**Settings → Review merchant submissions**. No retailer offer sources are
configured by default, so no current sales are claimed until verified source
pages are added.

The mobile store page separates retailer websites from individual offer-source
links. **Navigate** lets the shopper choose Google Maps, Waze, or Apple Maps,
with a generic geo-URI fallback. Directions open in the external navigation
app; no Google Maps or Waze listings are copied into PromoMap. OSM-derived data
is attributed as © OpenStreetMap contributors and remains subject to the ODbL.
For wider coverage, respect Overpass service limits and expand the configured
area in small batches rather than repeatedly querying a large region.

`project.py` provides a SQLite-backed worker. It handles PDF fetching, candidate
validation, persistence, retries, and run/attempt logs; it does not select or
configure a model provider. Supply a `VisionModel` implementation whose
`extract_promotions(pdf_bytes, source_url)` method sends the PDF to a
vision-capable model and returns a sequence of mappings.

Each candidate must include:

- `title`: non-empty string, at most 300 characters.
- `confidence`: numeric score from `0` to `1`.
- Optional string fields: `description`, `product`, `discount`, `valid_from`,
  `valid_to`, and `terms`. Dates must use `YYYY-MM-DD`.
- Optional `latitude` and `longitude`: provide both as finite numeric
  coordinates to enable radius matching. Latitude is `-90..90`; longitude is
  `-180..180`.

Candidates with invalid fields or confidence below the configured threshold go
to `promotion_review_queue`; valid candidates are inserted into `promotions`.
The worker creates these tables if they do not exist. See
`FlyerIngestionWorker._initialize_schema` for the default columns.

## Watchlist matching and push notifications

When a promotion with coordinates is inserted by ingestion or approved in the
admin panel, the backend matches it against each user's watchwords and radius.
Watchwords are case-insensitive substrings of the promotion title,
description, product, discount, or terms. The user's configured radius is in
kilometers and includes promotions exactly on its boundary. Radius distance
uses the great-circle distance between the user's and promotion's coordinates.
The daily limit is one notification per user per UTC calendar day, regardless
of how many watchwords or promotions match. Promotions without coordinates do
not produce location matches.

Register or update a user's watchlist and device token with
`project.register_watchlist_user(database_path, user_id, watchwords, latitude,
longitude, radius_km, push_token)`. Supply a provider adapter as a callable
accepting `(push_token, payload)` when constructing the ingestion worker or
`admin.ReviewApplication`. The payload contains `notification_id`,
`promotion_id`, and `title`. For example:

```python
from project import FlyerIngestionWorker

def send_push(push_token, payload):
    push_provider.send(push_token, payload)

worker = FlyerIngestionWorker(
    "promotions.sqlite", my_vision_model, push_sender=send_push
)
```

Without a configured sender, matching notifications remain queued. Use
`project.dispatch_pending_notifications(database_path, send_push)` to send
queued notifications later. Delivery attempts and outcomes are recorded in
`push_notifications`; a failed or in-progress attempt is not retried, preserving
the at-most-once-per-user-per-UTC-day guarantee.
The standalone `python3 admin.py` command has no provider configured; construct
`admin.ReviewApplication(database_path, push_sender=send_push)` in an embedding
application to deliver notifications after manual approval.

```python
from project import FlyerIngestionWorker

worker = FlyerIngestionWorker(
    database_path="promotions.sqlite",
    model=my_vision_model,  # implements VisionModel
    max_attempts=3,
    min_confidence=0.75,
)
result = worker.ingest("https://public.example/flyer.pdf")
```

`ingestion_runs` records each run, and `ingestion_run_attempts` records each
attempt. Exhausted retries raise `IngestionRunError`, which includes the run
ID and stable error code so callers can inspect its persisted log. Error codes
are also recorded on failed runs and attempts. See
[ERROR_FIXES.md](ERROR_FIXES.md) for known worker failure types and fixes. The default PDF fetcher allows
HTTP(S) URLs resolving to public IP addresses, refuses redirects, checks the
PDF signature, and limits downloads to 25 MB.

Run the standard-library tests with:

```sh
python3 -m unittest -v
```

## Review admin

Start the local review panel against the same SQLite database:

```sh
python3 admin.py --database promotions.sqlite
```

Open `http://127.0.0.1:8080`. The panel lists pending review items, supports
editing fields before approval, rejecting candidates, and reviewing reports
associated with an item or its approved promotion. The `user_reports` table can
be populated through `POST /api/reports` with a JSON body containing `reporter`,
`report_text`, and either `review_item_id` or `promotion_id`.

The optional `page_image_data` candidate field may contain a base64 data URI
(`image/png`, `image/jpeg`, or `image/webp`), limited to 5 MB when served.
When no supported page image is present, the panel previews the original PDF
through a server-side fetch and opens at optional `page_number` candidate
metadata. The server refuses non-public flyer addresses using the same checks
as ingestion.

The admin server has no authentication and is intended for loopback use only.
Do not bind it to a public or shared network interface without adding an
authenticated deployment layer.

Admin API and browser errors include stable codes. Consult
[ERROR_FIXES.md](ERROR_FIXES.md) for known symptoms and fixes; add a documented
code and regression test when resolving a new error type.

## Legacy SQLite telemetry endpoints

The local Python admin server retains `/api/privacy/consent`,
`/api/analytics/events`, `/api/crash-reports`, and `/api/feedback` for local
integration/testing. The Flutter application uses the Supabase tables and
`set_telemetry_consent` RPC instead. Both paths allow only `map_open`,
`filter_use`, `promotion_view`, and `navigate_tap`; neither should collect event
properties or raw crash stack traces. Consent withdrawal erases collected
telemetry and feedback. See [mobile/README.md](mobile/README.md) for the client
and Supabase contract.
