"""OpenStreetMap locations via Overpass, matched by brand:wikidata."""

from __future__ import annotations

import json
import urllib.parse
from typing import Any

from .client import PoliteClient
from .config import ChainConfig, SourceConfig
from .errors import IngestError
from .models import BoundingBox, Store
from .parse import category_for


_OVERPASS_FIELDS = ("node", "way", "relation")


def _escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def build_query(wikidata: str, bbox: BoundingBox) -> str:
    """Build an Overpass QL query with escaped values and south/west/north/east."""
    if not wikidata or not wikidata.startswith("Q") or not wikidata[1:].isdigit():
        raise IngestError("INGEST-400", "OSM source requires a valid brand:wikidata Q-id.")
    south, west, north, east = bbox.south, bbox.west, bbox.north, bbox.east
    query = (
        f'[out:json][timeout:25];({_OVERPASS_FIELDS}[brand:wikidata="{_escape(wikidata)}"]'
        f"({south},{west},{north},{east}););out center tags;"
    )
    return query


def fetch_stores(
    client: PoliteClient,
    chain: ChainConfig,
    source: SourceConfig,
    bbox: BoundingBox,
) -> list[Store]:
    """Fetch and normalize OSM stores, dropping anything outside the bbox."""
    wikidata = str(source.options.get("brand_wikidata") or chain.permission.get("brand_wikidata") or "")
    query = build_query(wikidata, bbox)
    response = client.post_json(source.url, {"data": query})
    try:
        payload = json.loads(response.text)
        elements = payload.get("elements") or []
    except (ValueError, AttributeError, TypeError) as error:
        raise IngestError("INGEST-502", "Overpass returned an invalid response.") from error

    stores: dict[tuple[str, int], Store] = {}
    for element in elements:
        if not isinstance(element, dict):
            continue
        kind = element.get("type")
        osm_id = element.get("id")
        if kind not in _OVERPASS_FIELDS or not isinstance(osm_id, int):
            continue
        tags = element.get("tags") or {}
        if not isinstance(tags, dict):
            continue
        name = str(tags.get("name") or "").strip()
        if not name:
            continue
        latitude = element.get("lat")
        longitude = element.get("lon")
        center = element.get("center") or {}
        if isinstance(center, dict):
            latitude = center.get("lat", latitude)
            longitude = center.get("lon", longitude)
        try:
            latitude, longitude = float(latitude), float(longitude)
        except (TypeError, ValueError):
            continue
        if not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
            continue
        if not bbox.contains(latitude, longitude):
            continue
        address_parts = (
            " ".join(str(tags.get(key) or "") for key in ("addr:housenumber", "addr:street")),
            str(tags.get("addr:city") or tags.get("addr:suburb") or ""),
            str(tags.get("addr:postcode") or ""),
        )
        address = ", ".join(part.strip() for part in address_parts if part.strip())
        key = (kind, osm_id)
        stores[key] = Store(
            name=name,
            latitude=latitude,
            longitude=longitude,
            source_key=f"osm:{kind}:{osm_id}",
            brand=str(tags.get("brand") or chain.brand),
            address=address or None,
            opening_hours=(
                {"openstreetmap": str(tags["opening_hours"])}
                if tags.get("opening_hours") else {}
            ),
            osm_type=kind,
            osm_id=osm_id,
            website_url=tags.get("website") or tags.get("contact:website"),
            category=source.options.get("category") or category_for(name) or chain.category,
        )
    if len(stores) > int(source.options.get("max_stores") or 500):
        raise IngestError("INGEST-413", "Too many OSM stores; narrow the configured bbox.")
    return list(stores.values())
