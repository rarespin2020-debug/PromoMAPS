"""Offline smoke run of the ingestion pipeline against fixture responses."""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from promo_ingest.client import PoliteClient, Response  # noqa: E402
from promo_ingest.config import load_config  # noqa: E402
from promo_ingest.pipeline import run_chain  # noqa: E402

FIXTURES = ROOT / "tests" / "fixtures"


class FixtureTransport:
    def request(self, method, url, headers, body=None):
        if url.endswith("/robots.txt"):
            return Response(url, 404, {}, b"")
        if "overpass" in url:
            return Response(url, 200, {}, json.dumps({"elements": [{
                "type": "node", "id": 1, "lat": 51.515, "lon": -0.13,
                "tags": {"name": "Example Market Oxford St", "shop": "supermarket"},
            }]}).encode())
        if url.endswith("/products"):
            return Response(url, 200, {}, (FIXTURES / "jsonld_page.html").read_bytes())
        if url.endswith("/offers"):
            return Response(url, 200, {}, (FIXTURES / "next_page.html").read_bytes())
        return Response(url, 404, {}, b"")


def main() -> None:
    config = load_config(ROOT / "sources.example.json")
    chain = config.chains[0]
    chain.sources = [source for source in chain.sources if source.kind != "flyer"]
    client = PoliteClient(
        FixtureTransport(),
        user_agent=f"PromoMapIngest/1.0 (+{config.user_agent_contact})",
    )
    report = run_chain(chain, config, client, dry_run=True, sink=None)
    print(json.dumps(report.to_dict(), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
