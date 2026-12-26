"""Embedded page JSON and public JSON endpoints mapped by dotted field paths."""

from __future__ import annotations

import json
from html.parser import HTMLParser
from typing import Any
from urllib.parse import urljoin, urlsplit

from .client import PoliteClient
from .config import ChainConfig, SourceConfig
from .errors import IngestError
from .models import Promotion, Store
from .parse import category_for, dotted_path, parse_date


class _ScriptParser(HTMLParser):
    def __init__(self, script_ids: set[str]) -> None:
        super().__init__(convert_charrefs=True)
        self.script_ids = {item.lower() for item in script_ids}
        self._active = False
        self._buffer: list[str] = []
        self.documents: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag.lower() != "script":
            return
        attrs_dict = {key.lower(): value for key, value in attrs}
        identifier = str(attrs_dict.get("id") or attrs_dict.get("data-id") or "").lower()
        json_type = "json" in str(attrs_dict.get("type") or "").lower()
        if identifier in self.script_ids or json_type:
            self._active = True
            self._buffer = []

    def handle_data(self, data: str) -> None:
        if self._active:
            self._buffer.append(data)

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "script" and self._active:
            self.documents.append("".join(self._buffer))
            self._active = False


def _number(value: Any, divisor: float) -> float | None:
    if value in (None, ""):
        return None
    try:
        return float(value) / divisor
    except (TypeError, ValueError, ZeroDivisionError) as error:
        raise IngestError("INGEST-400", f"Invalid mapped number: {value!r}") from error


def parse_mapped(
    document: Any,
    *,
    mapping: dict[str, Any],
    chain: ChainConfig,
    source_url: str,
    source_key: str,
) -> tuple[list[Store], list[Promotion]]:
    """Map a JSON document to stores/promotions using configured dotted paths."""
    stores: list[Store] = []
    promotions: list[Promotion] = []
    rows_path = str(mapping.get("items_path") or "")
    rows = dotted_path(document, rows_path) if rows_path else document
    if isinstance(rows, dict):
        rows = [rows]
    if not isinstance(rows, list):
        return [], []

    divisor = float(mapping.get("price_divisor") or 1)
    for index, row in enumerate(rows):
        if not isinstance(row, dict):
            continue
        name = dotted_path(row, str(mapping.get("name_path") or "name"))
        price = _number(dotted_path(row, str(mapping.get("price_path") or "price")), divisor)
        if not name or price is None:
            continue
        regular = _number(
            dotted_path(row, str(mapping.get("regular_price_path") or "")), divisor
        )
        latitude = dotted_path(row, str(mapping.get("latitude_path") or ""))
        longitude = dotted_path(row, str(mapping.get("longitude_path") or ""))
        row_scope = str(
            dotted_path(row, str(mapping.get("scope_path") or ""))
            or mapping.get("scope")
            or chain.scope
            or "store"
        )
        row_channel = str(
            dotted_path(row, str(mapping.get("channel_path") or ""))
            or mapping.get("channel")
            or (
                chain.channel_name
                if chain.channel_name in {"in_store", "online", "both"}
                else "in_store"
            )
        )
        store_key = f"{source_key}:store:{index}" if (latitude is not None and longitude is not None) or row_scope == "store" else ""
        if latitude is not None and longitude is not None:
            try:
                stores.append(
                    Store(
                        name=str(name),
                        latitude=float(latitude),
                        longitude=float(longitude),
                        source_key=store_key,
                        brand=str(
                            dotted_path(row, str(mapping.get("brand_path") or "")) or chain.brand
                        ),
                        address=dotted_path(row, str(mapping.get("address_path") or "")),
                        category=chain.category,
                    )
                )
            except (TypeError, ValueError):
                pass
        try:
            valid_from = parse_date(dotted_path(row, str(mapping.get("valid_from_path") or "")))
            valid_to = parse_date(dotted_path(row, str(mapping.get("valid_to_path") or "")))
        except ValueError:
            continue
        url = dotted_path(row, str(mapping.get("url_path") or "")) or source_url
        raw_image = (
            dotted_path(row, str(mapping.get("image_url_path") or mapping.get("image_path") or ""))
            or dotted_path(row, "image_url")
            or dotted_path(row, "image")
            or dotted_path(row, "imageUrl")
            or dotted_path(row, "thumbnail")
        )
        image_url = urljoin(source_url, str(raw_image).strip()) if raw_image else None
        if image_url and urlsplit(image_url).scheme != "https":
            image_url = None
        promotions.append(
            Promotion(
                title=str(name),
                product_name=str(name),
                promo_price=price,
                regular_price=regular,
                currency=chain.currency,
                source_url=urljoin(source_url, str(url)),
                source_type="website",
                confidence=float(mapping.get("confidence") or 0.9),
                source_key=f"{source_key}:{index}:{price}",
                store_key=store_key,
                brand=str(dotted_path(row, str(mapping.get("brand_path") or "")) or chain.brand),
                description=dotted_path(row, str(mapping.get("description_path") or "")),
                valid_from=valid_from,
                valid_to=valid_to,
                image_url=image_url,
                category=category_for(str(name)) or chain.category,
                scope=row_scope,
                channel=row_channel,
            )
        )
    return stores, promotions


def fetch_mapped(
    client: PoliteClient, chain: ChainConfig, source: SourceConfig
) -> tuple[list[Store], list[Promotion]]:
    response = client.get(source.url)
    if response is None:
        return [], []
    mapping = dict(source.options.get("mapping") or {})
    results: tuple[list[Store], list[Promotion]] = ([], [])
    documents: list[Any] = []
    if source.kind == "embedded_json":
        parser = _ScriptParser({"__NEXT_DATA__", "__NUXT__", "__INITIAL_STATE__"})
        parser.feed(response.text)
        for raw in parser.documents:
            try:
                documents.append(json.loads(raw))
            except json.JSONDecodeError:
                continue
    else:
        try:
            documents.append(json.loads(response.text))
        except json.JSONDecodeError as error:
            raise IngestError("INGEST-502", "Source did not return valid JSON.") from error
    for document in documents:
        stores, promotions = parse_mapped(
            document,
            mapping=mapping,
            chain=chain,
            source_url=response.url,
            source_key=source.key,
        )
        results[0].extend(stores)
        results[1].extend(promotions)
    return results
