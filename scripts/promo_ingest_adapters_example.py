"""Example adapter for a chain that needs custom extraction.

Copy this file, register a unique adapter name, and reference it from the
chain's source config: {"kind": "adapter", "options": {"name": "acme"}}.
Adapters always receive the shared PoliteClient, so robots.txt, Crawl-delay,
the 3-second floor, Retry-After and the User-Agent policy still apply.
"""

from __future__ import annotations

import json

from promo_ingest.adapters import register
from promo_ingest.client import PoliteClient
from promo_ingest.config import ChainConfig, SourceConfig
from promo_ingest.models import Promotion, Store


def acme(client: PoliteClient, chain: ChainConfig, source: SourceConfig) -> tuple[list[Store], list[Promotion]]:
    response = client.get(source.url)
    if response is None:
        return [], []
    rows = json.loads(response.text).get("deals", [])
    promotions = [
        Promotion(
            title=str(row["name"]),
            product_name=str(row["name"]),
            promo_price=float(row["price"]),
            currency=chain.currency,
            source_url=source.url,
            source_type="website",
            confidence=0.9,
            source_key=f"acme:{row['id']}",
            store_key="",
            brand=chain.brand,
        )
        for row in rows
    ]
    return [], promotions


register("acme", acme)
