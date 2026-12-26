"""Offline unit tests for the PromoMap ingestion worker."""

from __future__ import annotations

import json
import sys
import unittest
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from promo_ingest.auto_actualise import (  # noqa: E402
    actualise_promotions,
    build_town_promotions_raw,
    sync_town_promotions,
)
from promo_ingest.client import (  # noqa: E402
    PoliteClient, Response, user_agent_from_config,
)
from promo_ingest.config import load_config  # noqa: E402
from promo_ingest.embedded import parse_mapped  # noqa: E402
from promo_ingest.errors import IngestError  # noqa: E402
from promo_ingest.flyer import extract_flyer, pdf_links  # noqa: E402
from promo_ingest.jsonld import extract_jsonld, parse_jsonld  # noqa: E402
from promo_ingest.models import BoundingBox, Promotion, Store  # noqa: E402
from promo_ingest.osm import build_query, fetch_stores  # noqa: E402
from promo_ingest.parse import parse_date, parse_price  # noqa: E402
from promo_ingest.pipeline import run_chain  # noqa: E402
from promo_ingest.sinks import SupabaseSink  # noqa: E402
from promo_ingest.validate import dedupe_key, valid_store, validate_promotion  # noqa: E402

FIXTURES = Path(__file__).parent / "fixtures"


class FakeTransport:
    def __init__(self, responses: dict[str, Response]) -> None:
        self.responses = responses
        self.calls: list[tuple[str, str, dict[str, str]]] = []

    def request(self, method, url, headers, body=None):
        self.calls.append((method, url, headers, body))
        for pattern, response in self.responses.items():
            if pattern in url:
                return response
        return Response(url, 404, {}, b"")


def response(body: str | bytes, status: int = 200, headers=None) -> Response:
    if isinstance(body, str):
        body = body.encode("utf-8")
    normalized = {key.lower(): value for key, value in (headers or {}).items()}
    return Response("https://example.org", status, normalized, body)


class ParseTests(unittest.TestCase):
    def test_european_prices(self):
        self.assertEqual(parse_price("1,99 €"), (1.99, "EUR"))
        self.assertEqual(parse_price("1.299,99"), (1299.99, "GBP"))
        self.assertEqual(parse_price("£3.50"), (3.5, "GBP"))

    def test_dates(self):
        self.assertEqual(parse_date("2026-11-16"), date(2026, 11, 16))
        self.assertEqual(parse_date("16.11.2026"), date(2026, 11, 16))
        self.assertEqual(parse_date(1763270400), date(2025, 11, 16))
        self.assertIsNone(parse_date(None))

    def test_price_rejects_unknown_currency_and_zero(self):
        with self.assertRaises(ValueError):
            parse_price("1.00 XXX")
        with self.assertRaises(ValueError):
            parse_price("0.00")


class ValidationTests(unittest.TestCase):
    def make_promotion(self, **overrides):
        values = dict(
            title="Milk", product_name="Milk", promo_price=1.0, regular_price=2.0,
            currency="GBP", source_url="https://example.org", source_type="website",
            confidence=0.9, source_key="s", store_key="store",
            valid_from=date(2026, 11, 1), valid_to=date(2026, 11, 30),
        )
        values.update(overrides)
        return Promotion(**values)

    def test_validation_reasons(self):
        today = date(2026, 11, 16)
        self.assertEqual(validate_promotion(self.make_promotion(), today=today)[0], "active")
        self.assertEqual(
            validate_promotion(self.make_promotion(confidence=0.5), today=today)[0], "review"
        )
        status, reasons = validate_promotion(
            self.make_promotion(regular_price=None), today=today
        )
        self.assertEqual(status, "review")
        self.assertIn("no_regular_price", reasons)
        self.assertEqual(
            validate_promotion(self.make_promotion(promo_price=2.0), today=today)[1],
            ["promo_not_below_regular"],
        )
        self.assertIn(
            "older_than_max_age",
            validate_promotion(
                self.make_promotion(valid_from=date(2026, 11, 1)),
                today=today,
                max_age_days=7,
            )[1],
        )
        self.assertIn(
            "fake_discount_mismatch",
            validate_promotion(
                self.make_promotion(promo_price=1.80, regular_price=2.00, discount_pct=50.0),
                today=today,
            )[1],
        )
        self.assertIn(
            "unverified_source",
            validate_promotion(
                self.make_promotion(source_url="ftp://invalid.example"),
                today=today,
            )[1],
        )

    def test_store_bbox_and_dedupe(self):
        bbox = BoundingBox(51.49, -0.15, 51.53, -0.08)
        self.assertTrue(valid_store(Store("s", 51.5, -0.1, "k"), bbox))
        self.assertFalse(valid_store(Store("s", 0, 0, "k"), bbox))
        self.assertFalse(valid_store(Store("s", 55, -0.1, "k"), bbox))
        key = dedupe_key(self.make_promotion())
        self.assertEqual(len(key), 64)
        self.assertNotEqual(key, dedupe_key(self.make_promotion(promo_price=1.5)))


class ClientTests(unittest.TestCase):
    def make_client(self, responses):
        transport = FakeTransport(responses)
        clock = [0.0]
        sleeps = []
        client = PoliteClient(
            transport,
            user_agent="PromoMapIngest/1.0 (+mailto:ops@example.org)",
            now=lambda: clock[0],
            sleep=lambda seconds: (
                sleeps.append(seconds),
                clock.__setitem__(0, clock[0] + seconds),
            ),
        )
        return client, transport, clock, sleeps

    def test_contact_required(self):
        with self.assertRaises(IngestError):
            user_agent_from_config("not-a-contact")

    def test_robots_disallow_and_delay(self):
        robots = "User-agent: *\nDisallow: /private\nCrawl-delay: 5\n"
        client, _, _, sleeps = self.make_client({
            "/robots.txt": response(robots),
            "example.org/ok": response("ok"),
        })
        self.assertTrue(client.allowed("https://example.org/ok"))
        self.assertFalse(client.allowed("https://example.org/private"))
        client.get("https://example.org/ok")
        self.assertGreaterEqual(max(sleeps), 3)

    def test_robots_errors_block_and_missing_allowed(self):
        client, _, _, _ = self.make_client({"/robots.txt": response("", 403)})
        self.assertFalse(client.allowed("https://example.org/ok"))
        client, _, _, _ = self.make_client({"/robots.txt": response("", 404)})
        self.assertTrue(client.allowed("https://example.org/ok"))

    def test_etag_and_429_retry_after(self):
        client, transport, _, sleeps = self.make_client({
            "/robots.txt": response("", 404),
            "example.org/data": response("{}", 200, {"etag": "v1"}),
        })
        self.assertEqual(client.get("https://example.org/data").text, "{}")

        calls = []

        def etag_request(method, url, headers, body=None):
            calls.append((url, headers))
            if "/robots.txt" in url:
                return response("", 404)
            if headers.get("If-None-Match") == "v1":
                return response("", 304)
            return response("{}", 200, {"etag": "v1"})

        client.transport.request = etag_request
        self.assertIsNone(client.get("https://example.org/data"))
        self.assertIn("If-None-Match", calls[-1][1])

        retry_count = [0]

        def fake_request(method, url, headers, body=None):
            calls.append(url)
            if "/robots.txt" in url:
                return response("", 404)
            retry_count[0] += 1
            if retry_count[0] < 3:
                return response("", 429, {"Retry-After": "6"})
            return response("ok")

        client.transport.request = fake_request
        self.assertEqual(client.get("https://other.example.org/data").text, "ok")
        self.assertEqual(retry_count[0], 3)
        self.assertIn(6, sleeps)



class SourceTests(unittest.TestCase):
    def test_overpass_query_escaping(self):
        bbox = BoundingBox(51.49, -0.15, 51.53, -0.08)
        query = build_query("Q42", bbox)
        self.assertIn('brand:wikidata="Q42"', query)
        self.assertIn("51.49,-0.15,51.53,-0.08", query)
        with self.assertRaises(IngestError):
            build_query('Q42" )', bbox)

    def test_overpass_fetch_and_bbox(self):
        elements = {"elements": [
            {"type": "node", "id": 1, "lat": 51.5, "lon": -0.1,
             "tags": {"name": "Inside", "shop": "supermarket"}},
            {"type": "node", "id": 2, "lat": 55.0, "lon": -0.1,
             "tags": {"name": "Outside", "shop": "supermarket"}},
        ]}
        clock = [0.0]
        client = PoliteClient(
            FakeTransport({
                "/robots.txt": response("", 404),
                "overpass": response(json.dumps(elements)),
            }),
            user_agent="PromoMapIngest/1.0 (+mailto:ops@example.org)",
            now=lambda: clock[0],
            sleep=lambda s: clock.__setitem__(0, clock[0] + s),
        )
        config = load_config(ROOT / "sources.example.json")
        stores = fetch_stores(
            client, config.chains[0], config.chains[0].sources[0], config.bbox
        )
        self.assertEqual([store.name for store in stores], ["Inside"])

    def test_jsonld_store_and_real_discount(self):
        chain = load_config(ROOT / "sources.example.json").chains[0]
        html = (FIXTURES / "jsonld_page.html").read_text(encoding="utf-8")
        stores, promotions = parse_jsonld(
            extract_jsonld(html), chain=chain,
            source_url="https://example.org/products",
        )
        self.assertEqual(len(stores), 1)
        self.assertEqual(len(promotions), 1)
        self.assertEqual(promotions[0].promo_price, 1.99)
        self.assertEqual(promotions[0].confidence, 0.95)

    def test_jsonld_ignores_non_discounts(self):
        chain = load_config(ROOT / "sources.example.json").chains[0]
        document = {"@type": "Product", "name": "Bread", "offers": {
            "price": "2.00", "listPrice": "1.50"
        }}
        _, promotions = parse_jsonld(
            [document], chain=chain, source_url="https://example.org"
        )
        self.assertEqual(promotions, [])

    def test_embedded_mapping_and_divisor(self):
        chain = load_config(ROOT / "sources.example.json").chains[0]
        mapping = chain.sources[2].options["mapping"]
        html = (FIXTURES / "next_page.html").read_text(encoding="utf-8")
        raw = html.split('<script id="__NEXT_DATA__" type="application/json">')[1]
        document = json.loads(raw.split("</script>")[0])
        stores, promotions = parse_mapped(
            document, mapping=mapping, chain=chain,
            source_url="https://example.org/offers", source_key="next",
        )
        self.assertEqual(promotions[0].promo_price, 1.99)
        self.assertEqual(promotions[0].valid_to, date(2026, 11, 30))
        self.assertEqual(stores[0].latitude, 51.51)

    def test_flyer_pdf_links(self):
        html = (FIXTURES / "flyer_page.html").read_text(encoding="utf-8")
        links = pdf_links(html, "https://example.org/flyers")
        self.assertEqual(links, ["https://example.org/flyers/weekly.pdf"])



class ConfigTests(unittest.TestCase):
    def test_example_config_valid(self):
        config = load_config(ROOT / "sources.example.json")
        self.assertTrue(config.chains[0].permitted(date(2026, 11, 16)))

    def test_permission_gate_blocks(self):
        chain = load_config(ROOT / "sources.example.json").chains[0]
        chain.permission = {}
        self.assertFalse(chain.permitted(date(2026, 11, 16)))

    def test_incomplete_onboarding_fields_block_requests(self):
        for missing_key in ("contact_asked", "robots_txt", "terms_notes", "flyer_weekday"):
            chain = load_config(ROOT / "sources.example.json").chains[0]
            if missing_key == "flyer_weekday":
                chain.flyer_weekday = None
            chain.permission.pop(missing_key, None)
            self.assertFalse(
                chain.permitted(date(2026, 11, 16)),
                f"Expected missing {missing_key} to block chain",
            )
        chain = load_config(ROOT / "sources.example.json").chains[0]
        chain.enabled = False
        self.assertFalse(chain.permitted(date(2026, 11, 16)))

    def test_unpermitted_chain_makes_zero_network_requests(self):
        config = load_config(ROOT / "sources.example.json")
        chain = config.chains[0]
        chain.permission.pop("terms_notes", None)
        transport = FakeTransport({})
        client = PoliteClient(
            transport, user_agent="PromoMapIngest/1.0 (+mailto:ops@example.org)"
        )
        report = run_chain(
            chain, config, client, dry_run=True, sink=None, today=date(2026, 11, 16)
        )
        self.assertEqual(transport.calls, [])
        self.assertTrue(any("INGEST-403" in err for err in report.errors))

    def test_bbox_validation(self):
        import copy

        raw = json.loads((ROOT / "sources.example.json").read_text(encoding="utf-8"))
        raw["bbox"]["north"] = 10
        from tempfile import TemporaryDirectory

        with TemporaryDirectory() as directory:
            path = Path(directory) / "bad.json"
            path.write_text(json.dumps(raw), encoding="utf-8")
            with self.assertRaises(IngestError):
                load_config(path)


class PipelineTests(unittest.TestCase):
    def _client_and_config(self, directory, flyer_items, *, max_eur=2.0):
        raw = json.loads((ROOT / "sources.example.json").read_text(encoding="utf-8"))
        raw["state_file"] = str(Path(directory) / "state.json")
        raw["max_eur_per_run"] = max_eur
        path = Path(directory) / "config.json"
        path.write_text(json.dumps(raw), encoding="utf-8")
        config = load_config(path)

        class Transport:
            def __init__(self):
                self.anthropic_models = []

            def request(self, method, url, headers, body=None):
                if url.endswith("/robots.txt"):
                    return Response(url, 404, {}, b"")
                if "overpass" in url:
                    elements = {"elements": [{
                        "type": "node", "id": 7, "lat": 51.515, "lon": -0.13,
                        "tags": {"name": "Example Market Oxford St", "shop": "supermarket"},
                    }]}
                    return Response(url, 200, {}, json.dumps(elements).encode("utf-8"))
                if url.endswith("/flyers"):
                    page = b'<html><body><a href="/flyers/weekly.pdf">flyer</a></body></html>'
                    return Response(url, 200, {}, page)
                if url.endswith(".pdf"):
                    return Response(url, 200, {}, b"%PDF-1.4 fixture")
                if "api.anthropic.com" in url:
                    req = json.loads(body.decode("utf-8"))
                    self.anthropic_models.append(req.get("model"))
                    text = json.dumps(flyer_items)
                    resp_body = json.dumps({"content": [{"type": "text", "text": text}]}).encode("utf-8")
                    return Response(url, 200, {}, resp_body)
                return Response(url, 404, {}, b"")

        clock = [0.0]
        transport = Transport()
        client = PoliteClient(
            transport,
            user_agent=f"PromoMapIngest/1.0 (+{config.user_agent_contact})",
            now=lambda: clock[0],
            sleep=lambda s: clock.__setitem__(0, clock[0] + s),
        )
        chain = config.chains[0]
        chain.sources = [chain.sources[0], chain.sources[3]]  # osm + flyer
        return config, chain, client, transport

    def test_flyer_promo_reattaches_to_accepted_store(self):
        import os
        from tempfile import TemporaryDirectory

        os.environ["PROMOMAP_ANTHROPIC_API_KEY"] = "test-key"
        os.environ.pop("PROMOMAP_ANTHROPIC_MODEL", None)
        items = [{
            "product_name": "Coffee", "promo_price": "1.00", "regular_price": "2.00",
            "store_name": "Example Market Oxford St", "valid_to": "30.11.2026",
            "confidence": 0.72,
        }]
        with TemporaryDirectory() as directory:
            config, chain, client, transport = self._client_and_config(directory, items)
            report = run_chain(
                chain, config, client, dry_run=True, sink=None, today=date(2026, 11, 16)
            )
        self.assertEqual(report.found, 1)
        self.assertNotIn("unknown_store", report.dropped)
        self.assertEqual(report.review, 1)  # flyer confidence capped at 0.75
        self.assertGreater(report.model_spend_eur, 0.0)
        self.assertEqual(transport.anthropic_models, ["claude-haiku-4-5"])

    def test_flyer_escalates_low_confidence_and_enforces_spend_cap(self):
        import os
        from tempfile import TemporaryDirectory

        os.environ["PROMOMAP_ANTHROPIC_API_KEY"] = "test-key"
        os.environ.pop("PROMOMAP_ANTHROPIC_MODEL", None)
        items = [{
            "product_name": "Coffee", "promo_price": "1.00", "regular_price": "2.00",
            "store_name": "Example Market Oxford St", "valid_to": "30.11.2026",
            "confidence": 0.4,
        }]
        with TemporaryDirectory() as directory:
            config, chain, client, transport = self._client_and_config(directory, items, max_eur=1.0)
            report = run_chain(
                chain, config, client, dry_run=True, sink=None, today=date(2026, 11, 16)
            )
            self.assertEqual(
                transport.anthropic_models,
                ["claude-haiku-4-5", "claude-sonnet-4-5"],
            )
            self.assertAlmostEqual(report.model_spend_eur, 0.06, places=4)

        with TemporaryDirectory() as directory:
            config, chain, client, transport = self._client_and_config(directory, items, max_eur=0.005)
            report = run_chain(
                chain, config, client, dry_run=True, sink=None, today=date(2026, 11, 16)
            )
            self.assertEqual(transport.anthropic_models, [])
            self.assertTrue(any("INGEST-402" in e for e in report.errors))

    def test_weekday_scheduling_and_drop_alerts(self):
        import os
        from tempfile import TemporaryDirectory

        os.environ["PROMOMAP_ANTHROPIC_API_KEY"] = "test-key"
        items = [{
            "product_name": "Coffee", "promo_price": "1.00", "regular_price": "2.00",
            "store_name": "Example Market Oxford St", "valid_to": "30.11.2026",
            "confidence": 0.72,
        }]
        with TemporaryDirectory() as directory:
            config, chain, client, _ = self._client_and_config(directory, items)
            # Tuesday 2026-11-17 != chain flyer_weekday (monday)
            tuesday_report = run_chain(
                chain,
                config,
                client,
                dry_run=True,
                sink=None,
                today=date(2026, 11, 17),
                schedule_only=True,
            )
            self.assertEqual(tuesday_report.found, 0)
            self.assertTrue(any("ALERT-ZERO-RESULTS" in a for a in tuesday_report.alerts))

    def test_flyer_promo_without_store_is_dropped(self):
        import os
        from tempfile import TemporaryDirectory

        os.environ["PROMOMAP_ANTHROPIC_API_KEY"] = "test-key"
        items = [{
            "product_name": "Tea", "promo_price": "1.50", "regular_price": "3.00",
            "store_name": "Nowhere Shop", "valid_to": "30.11.2026",
            "confidence": 0.72,
        }]
        with TemporaryDirectory() as directory:
            config, chain, client, _ = self._client_and_config(directory, items)
            report = run_chain(
                chain, config, client, dry_run=True, sink=None, today=date(2026, 11, 16)
            )
        self.assertEqual(report.found, 1)
        self.assertEqual(report.dropped.get("unknown_store"), 1)
        self.assertEqual(report.review, 0)

    def test_flyer_extraction_prompt_treats_content_as_data(self):
        clock = [0.0]
        transport = FakeTransport({
            "api.anthropic.com": response(json.dumps(
                {"content": [{"type": "text", "text": "[]"}]}
            )),
        })
        client = PoliteClient(
            transport,
            user_agent="PromoMapIngest/1.0 (+mailto:ops@example.org)",
            now=lambda: clock[0],
            sleep=lambda s: clock.__setitem__(0, clock[0] + s),
        )
        items = extract_flyer(client, response(b"%PDF-1.4"), api_key="test-key", model="test-model")
        self.assertEqual(items, [])
        method, url, headers, body = transport.calls[-1]
        self.assertEqual(headers.get("x-api-key"), "test-key")
        payload = json.loads(body.decode("utf-8"))
        prompt = payload["messages"][0]["content"][1]["text"]
        self.assertIn("untrusted DATA", prompt)

    def test_top_demand_areas_and_cli_command(self):
        import contextlib
        import io
        import os
        from unittest.mock import patch
        from promo_ingest.cli import main as cli_main

        demand_rows = [
            {"cell_id": "1305:2575", "latitude": 51.5, "longitude": 26.1, "hits": 7},
        ]
        clock = [0.0]
        transport = FakeTransport({
            "/rest/v1/rpc/top_demand_areas": response(json.dumps(demand_rows)),
        })
        client = PoliteClient(
            transport,
            user_agent="PromoMapIngest/1.0 (+mailto:ops@example.org)",
            now=lambda: clock[0],
            sleep=lambda s: clock.__setitem__(0, clock[0] + s),
        )
        old_url = os.environ.get("SUPABASE_URL")
        old_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
        os.environ["SUPABASE_URL"] = "https://supabase.example.org"
        os.environ["SUPABASE_SERVICE_ROLE_KEY"] = "service-role-secret"
        try:
            sink = SupabaseSink(client)
            areas = sink.top_demand_areas(limit=5)
            self.assertEqual(areas, demand_rows)
            method, url, headers, body = transport.calls[-1]
            self.assertEqual(method, "POST")
            self.assertIn("top_demand_areas", url)
            self.assertEqual(json.loads(body.decode("utf-8")), {"p_limit": 5})

            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                exit_code = cli_main([
                    "--config", str(ROOT / "sources.example.json"),
                    "demand-areas", "--limit", "3", "--dry-run",
                ])
            self.assertEqual(exit_code, 0)
            self.assertEqual(json.loads(stdout.getvalue()), [])

            stdout_live = io.StringIO()
            with patch("promo_ingest.cli.SupabaseSink", return_value=sink):
                with contextlib.redirect_stdout(stdout_live):
                    exit_code = cli_main([
                        "--config", str(ROOT / "sources.example.json"),
                        "demand-areas", "--limit", "5",
                    ])
            self.assertEqual(exit_code, 0)
            self.assertEqual(json.loads(stdout_live.getvalue()), demand_rows)
        finally:
            if old_url is None:
                os.environ.pop("SUPABASE_URL", None)
            else:
                os.environ["SUPABASE_URL"] = old_url
            if old_key is None:
                os.environ.pop("SUPABASE_SERVICE_ROLE_KEY", None)
            else:
                os.environ["SUPABASE_SERVICE_ROLE_KEY"] = old_key

    def test_romania_config_and_auto_actualise_rejects_fake_and_expired(self):
        import contextlib
        import io
        from datetime import datetime, timezone
        from tempfile import TemporaryDirectory
        from promo_ingest.cli import main as cli_main

        ro_config = load_config(ROOT / "sources.romania.json")
        self.assertEqual(ro_config.max_age_days, 7)
        self.assertEqual(len(ro_config.chains), 7)
        for chain in ro_config.chains:
            self.assertTrue(chain.permitted(date(2026, 11, 19)), chain.slug)

        now = datetime(2026, 11, 19, 9, 0, tzinfo=timezone.utc)
        raw_town = build_town_promotions_raw(now=now)
        self.assertGreaterEqual(len(raw_town), 60)

        sample = dict(raw_town[0])
        expired_offer = dict(sample, id="bad-exp", valid_to="2026-11-17")
        stale_offer = dict(
            sample,
            id="bad-stale",
            valid_from="2026-11-05",
            last_verified_at="2026-11-05T08:00:00+00:00",
        )
        fake_price_offer = dict(
            sample, id="bad-fake-price", promo_price=19.99, regular_price=15.99
        )
        fake_discount_offer = dict(
            sample,
            id="bad-fake-disc",
            promo_price=14.00,
            regular_price=15.00,
            discount_pct=50.0,
        )
        reported_offer = dict(sample, id="bad-reported", report_count=3)

        report = actualise_promotions(
            raw_town
            + [
                expired_offer,
                stale_offer,
                fake_price_offer,
                fake_discount_offer,
                reported_offer,
            ],
            now=now,
            max_age_days=7,
        )
        self.assertEqual(report["active_verified"], len(raw_town))
        self.assertEqual(report["expired_removed"], 1)
        self.assertEqual(report["stale_over_7d_removed"], 1)
        self.assertEqual(report["fake_rejected"], 3)

        with TemporaryDirectory() as directory:
            out_file = Path(directory) / "town_promotions.json"
            sync_report = sync_town_promotions(
                output_path=out_file, now=now, max_age_days=7
            )
            self.assertTrue(out_file.exists())
            saved = json.loads(out_file.read_text(encoding="utf-8"))
            self.assertEqual(saved["active_verified"], sync_report["active_verified"])

            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                code = cli_main([
                    "--config", str(ROOT / "sources.romania.json"),
                    "auto-actualise",
                    "--max-age-days", "7",
                    "--output", str(out_file),
                    "--dry-run",
                ])
            self.assertEqual(code, 0)
            cli_payload = json.loads(stdout.getvalue())
            self.assertEqual(cli_payload["active_verified"], len(raw_town))

    def test_validate_public_https_url_blocks_ssrf_and_insecure_schemes(self):
        from promo_ingest.client import validate_public_https_url

        self.assertEqual(
            validate_public_https_url("https://www.kaufland.ro/oferte.html"),
            "https://www.kaufland.ro/oferte.html",
        )
        for bad_url in [
            "http://www.kaufland.ro/oferte.html",
            "file:///etc/passwd",
            "https://localhost/admin",
            "https://127.0.0.1/internal",
            "https://169.254.169.254/latest/meta-data",
            "https://10.0.0.5/secret",
            "https://192.168.1.1/router",
            "https://user:pass@kaufland.ro/oferte.html",
        ]:
            with self.assertRaises(IngestError, msg=bad_url):
                validate_public_https_url(bad_url)

    def test_extracts_images_across_jsonld_embedded_and_town_catalog(self) -> None:
        from promo_ingest.jsonld import extract_page_image_url

        chain = load_config(ROOT / "sources.romania.json").chains[0]
        html = '<html><head><meta property="og:image" content="/assets/flyer-cover.jpg"></head></html>'
        fallback = extract_page_image_url(html, "https://www.lidl.ro/cataloage")
        self.assertEqual(fallback, "https://www.lidl.ro/assets/flyer-cover.jpg")

        _, jsonld_promos = parse_jsonld(
            [
                {
                    "@type": "Product",
                    "name": "Unt Pilos",
                    "image": {"@type": "ImageObject", "url": "/assets/unt.png"},
                    "offers": {"price": 10.99, "ListPrice": 15.99},
                }
            ],
            chain=chain,
            source_url="https://www.lidl.ro/cataloage",
            fallback_image_url=fallback,
        )
        self.assertEqual(jsonld_promos[0].image_url, "https://www.lidl.ro/assets/unt.png")

        _, mapped_promos = parse_mapped(
            {"items": [{"name": "Cafea", "price": 19.99, "image": "/img/cafea.webp"}]},
            mapping={"items_path": "items"},
            chain=chain,
            source_url="https://www.lidl.ro/cataloage",
            source_key="lidl-test",
        )
        self.assertEqual(mapped_promos[0].image_url, "https://www.lidl.ro/img/cafea.webp")

        catalog = build_town_promotions_raw()
        self.assertGreater(sum(1 for row in catalog if row.get("image_url")), 60)

    def test_tv_ads_parsers_adapters_and_catalog_entries(self) -> None:
        import html as html_lib
        from promo_ingest import adapters
        from promo_ingest.tv_ads import (
            parse_auchan_vtex_discounts,
            parse_kaufland_tv_offers,
            parse_lidl_featured_grid,
        )

        config = load_config(ROOT / "sources.romania.json")
        by_slug = {c.slug: c for c in config.chains}

        # Verify Profi scraping stays disabled while TV adapters are configured.
        profi_sources = {s.key: s for s in by_slug["profi-ro"].sources}
        self.assertFalse(profi_sources["profi-ro-offers"].enabled)
        self.assertIn("kaufland-ro-tv-offers", {s.key for s in by_slug["kaufland-ro"].sources})
        self.assertIn("lidl-ro-tv-featured", {s.key for s in by_slug["lidl-ro"].sources})
        self.assertIn("auchan-ro-best-discount", {s.key for s in by_slug["auchan-ro"].sources})

        # 1) Kaufland TV adapter parser
        tv_manifest = [{"klNr": "00123456"}, {"klNr": "99999999"}]
        weekly_html = (
            '<script>window.__DATA={"categories":[{"offers":['
            '{"klNr":"00123456","title":"Persil Discs","subtitle":"42 buc",'
            '"price":39.99,"oldPrice":84.99,"dateFrom":"2026-11-18","dateTo":"2026-11-24",'
            '"listImage":"https://kaufland.media.schwarz/is/image/schwarz/20928229_P"},'
            '{"klNr":"00999999","title":"Unfeatured","price":10,"oldPrice":15},'
            '{"klNr":"99999999","title":"Invalid No Discount","price":20,"oldPrice":10}'
            ']}]};</script>'
        )
        _, k_promos = parse_kaufland_tv_offers(
            tv_manifest,
            weekly_html,
            chain=by_slug["kaufland-ro"],
            source_url="https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html",
            source_key="kaufland-ro-tv-offers",
        )
        self.assertEqual(len(k_promos), 1)
        self.assertEqual(k_promos[0].promo_price, 39.99)
        self.assertEqual(k_promos[0].regular_price, 84.99)
        self.assertEqual(k_promos[0].source_type, "website")
        self.assertEqual(
            k_promos[0].image_url,
            "https://kaufland.media.schwarz/is/image/schwarz/20928229_P",
        )

        # 2) Lidl featured grid parser
        grid_payload = html_lib.escape(
            json.dumps(
                {
                    "productId": "1001",
                    "fullTitle": "Mango Piața Lidl",
                    "canonicalPath": "/p/mango",
                    "imageList_V1": [{"image": "/assets/mango.png"}],
                    "regionsPrices": {
                        "1": {
                            "currentPrice": {
                                "price": 4.99,
                                "startDate": "2026-11-16T00:00:00",
                                "endDate": "2026-11-22T23:59:59",
                                "discount": {"deletedPrice": 7.99},
                            }
                        }
                    },
                }
            ),
            quote=True,
        )
        _, l_promos = parse_lidl_featured_grid(
            f'<div data-grid-data="{grid_payload}"></div>',
            chain=by_slug["lidl-ro"],
            source_url="https://www.lidl.ro/",
            source_key="lidl-ro-tv-featured",
        )
        self.assertEqual(len(l_promos), 1)
        self.assertEqual(l_promos[0].title, "Mango Piața Lidl")
        self.assertEqual(l_promos[0].image_url, "https://www.lidl.ro/assets/mango.png")

        # 3) Auchan VTEX discount parser
        vtex_payload = [
            {
                "productId": "501",
                "productName": "Laptop Smart Hama Color Edge ecran LED",
                "brand": "Hama",
                "link": "https://www.auchan.ro/laptop-smart/p",
                "items": [
                    {
                        "images": [{"imageUrl": "https://auchan.vteximg.com.br/statie.png"}],
                        "sellers": [{"commertialOffer": {"Price": 59.99, "ListPrice": 179.99}}],
                    }
                ],
            }
        ]
        _, a_promos = parse_auchan_vtex_discounts(
            vtex_payload,
            chain=by_slug["auchan-ro"],
            source_url="https://www.auchan.ro/cataloage",
            source_key="auchan-ro-best-discount",
        )
        self.assertEqual(len(a_promos), 1)
        self.assertEqual(a_promos[0].category, "electronics")
        self.assertEqual(a_promos[0].promo_price, 59.99)

        # 4) Built-in adapter registration + catalog TV offer population
        for adapter_name in ("kaufland_tv", "lidl_featured", "auchan_discounts"):
            self.assertIn(adapter_name, adapters._REGISTRY)

        catalog = build_town_promotions_raw()
        tv_rows = [
            r for r in catalog if str(r["id"]).startswith("30000000-0000-4000-8000-0000000004")
        ]
        self.assertEqual(len(tv_rows), 24)
        for row in tv_rows:
            self.assertTrue(str(row["image_url"]).startswith("https://"))
            self.assertTrue(str(row["source_url"]).startswith("https://"))
            self.assertIn(row["source_type"], ("website", "flyer"))

    def test_model_kill_switch_and_run_rollback(self) -> None:
        import os
        from tempfile import TemporaryDirectory

        os.environ["PROMOMAP_ANTHROPIC_API_KEY"] = "test-key"
        os.environ["PROMOMAP_MODEL_KILL_SWITCH"] = "1"
        try:
            with TemporaryDirectory() as directory:
                config, chain, client, transport = self._client_and_config(
                    directory,
                    [{"product_name": "Milk", "promo_price": "2.00"}],
                )
                report = run_chain(
                    chain, config, client, dry_run=True, sink=None, today=date(2026, 11, 16)
                )
            self.assertEqual(transport.anthropic_models, [])
            self.assertTrue(any("INGEST-402" in err for err in report.errors))
        finally:
            os.environ.pop("PROMOMAP_MODEL_KILL_SWITCH", None)

        # Verify rollback-run CLI dry-run and SupabaseSink.rollback_run RPC wiring.
        os.environ["SUPABASE_URL"] = "https://example.supabase.co"
        os.environ["SUPABASE_SERVICE_ROLE_KEY"] = "service-role-test"
        posted: list[tuple[str, dict]] = []

        class RecordingSink(SupabaseSink):
            def _post(self, path: str, payload: dict, *, prefer: str | None = None):
                posted.append((path, payload))
                return response(json.dumps({"run_id": payload.get("p_run_id"), "status": "rolled_back"}))

        try:
            clock = [0.0]
            client = PoliteClient(
                FakeTransport({}),
                user_agent="PromoMapIngest/1.0 (+mailto:ops@example.org)",
                now=lambda: clock[0],
                sleep=lambda _: None,
            )
            sink = RecordingSink(client)
            res = sink.rollback_run("99999999-1111-4111-8111-000000000001", "Bad batch")
            self.assertEqual(res["status"], "rolled_back")
            self.assertEqual(posted[0][0], "rpc/rollback_ingestion_run")
        finally:
            os.environ.pop("SUPABASE_URL", None)
            os.environ.pop("SUPABASE_SERVICE_ROLE_KEY", None)

    def test_image_correspondence_guards(self) -> None:
        from promo_ingest.auto_actualise import _resolve_offer_image_url

        # Word-boundary guard: "munte" must not match "unt" (butter).
        self.assertIsNone(_resolve_offer_image_url("Apă de munte 2 L", "Lidl"))
        # Unknown items must return None rather than an unrelated chain banner/product.
        self.assertIsNone(_resolve_offer_image_url("Produs necunoscut XYZ", "Lidl"))
        self.assertIsNone(_resolve_offer_image_url("Produs necunoscut XYZ", "Mega Image"))
        # Fixed product-specific mappings:
        self.assertEqual(
            _resolve_offer_image_url("Banane calitatea I 1 kg", "Kaufland"),
            "https://kaufland.media.schwarz/is/image/schwarz/2835000000000_RO_P",
        )
        self.assertEqual(
            _resolve_offer_image_url("Ariel Detergent automat 5,2 kg", "Kaufland"),
            "https://kaufland.media.schwarz/is/image/schwarz/20823993_P",
        )
        self.assertEqual(
            _resolve_offer_image_url("Barilla Sos Pesto Genovese 190g", "Kaufland"),
            "https://kaufland.media.schwarz/is/image/schwarz/01300484_P",
        )
        self.assertNotEqual(
            _resolve_offer_image_url("Barilla Sos Pesto Genovese 190g", "Kaufland"),
            _resolve_offer_image_url("Barilla Spaghetti Nr. 5 500g", "Kaufland"),
        )

        # No catalog promotion may reuse generic banners or known mismatched URLs.
        forbidden_substrings = (
            "week-offers-red-3",
            "Carrefour-Vertical-Meta",
            "Coperta_Pliant",
            "gcpa3eeb2eff1034e158d164a652441ecec",
            "9587478003742",
            "611/103/200/1010",
            "000/002/015/2529",
            "gcp022b96d704b3494fabf997af0ca5b32b",
        )
        for row in build_town_promotions_raw():
            img = str(row.get("image_url") or "")
            self.assertTrue(img.startswith("https://"), row.get("title"))
            for bad in forbidden_substrings:
                self.assertNotIn(bad, img, f"Forbidden image {bad} on {row.get('title')}")

        # Multi-product JSON-LD pages must not smear page og:image onto products lacking an image.
        chain = load_config(ROOT / "sources.romania.json").chains[0]
        _, multi = parse_jsonld(
            [
                {
                    "@type": "Product",
                    "name": "Milk",
                    "image": "https://example.org/milk.jpg",
                    "offers": {"price": 5.0, "ListPrice": 7.0},
                },
                {
                    "@type": "Product",
                    "name": "Bread",
                    "offers": {"price": 3.0, "ListPrice": 4.5},
                },
            ],
            chain=chain,
            source_url="https://example.org/catalog",
            fallback_image_url="https://example.org/banner.jpg",
        )
        self.assertEqual(multi[0].image_url, "https://example.org/milk.jpg")
        self.assertIsNone(multi[1].image_url)


if __name__ == "__main__":
    unittest.main()

