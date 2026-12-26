# PromoMap ingestion worker

Polite, bounded data-ingestion worker that collects store locations and
promotions from configured retailer sources and writes them to the Supabase
schema (`chains`, `stores`, `promotions`) through service-role-guarded
database functions. The mobile app only reads that database.

## Commands

```bash
# Dry run (no writes; prints the per-chain report JSON)
python3 scripts/promo_ingest_cli.py --config sources.example.json run --dry-run

# Live run (requires SUPABASE_URL + SUPABASE_SERVICE_ROLE_KEY in the environment)
python3 scripts/promo_ingest_cli.py --config sources.example.json run

# Check robots.txt for specific URLs
python3 scripts/promo_ingest_cli.py --config sources.example.json check-robots https://example.org/products
```

## Configuration

`sources.example.json` describes the launch-area bbox, the User-Agent
contact, and one entry per chain with its permission record and source
ladder. A chain makes **zero requests** unless `permission.basis` and a
`permission.reviewed_on` within the last year are present.

| Source kind | What it does |
|---|---|
| `osm` | Overpass query for `brand:wikidata` inside the bbox |
| `jsonld` | JSON-LD Store/LocalBusiness + Product offers (real price drops only) |
| `embedded_json` | `__NEXT_DATA__`-style script JSON mapped by dotted paths |
| `json_endpoint` | Public JSON endpoint mapped by dotted paths (optional `price_divisor`) |
| `flyer` | Finds PDF links, extracts offers via the Anthropic Messages API; results capped at confidence 0.75 and always routed to review |
| `adapter` | Plugin hook; see `scripts/promo_ingest_adapters_example.py` |

## Environment variables

- `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` — live writes.
- `PROMOMAP_ANTHROPIC_API_KEY` (or `ANTHROPIC_API_KEY`) and optional
  `PROMOMAP_ANTHROPIC_MODEL` (default `claude-sonnet-4-5`) — flyer sources.

## Compliance

The worker refuses to start without a contact in the User-Agent, fetches and
obeys robots.txt per host (including after redirects and Crawl-delay; missing
robots.txt means allowed, 401/403/5xx/unreachable means disallowed), keeps at
least 3 seconds between requests to the same host, honours `Retry-After` on
429/503, revalidates with ETag, and treats flyer text strictly as data, never
as instructions. No IP rotation, browser impersonation, CAPTCHA solving, or
logins.

## Tests

```bash
python3 -m unittest -v        # offline unit tests (repo root)
cd supabase/tests && npm test # pgTAP schema checks (PostGIS)
python3 scripts/dry_run_fixture.py  # fixture smoke run of the pipeline
```
