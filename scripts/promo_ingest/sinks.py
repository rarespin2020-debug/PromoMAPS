"""Supabase REST sink. All writes go through guarded database functions."""

from __future__ import annotations

import json
import os
import urllib.parse
from typing import Any

from .client import PoliteClient
from .config import ChainConfig
from .errors import IngestError
from .models import Promotion, Store
from .validate import to_row


class SupabaseSink:
    def __init__(self, client: PoliteClient, base_url: str | None = None) -> None:
        self.client = client
        self.base_url = (base_url or os.environ.get("SUPABASE_URL", "")).strip().rstrip("/")
        if not self.base_url:
            raise IngestError("INGEST-400", "Set SUPABASE_URL to write ingested data.")

    def _url(self, path: str) -> str:
        return f"{self.base_url}/rest/v1/{path}"

    def _post(self, path: str, payload: dict[str, Any], *, prefer: str | None = None):
        headers = self._headers()
        if prefer:
            headers["Prefer"] = prefer
        self.client.rest_headers = headers
        return self.client.post_json(self._url(path), payload, trusted=True)

    def _headers(self) -> dict[str, str]:
        key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "").strip()
        if not key:
            raise IngestError("INGEST-400", "Set SUPABASE_SERVICE_ROLE_KEY to write data.")
        return {"apikey": key, "Authorization": f"Bearer {key}"}

    def upsert_stores(self, chain: ChainConfig, stores: list[Store]) -> int:
        if not stores:
            return 0
        payload = [
            {
                "chain_id": chain.chain_id,
                "name": store.name,
                "source_key": store.source_key,
                "address": store.address,
                "location": (
                    f"SRID=4326;POINT({store.longitude} {store.latitude})"
                    if store.latitude and store.longitude
                    else None
                ),
                "opening_hours": store.opening_hours,
                "category": store.category,
                "website_url": store.website_url,
                "osm_type": store.osm_type,
                "osm_id": store.osm_id,
                "location_source": "OpenStreetMap" if store.osm_type else "retailer",
                "source_attribution": (
                    "© OpenStreetMap contributors · ODbL" if store.osm_type else None
                ),
                "source_updated_at": "now()",
            }
            for store in stores
        ]
        response = self._post("rpc/upsert_ingested_stores", {
            "p_chain_id": chain.chain_id,
            "p_stores": payload,
        })
        try:
            parsed = json.loads(response.text)
            if isinstance(parsed, dict):
                return int(parsed.get("written", len(stores)))
            return int(parsed)
        except (ValueError, TypeError):
            return len(stores)

    def lookup_store_ids(
        self, chain: ChainConfig, source_keys: list[str]
    ) -> dict[str, str]:
        if not source_keys:
            return {}
        response = self._post(
            "rpc/ingested_store_ids",
            {"p_chain_id": chain.chain_id, "p_source_keys": source_keys},
        )
        try:
            return {
                str(row["source_key"]): str(row["id"])
                for row in json.loads(response.text)
            }
        except (ValueError, TypeError, KeyError) as error:
            raise IngestError("INGEST-502", "Invalid store lookup response.") from error

    def upsert_promotions(
        self,
        chain: ChainConfig,
        promotions: list[Promotion],
        store_ids: dict[str, str],
        *,
        run_id: str | None = None,
    ) -> dict[str, int]:
        rows = []
        for promotion in promotions:
            store_id = store_ids.get(promotion.store_key) if promotion.store_key else None
            if promotion.scope == "store" and not store_id:
                continue
            status, reasons = promotion.status, promotion.reasons
            rows.append(to_row(promotion, status=status, store_id=store_id, reasons=reasons))
        if not rows:
            return {}
        result: dict[str, int] = {}
        for start in range(0, len(rows), 200):
            batch = rows[start : start + 200]
            rpc_payload: dict[str, Any] = {
                "p_chain_id": chain.chain_id,
                "p_rows": batch,
            }
            if run_id:
                rpc_payload["p_run_id"] = run_id
            response = self._post("rpc/upsert_ingested_promotions", rpc_payload)
            try:
                payload = json.loads(response.text)
            except ValueError as error:
                raise IngestError("INGEST-502", "Invalid upsert response.") from error
            for key, value in payload.items():
                if isinstance(value, int):
                    result[key] = result.get(key, 0) + value
        return result

    def expire_stale(self) -> int:
        response = self._post("rpc/expire_stale_ingested_promotions", {})
        try:
            return int(json.loads(response.text))
        except (ValueError, TypeError):
            return 0

    def auto_actualise(self, max_age_days: int = 7) -> dict[str, Any]:
        """Expire promotions past valid_to or older than max_age_days and reject fake sales."""
        response = self._post(
            "rpc/auto_actualise_promotions",
            {"p_max_age_days": max(1, int(max_age_days))},
        )
        try:
            payload = json.loads(response.text)
            return payload if isinstance(payload, dict) else {"result": payload}
        except ValueError as error:
            raise IngestError("INGEST-502", "Invalid auto_actualise response.") from error

    def takedown_chain(self, chain_id: str, reason: str = "chain_requested_takedown") -> dict[str, Any]:
        """Disable a chain and immediately expire its promotions."""
        response = self._post(
            "rpc/takedown_chain",
            {"p_chain_id": chain_id, "p_reason": reason},
        )
        try:
            payload = json.loads(response.text)
            return payload if isinstance(payload, dict) else {"result": payload}
        except ValueError:
            return {}

    def rollback_run(
        self, run_id: str, reason: str = "manual_rollback"
    ) -> dict[str, Any]:
        """Hide and expire every promotion inserted or updated by an ingestion run."""
        response = self._post(
            "rpc/rollback_ingestion_run",
            {"p_run_id": run_id, "p_reason": reason},
        )
        try:
            payload = json.loads(response.text)
            return payload if isinstance(payload, dict) else {"result": payload}
        except ValueError:
            return {}

    def top_demand_areas(self, limit: int = 10) -> list[dict[str, Any]]:
        """Return uncovered demand cells ordered by shopper interest."""
        response = self._post("rpc/top_demand_areas", {"p_limit": max(1, int(limit))})
        try:
            payload = json.loads(response.text)
        except ValueError as error:
            raise IngestError("INGEST-502", "Invalid demand areas response.") from error
        if not isinstance(payload, list):
            raise IngestError("INGEST-502", "Invalid demand areas response.")
        return [item for item in payload if isinstance(item, dict)]

    def record_run(
        self,
        chain_slug: str,
        status: str,
        report: dict[str, Any],
        *,
        run_id: str | None = None,
    ) -> None:
        """Persist the per-chain run report for auditability."""
        from datetime import datetime, timezone

        body: dict[str, Any] = {
            "chain_slug": chain_slug,
            "status": status,
            "completed_at": (
                None if status == "running" else datetime.now(timezone.utc).isoformat()
            ),
            "report": report,
        }
        if run_id:
            body["id"] = run_id
            self._post(
                "ingestion_runs?on_conflict=id",
                body,
                prefer="resolution=merge-duplicates",
            )
            return
        self._post("ingestion_runs", body)
