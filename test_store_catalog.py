import json
import unittest
from unittest.mock import patch

from scripts import import_store_catalog as catalog


class StoreCatalogTests(unittest.TestCase):
    def test_normalizes_named_shops_and_uses_way_center(self):
        stores = catalog.normalize_osm_stores(
            [
                {
                    "type": "way",
                    "id": 123,
                    "center": {"lat": 51.5, "lon": -0.1},
                    "tags": {
                        "name": "Market",
                        "brand": "Example Markets",
                        "shop": "supermarket",
                        "addr:housenumber": "4",
                        "addr:street": "High Street",
                        "addr:postcode": "SW1A 1AA",
                        "website": "https://example.test/",
                        "opening_hours": "Mo-Sa 08:00-20:00",
                    },
                },
                {
                    "type": "node",
                    "id": 456,
                    "lat": 51.5,
                    "lon": -0.1,
                    "tags": {"shop": "supermarket"},
                },
                {
                    "type": "node",
                    "id": 789,
                    "lat": 51.5,
                    "lon": -0.1,
                    "tags": {"name": "Bad URL", "shop": "pharmacy", "website": "http://bad.test"},
                },
            ]
        )
        self.assertEqual(len(stores), 2)
        store = stores[0]
        self.assertEqual(store["osm_type"], "way")
        self.assertEqual(store["latitude"], 51.5)
        self.assertEqual(store["category"], "groceries")
        self.assertEqual(store["address"], "4 High Street, SW1A 1AA")
        self.assertEqual(store["website_url"], "https://example.test/")
        self.assertIsNone(stores[1]["website_url"])

    def test_offer_parser_requires_sale_price_same_host_and_future_validity(self):
        markup = """
        <script type="application/ld+json">
        {"@type":"Product","name":"Coffee","brand":{"name":"Roaster"},
         "offers":{"@type":"Offer","price":"4.00","highPrice":"5",
           "priceCurrency":"GBP","priceValidUntil":"2099-12-31",
           "url":"/coffee-deal"}}
        </script>
        <script type="application/ld+json">
        {"@type":"Product","name":"No price","offers":{"@type":"Offer","url":"/none"}}
        </script>
        <script type="application/ld+json">
        {"@type":"Product","name":"Other host","offers":{"@type":"Offer",
         "price":"1","url":"https://other.test/deal"}}
        </script>
        """
        offers = catalog.parse_offers(
            markup,
            page_url="https://retailer.test/offers",
            currency="GBP",
            default_category="groceries",
        )
        self.assertEqual(len(offers), 1)
        self.assertEqual(offers[0]["source_url"], "https://retailer.test/coffee-deal")
        self.assertEqual(offers[0]["promo_price"], 4.0)
        self.assertEqual(offers[0]["regular_price"], 5.0)
        self.assertEqual(offers[0]["discount_pct"], 20.0)
        self.assertEqual(offers[0]["brand"], "Roaster")

    def test_ordinary_product_listing_without_sale_evidence_is_ignored(self):
        offers = catalog.parse_offers(
            """
            <script type="application/ld+json">
            {"@type":"Product","name":"Everyday tea",
             "offers":{"@type":"Offer","price":"4.00"}}
            </script>
            """,
            page_url="https://retailer.test/products/tea",
            currency="GBP",
            default_category="groceries",
        )
        self.assertEqual(offers, [])

    def test_offer_source_requires_explicit_domain_verification(self):
        class NoRequest:
            def request(self, *args, **kwargs):
                raise AssertionError("unverified sources must not make requests")

        with self.assertRaisesRegex(catalog.ImportErrorCode, "CATALOG-403"):
            catalog._prepare_offer_source(
                NoRequest(),
                {
                    "chain": "Example",
                    "website_url": "https://retailer.test/",
                    "page_url": "https://retailer.test/offers",
                },
            )

    def test_offer_source_must_stay_on_configured_official_host(self):
        with self.assertRaisesRegex(catalog.ImportErrorCode, "CATALOG-400"):
            catalog._prepare_offer_source(
                object(),
                {
                    "chain": "Example",
                    "website_url": "https://retailer.test/",
                    "page_url": "https://attacker.test/offers",
                    "verified": True,
                },
            )

    def test_bbox_is_bounded_and_rejects_large_areas(self):
        query = catalog._overpass_query(
            {"south": 51.49, "west": -0.15, "north": 51.53, "east": -0.08}
        )
        self.assertIn("51.49,-0.15,51.53,-0.08", query)
        with self.assertRaisesRegex(catalog.ImportErrorCode, "CATALOG-400"):
            catalog._overpass_query(
                {"south": 50, "west": -1, "north": 52, "east": 1}
            )

    def test_fetch_retries_transient_failures_with_bounded_backoff(self):
        delays = []
        with patch.object(
            catalog,
            "_fetch",
            side_effect=[
                catalog.ImportErrorCode("CATALOG-502", "busy", retryable=True),
                b"ok",
            ],
        ):
            payload, attempts = catalog._fetch_with_retries(
                "https://overpass-api.de/api/interpreter",
                max_bytes=10,
                sleeper=delays.append,
            )
        self.assertEqual((payload, attempts), (b"ok", 2))
        self.assertEqual(delays, [1])

    def test_run_logs_success_and_failure(self):
        class FakeRest:
            def __init__(self):
                self.updates = []

            def request(self, method, path, payload=None, *, prefer=None):
                if method == "POST" and path == "catalog_import_runs":
                    return [{"id": "run-id"}]
                if method == "POST" and path == "rpc/upsert_osm_store_catalog":
                    return len(payload["p_stores"])
                if method == "PATCH" and path == "catalog_import_runs?id=eq.run-id":
                    self.updates.append(payload)
                    return None
                raise AssertionError(f"Unexpected Supabase request: {method} {path}")

        config = {
            "bbox": {
                "south": 51.49,
                "west": -0.15,
                "north": 51.53,
                "east": -0.08,
            },
            "offer_sources": [],
        }
        response = json.dumps(
            {
                "elements": [
                    {
                        "type": "node",
                        "id": 123,
                        "lat": 51.5,
                        "lon": -0.1,
                        "tags": {"name": "Market", "shop": "supermarket"},
                    }
                ]
            }
        ).encode()
        rest = FakeRest()
        with patch.object(catalog, "_fetch_with_retries", return_value=(response, 1)):
            result = catalog.run_import(config, rest)
        self.assertEqual(result, (1, 0, "run-id"))
        self.assertEqual(rest.updates[0]["status"], "succeeded")
        self.assertEqual(rest.updates[0]["attempts"], 1)

        failed_rest = FakeRest()
        with patch.object(
            catalog,
            "_fetch_with_retries",
            side_effect=catalog.ImportErrorCode("CATALOG-502", "Overpass unavailable"),
        ):
            with self.assertRaisesRegex(catalog.ImportErrorCode, "CATALOG-502"):
                catalog.run_import(config, failed_rest)
        self.assertEqual(failed_rest.updates[0]["status"], "failed")
        self.assertEqual(failed_rest.updates[0]["error_code"], "CATALOG-502")


if __name__ == "__main__":
    unittest.main()
