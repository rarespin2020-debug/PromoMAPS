# Error codes and recurring fixes

Use these stable codes in bug reports and API/UI errors. When an error repeats,
look up its code here first and apply or verify the listed fix before starting a
new investigation. Add a new code and a tested resolution whenever a new error
type is fixed; do not silently reuse a code for a different error type.

## Admin panel

| Code | Error type / symptom | Cause | Fix |
|---|---|---|---|
| `ADMIN-NET-001` | Browser says it cannot reach the review server / `Failed to fetch` | The admin process is stopped, or the browser is using a different host/port. | Start `python3 admin.py --database <the same database used by ingestion>` from the project directory. Keep that process running and open `http://127.0.0.1:8080`. Verify with `curl http://127.0.0.1:8080/api/review?status=pending`. |
| `ADMIN-001` | Invalid review status, JSON body, or editable fields | Request body/parameters are malformed or include unsupported fields. | Send a JSON object, use only documented fields, and use `pending`, `approved`, or `rejected` for status. |
| `ADMIN-002` | Review item or promotion not found | The requested ID does not exist in the database opened by the running panel. | Confirm the ID and restart the panel with the ingestion application's SQLite database. |
| `ADMIN-003` | Item cannot be edited or decided | The review item is no longer pending; a decision has already been recorded. | Refresh the queue and select a pending item. Decisions are one-way. |
| `ADMIN-004` | Promotion approval reports invalid values | Required promotion fields or confidence values do not pass validation. | Correct the displayed values, save, then approve. |
| `ADMIN-005` | User report rejected | Reporter, report text, or target ID is missing or out of bounds. | Provide a reporter (1-200 characters), report text (1-4000 characters), and a valid review or promotion ID. |
| `ADMIN-006` | Source image unavailable or invalid | Image data is missing, malformed, too large, or its bytes do not match PNG/JPEG/WebP. | Store a valid supported image data URI no larger than 5 MB, or use the PDF preview fallback. |
| `ADMIN-007` | Flyer PDF preview failed | Source URL is unreachable, not a PDF, or disallowed by public-address/size checks. | Verify that the flyer URL serves a PDF from a public IP; the fetcher refuses redirects and downloads over 25 MB. |
| `ADMIN-008` | Host/origin rejected | Request came through a non-loopback host or a foreign Origin. | Open the panel on `127.0.0.1` or `localhost`; the unauthenticated panel intentionally refuses non-loopback use. |
| `ADMIN-009` | Endpoint not found | The requested URL/method is not part of the admin API. | Use the routes implemented by `admin.py`; check the browser's Network panel for the requested path and method. |
| `ADMIN-500` | Internal server error | An unexpected server or SQLite error occurred. | Check the terminal running `admin.py` for the logged traceback, then reproduce and add the specific cause/fix under a new code. |
| `ADMIN-API-001` | Client received invalid JSON | Server returned a malformed JSON response. | Inspect the endpoint response and server log; restore valid JSON serialization and add a regression test. |
| `ADMIN-UNKNOWN` | Error lacks a recognized code | A client-side or unclassified failure was caught without a known type. | Inspect browser console/server logs, assign a new stable code to the concrete error type, and document its verified fix here. |

## Ingestion worker

Worker failures expose their stable code on `IngestionRunError`, and persist it
to `ingestion_runs.error_code` and `ingestion_run_attempts.error_code`.

| Code | Error type / symptom | Cause | Fix |
|---|---|---|---|
| `INGEST-001` | Flyer fetch/PDF verification failed | URL, network, response, size, or PDF signature is invalid. | Confirm a reachable public HTTP(S) URL returns PDF bytes under 25 MB; redirects and private IPs are refused. |
| `INGEST-002` | Vision model call failed | Provider adapter raised an exception. | Check provider configuration, credentials, rate limits, and adapter logs; retry after resolving the provider error. |
| `INGEST-003` | Model returned an invalid shape | Model output is not a sequence of promotion mappings. | Make the adapter return a sequence of objects matching the documented promotion fields and confidence format. |
| `INGEST-004` | Promotion or run-log persistence failed | SQLite open/schema/insert/update or serialized data failed. | Inspect the database path, permissions, schema, and run error; correct the underlying storage issue and add a regression test. If storage is unavailable, the error is returned with this code but cannot be persisted in SQLite. |
| `INGEST-005` | Retry delay failed | Injected/backoff sleeper raised an exception. | Restore a functioning sleeper or set `retry_delay_seconds` to a valid nonnegative value. |
| `INGEST-999` | Unclassified ingestion failure | An exception occurred outside a known failure boundary. | Inspect the run and attempt logs, identify the concrete operation, then assign and document a specific code. |

## Watchlist notifications

Notification delivery status and codes are persisted in `push_notifications`.
The daily limit uses UTC calendar dates, a unique
`(user_id, notification_date)` enqueue constraint, and a delivery-time claim
guard. The Supabase dispatcher sends to at most one registered device for a
user on a UTC day, even when old queue entries remain. A notification is
claimed before calling the provider; failed or interrupted attempts are not
retried that day to preserve at-most-once delivery attempts.

| Code | Error type / symptom | Cause | Fix |
|---|---|---|---|
| `WATCH-001` | Push delivery failed | The injected provider adapter raised while sending to the stored device token. | Check provider credentials, token validity, and adapter logs. The failed attempt is retained and cannot be retried for that user on the same UTC day; later matching promotions can notify on a later day. |
| `WATCH-002` | Notification dispatch was deferred | SQLite could not claim or update queued notifications after promotion persistence. An attempt left as `sending` may indicate the process stopped during a provider call. | Check the database path, permissions, and SQLite logs. Queued notifications can be dispatched with `project.dispatch_pending_notifications`; do not reset a `sending` record unless the provider confirms no push was delivered. |
| `WATCH-003` | A queued notification was suppressed | Another notification for the user had already been claimed on the current UTC delivery day. This can happen when old queued notifications are dispatched together. | No action is needed; the daily cap is enforced at both enqueue and delivery time. Review `push_notifications` if deciding which queued promotion should be prioritized. |
| `WATCH-004` | Watchlist registration rejected | The user ID, watchwords, coordinates, radius, or push token are invalid. | Provide a non-empty user ID, at least one non-empty watchword, finite latitude/longitude within bounds, finite radius from 0 to 500 km, and a non-empty token. |
| `WATCH-005` | Watchlist registration could not be saved | SQLite could not create or update the user's watchlist. | Check the database path and permissions, then retry registration after resolving the SQLite error. |
| `PUSH-007` | An older queued push was suppressed | The user already had a push attempt in the current UTC delivery day. | No action is needed; the Supabase dispatcher sends at most one device notification per user per UTC day and records suppressed queue entries as failed. |

## Privacy and telemetry API

| Code | Error type / symptom | Cause | Fix |
|---|---|---|---|
| `TELEMETRY-001` | Consent, event, crash, or feedback request rejected | Invalid UUID, unsupported event, invalid field values, or extra request fields. | Send only the documented fields with a UUID anonymous ID, one allowlisted event name, and bounded crash/feedback values. Never send message bodies or stack traces as crash data. |
| `TELEMETRY-002` | Analytics, crash report, or feedback request forbidden | The anonymous ID has not opted in, or consent was withdrawn. | Ask for explicit opt-in and enable collection only after consent. Do not retry collection while consent is off. |
| `TELEMETRY-003` | Telemetry data could not be stored | SQLite failed while updating consent or storing/deleting submitted data. | Check the database path, permissions, and SQLite error logs; resolve storage failure before retrying. |

## Flutter app and Supabase

| Code | Error type / symptom | Cause | Fix |
|---|---|---|---|
| `APP-001` | App displays a configuration error at startup | Supabase URL/key or initial map coordinates are missing or invalid, or an optional MapLibre style URL is malformed. | Set `SUPABASE_URL` and `SUPABASE_ANON_KEY`; `MAP_STYLE_URL` is optional because the app defaults to satellite imagery. If set, use an absolute HTTP(S) style URL; HTTP is accepted for loopback, or RFC1918 IPv4 only in a debug build with `ALLOW_INSECURE_HTTP_FOR_LOCAL_TESTING=true`. Keep initial coordinates finite and within latitude/longitude ranges; use only the public anon key. |
| `APP-002` | Anonymous sign-in failed | Supabase anonymous Auth is disabled or the network/project configuration is unavailable. | Enable anonymous sign-ins in Supabase Auth and verify the project URL/key and network access. |
| `APP-003` | Promotion loading falls back to local cache | The Supabase/PostGIS request failed. | Check `promotions_in_bbox` (or legacy `nearby_promotions`), PostGIS migration status, RLS, and connectivity; cached results remain available. |
| `APP-004` | Analytics event was not recorded | Consent is off or the Supabase insert failed. | Do not force collection; verify the consent RPC and analytics RLS policy after the user opts in. |
| `APP-005` | Crash summary was not recorded | Consent is off or the Supabase insert failed. | Keep crash reporting disabled without consent; verify table schema and RLS after opt-in. The app intentionally sends no stack trace or error message. |
| `APP-006` | Feedback could not be submitted | The user is not opted in, or the feedback request failed. | Enable anonymous diagnostics to submit feedback; for opted-in users, verify Supabase connectivity and the consent-aware RLS policy. |
| `APP-007` | Privacy choice could not be synchronized | The local preference was updated, but the consent RPC failed. | Verify connectivity and the `set_telemetry_consent` RPC. Collection remains disabled locally after a failed opt-out; retry to delete server-side data. |
| `APP-008` | Fresh promotions could not be cached locally | Drift/SQLite cache persistence failed after the Supabase query succeeded. | Check local database availability. The app still returns the fresh server results; cached results will refresh on a later successful write. |
| `APP-009` | Promotion loading failed | Supabase failed and the local promotion cache could not be read, or another repository error prevented results. | Verify connectivity, `promotions_in_bbox` (or legacy `nearby_promotions`), and Drift database availability; the map can fall back only when cached rows are readable. |
| `APP-010` | Navigation could not be opened | The external OpenStreetMap navigation link could not be launched. | Verify that a browser or compatible external app is available and retry. |
| `APP-011` | Local privacy preference could not be read | Drift could not read the saved consent value. | Check local database availability and permissions; do not enable collection until the stored choice can be read. |
| `APP-012` | Firebase failed to initialize or push alerts are unavailable | The Android/iOS Firebase configuration is missing or invalid. | Core app usage continues without Firebase, but push registration reports `APP-012` until Firebase app files and APNs/FCM setup are configured as described in `mobile/README.md`. |
| `APP-013` | Local database failed to initialize | Drift could not open or initialize its SQLite database. | Check device storage availability and app permissions, then restart the app. |
| `APP-014` | Android build failed with missing `PluginRegistry.Registrar` | MapLibre 0.20.0 uses Flutter's removed Android embedding v1 API. | Upgrade `maplibre_gl` to at least 0.21.0, use Dart 3.4 or newer, run `flutter pub get`, then rebuild. Verified with `flutter analyze`, `flutter test`, and a debug APK build. |
| `APP-015` | Android app remained on its native splash while startup services initialized | `runApp()` was called only after Supabase, Firebase, and Drift initialization plus a local preference read, so a delayed plugin prevented Flutter's first frame. | Render `AppBootstrap` immediately, show progress while services initialize, bound startup waits, and show a coded retry state on failure. Regression-tested to verify the Flutter UI renders while initialization is pending. |
| `APP-016` | Store-chain filter could not be populated | The public chain request failed or the MVP migration was not applied. | Apply `202611110003_mvp_map.sql`, verify the local API and `chains` read policy, then retry. |
| `APP-017` | Device location could not be used | Location services are disabled, permission was denied, or the device could not return a fix. | Enable location services/permission or choose coordinates manually from the welcome tour. |
| `APP-018` | Supabase client could not be initialized | The URL/key configuration was malformed or the local client setup failed before the app could start. | Verify `SUPABASE_URL` and the publishable/anon key, then rebuild; do not use the service-role key. |
| `APP-019` | Saved promotion or store favorite could not be read or changed | Supabase request failed or the current user lacks a registered session. | Sign in with email, apply the MVP migration, verify owner-only policies, and retry. Saved data is cached locally after a successful server response. |
| `APP-020` | Promotion share sheet could not be opened | Android has no compatible share target or the platform share service failed. | Install/enable a share-capable app and retry. |
| `APP-021` | Promotion report could not be submitted | The report was rejected by the reports table/RLS or the backend was unreachable. | Sign in with email, apply the MVP migration, verify report ownership policy, and retry. |
| `APP-022` | Map tiles did not load | The configured MapLibre style or tile service could not be reached. | Check the style URL and connectivity. The promotion list/search remain usable while the map surface displays a fallback. |
| `MERCHANT-008` | Store address lookup failed | The OpenStreetMap Nominatim service was unavailable, throttled, or returned invalid data. | Retry after a short pause or enter the full address and verified coordinates manually. Keep lookups user-triggered and follow the Nominatim usage policy. |
| `APP-023` | Backend or local startup initialization timed out | Supabase setup, Drift initialization, or local preference loading exceeded its startup deadline. | Verify local storage and backend configuration; retry from the startup error screen. The app now renders Flutter UI before initialization begins. |
| `APP-024` | App startup failed unexpectedly | An unclassified exception occurred while preparing app services. | Use the logged exception type/stack to identify the failing initializer, assign a specific stable code if needed, and retain the retryable startup error UI. |
| `APP-025` | Launch-area or allowed-chain configuration could not be loaded | `assets/promo_map_config.json` is missing, malformed, or has invalid coordinates/chain names. | Restore valid JSON with a non-empty city/country, finite WGS84 coordinates, and a string array of configured chains; rebuild the app. |
| `APP-026` | Store website details could not be loaded | The public store or chain website query failed. | Check the `202611120001_store_catalog_ingestion.sql` migration, public store/chain read policies, and network; retry from the store page. Unverified OSM website links are labeled as such. |
| `APP-500` | Unhandled application exception recorded for diagnostics | An exception reached Flutter's framework or platform error handler. | Review the local error details and reproduce the failing operation; crash telemetry stores only this stable code, exception type, and app version when the user has consented. |
| `AUTH-001` | Registered-account action attempted by a guest | A save, watchlist, report, or account-deletion request requires a registered session. | Sign in with email before retrying; public browsing remains available without an account. |
| `AUTH-002` | Email sign-in code could not be sent | Supabase email provider or SMTP is not configured/reachable. | Configure email Auth and SMTP in Supabase; local development can inspect mail in the local Mailpit service. |
| `AUTH-003` | Email sign-in code was invalid or expired | The entered code was mistyped or expired. | Request a fresh code and verify it before expiration. |
| `AUTH-004` | Account could not be signed out | Supabase Auth request failed. | Check connectivity and retry; local user data is not deleted by sign-out. |
| `AUTH-005` | Account and data deletion failed | The delete-account RPC is unavailable or the session is invalid. | Apply the MVP migration, verify the authenticated `delete_my_account` grant, and retry while signed in. |
| `WATCH-006` | Watchlist could not be saved | The request failed due to a connectivity or backend error. | Verify Supabase connectivity, session state, and the `save_watchlist` RPC; ensure the radius is no greater than 500 km. |
| `FCM-001` | Notification permission was not granted | OS notification permission was declined or disabled. | Ask the user to enable notifications in OS settings; do not silently override their choice. |
| `FCM-002` | Firebase did not return a device token | Firebase native configuration/APNs setup is incomplete or token retrieval failed. | Configure Android/iOS Firebase files, APNs credentials, and Firebase Cloud Messaging before retrying registration. |
| `FCM-003` | Refreshed device token could not be saved | Token refresh arrived while the app could not reach Supabase or RLS rejected the update. | Check the anonymous auth session, `device_tokens` owner policy, and connectivity; register again on the next user request. |
| `FCM-004` | Push dispatch could not authenticate with Firebase | The FCM service-account secret or OAuth exchange is invalid/unavailable. Claimed pushes are not retried. | Update the Edge Function `FCM_SERVICE_ACCOUNT` secret and inspect provider configuration; do not reset sending/failed rows unless delivery is confirmed absent. |

Supabase push dispatch also uses these stable codes:

| Code | Error type / symptom | Cause | Fix |
|---|---|---|---|
| `PUSH-001` | FCM rejected a notification | The FCM send request returned a non-success response or network error. | Check the device token, Firebase project, and FCM logs. The claimed attempt is not retried that UTC day. |
| `PUSH-002` | Notification could not be finalized | The notification was not in `sending` state when the finish RPC ran. | Inspect the notification row and dispatcher logs; do not reset it unless FCM delivery is confirmed absent. |
| `PUSH-003` | Push dispatcher received an unsupported method | The Edge Function was invoked with a method other than POST or OPTIONS. | Invoke the function with POST from its trusted scheduler. |
| `PUSH-004` | Push dispatcher is not configured | Supabase/Firebase secrets are missing or the service-account JSON is invalid. | Set the Edge Function secrets documented in `mobile/README.md` and redeploy if needed. |
| `PUSH-005` | Push dispatcher rejected the caller | The shared dispatch secret is absent or does not match. | Configure the same secret in the trusted scheduler and Edge Function; never expose it in the mobile app. |
| `PUSH-006` | Queued pushes could not be claimed | The Supabase RPC or database operation failed. | Verify the migration is applied and the Edge Function uses the service-role key. |

## Supabase store catalog importer

The importer records runs in `catalog_import_runs`. A failed run includes its
stable code and a bounded error message. Transient source/network failures are
retried up to three times; validation and authorization errors are not retried.

| Code | Error type / symptom | Cause | Fix |
|---|---|---|---|
| `CATALOG-400` | Import configuration or source data is invalid | Bounds, category, URL, currency, operator contact, or source host is invalid or unsafe. | Correct the configured bounding box or HTTPS source, set a monitored `PROMOMAP_IMPORT_CONTACT`, and keep retailer offer pages on the exact manually verified official host. |
| `CATALOG-401` | Supabase server credentials are missing | `SUPABASE_URL` or `SUPABASE_SERVICE_ROLE_KEY` is absent. | Set these variables only in the trusted server environment; never put the service-role key in the app or checked-in configuration. |
| `CATALOG-403` | Retailer offer source is not verified | The source config lacks explicit verification, or an unauthorized caller tried to import/review. | Verify the retailer domain and page manually, mark the configured source verified, and use the service-role importer or an administrator account. |
| `CATALOG-404` | No store or configured chain/store was found | The bounded OSM query had no named stores, or configured retailer identity was not imported. | Check the bounds, import the store first, and verify its OSM type/ID and chain name. |
| `CATALOG-413` | Source response or import batch is too large | The source exceeded 1.5 MB/12 MB limits, or more than 500 stores were returned. | Narrow the bounds or reduce the source page; do not increase limits without checking source-service policies. |
| `CATALOG-500` | Import failed and its run log could not be finalized | The backend failed while persisting the run outcome. | Check Supabase connectivity and `catalog_import_runs` service-role grants; use process logs to recover the run ID and failure. |
| `CATALOG-502` | OpenStreetMap, retailer, or Supabase request failed | The upstream service or network returned an error; transient failures are retried. | Check the source URL/service status and retry later. The importer refuses redirects and non-public external hosts. |
| `CATALOG-999` | Unclassified catalog import failure | An unexpected exception interrupted the run. | Inspect the logged run and server traceback, then add a specific stable code and regression test for the confirmed cause. |

## Recording a new fix

1. Reproduce the error and identify its concrete cause.
2. Assign a unique stable code and include it in the API response or UI message.
3. Add the symptom, cause, and verified resolution to this document.
4. Add or update a regression test for the failure and its resolution.
5. If the code reappears, consult this entry first and verify whether its
   documented fix applies before investigating other causes.
