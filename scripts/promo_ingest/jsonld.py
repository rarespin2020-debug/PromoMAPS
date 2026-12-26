"""JSON-LD Store/LocalBusiness and Product offer parsing."""

from __future__ import annotations

import html as html_lib
import json
import re
from html.parser import HTMLParser
from typing import Any
from urllib.parse import urljoin, urlsplit

from .client import PoliteClient
from .config import ChainConfig, SourceConfig
from .errors import IngestError
from .models import Promotion, Store
from .parse import category_for, parse_date, parse_price


class _JsonLdParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._active = False
        self._buffer: list[str] = []
        self.documents: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag.lower() == "script" and (dict(attrs).get("type") or "").lower() == "application/ld+json":
            self._active = True
            self._buffer = []

    def handle_data(self, data: str) -> None:
        if self._active:
            self._buffer.append(data)

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "script" and self._active:
            self.documents.append("".join(self._buffer))
            self._active = False


def extract_jsonld(html: str) -> list[Any]:
    parser = _JsonLdParser()
    parser.feed(html)
    documents: list[Any] = []
    for raw in parser.documents:
        try:
            documents.append(json.loads(raw))
        except json.JSONDecodeError:
            continue
    return documents


def _walk(node: Any) -> list[dict[str, Any]]:
    if isinstance(node, list):
        return [item for child in node for item in _walk(child)]
    if not isinstance(node, dict):
        return []
    found = [node]
    for key in ("@graph", "mainEntity", "itemListElement", "hasOfferCatalog", "itemList"):
        if key in node:
            found.extend(_walk(node[key]))
    return found


def _types(node: dict[str, Any]) -> set[str]:
    value = node.get("@type") or node.get("type") or []
    values = [value] if isinstance(value, str) else value
    return {str(item).lower() for item in values if isinstance(item, (str, int, float))}


def _first(node: dict[str, Any], *keys: str) -> Any:
    for key in keys:
        if key in node and node[key] not in (None, ""):
            return node[key]
    return None


def _extract_image_url(value: Any, source_url: str, fallback_image_url: str | None = None) -> str | None:
    candidate: str | None = None
    if isinstance(value, str):
        candidate = value
    elif isinstance(value, list):
        for item in value:
            candidate = _extract_image_url(item, source_url)
            if candidate:
                return candidate
    elif isinstance(value, dict):
        raw = value.get("url") or value.get("contentUrl")
        if isinstance(raw, str):
            candidate = raw
    resolved = urljoin(source_url, candidate.strip()) if candidate and candidate.strip() else fallback_image_url
    if resolved and urlsplit(resolved).scheme == "https":
        return resolved
    return None


def extract_page_image_url(html: str, page_url: str) -> str | None:
    """Extract og:image / twitter:image or primary catalog image from a source HTML page."""
    unescaped = html_lib.unescape(html)
    meta = re.search(
        r'<meta[^>]+(?:property|name)=["\'](?:og:image|twitter:image)["\'][^>]+content=["\']([^"\']+)["\']',
        unescaped,
        re.IGNORECASE,
    )
    if meta:
        candidate = urljoin(page_url, meta.group(1).strip())
        if urlsplit(candidate).scheme == "https":
            return candidate
    return None


def parse_jsonld(
    documents: list[Any],
    *,
    chain: ChainConfig,
    source_url: str,
    fallback_image_url: str | None = None,
) -> tuple[list[Store], list[Promotion]]:
    """Parse stores and product promotions, counting only real price drops."""
    nodes = [node for document in documents for node in _walk(document)]
    stores: list[Store] = []
    promotions: list[Promotion] = []

    for node in nodes:
        types = _types(node)
        if types & {
            "store", "localbusiness", "grocerystore", "supermarket", "pharmacy"
        }:
            geo = node.get("geo") or {}
            if not isinstance(geo, dict):
                geo = {}
            try:
                latitude = float(_first(geo, "latitude", "lat"))
                longitude = float(_first(geo, "longitude", "lon", "lng"))
            except (TypeError, ValueError):
                continue
            address = node.get("address") or {}
            address_text = ""
            if isinstance(address, dict):
                address_text = ", ".join(
                    str(part).strip()
                    for part in (
                        _first(address, "streetAddress"),
                        _first(address, "addressLocality"),
                        _first(address, "postalCode"),
                    )
                    if part
                )
            elif isinstance(address, str):
                address_text = address
            stores.append(
                Store(
                    name=str(_first(node, "name") or chain.name),
                    latitude=latitude,
                    longitude=longitude,
                    source_key=f"jsonld:{_first(node, '@id') or len(stores)}",
                    brand=str(_first(node, "brand") or chain.brand),
                    address=address_text or None,
                    opening_hours=(
                        {"schema": str(node["openingHours"])}
                        if node.get("openingHours") else {}
                    ),
                    website_url=node.get("url"),
                    category=chain.category,
                )
            )

    product_nodes = [node for node in nodes if "product" in _types(node)]
    # Only use a page-level og:image fallback on single-product pages; on multi-product
    # listings, substituting one page image for items missing an image shows the wrong product.
    effective_fallback = fallback_image_url if len(product_nodes) == 1 else None

    for node in product_nodes:
        offers = node.get("offers") or []
        if isinstance(offers, dict):
            offers = [offers]
        for offer in offers:
            if not isinstance(offer, dict):
                continue
            try:
                price, currency = parse_price(
                    _first(offer, "price", "lowPrice"),
                    default_currency=chain.currency,
                )
            except ValueError:
                continue
            regular_raw = _first(offer, "ListPrice", "listPrice")
            if regular_raw is None:
                continue
            try:
                regular_price, _ = parse_price(regular_raw, default_currency=currency)
            except ValueError:
                continue
            if regular_price <= price:
                continue
            url = _first(node, "url") or _first(offer, "url") or source_url
            try:
                valid_from = parse_date(_first(offer, "validFrom"))
                valid_to = parse_date(_first(offer, "priceValidUntil") or _first(offer, "validThrough"))
            except ValueError:
                valid_from, valid_to = None, None
            promotions.append(
                Promotion(
                    title=str(_first(node, "name") or "Product offer"),
                    product_name=str(_first(node, "name") or "Product"),
                    promo_price=price,
                    regular_price=regular_price,
                    currency=currency,
                    source_url=urljoin(source_url, str(url)),
                    source_type="website",
                    confidence=0.95,
                    source_key=f"jsonld:{_first(node, '@id') or len(promotions)}:{price}",
                    store_key=f"jsonld:{len(stores) - 1}" if stores else "",
                    brand=(
                        str(_first(node.get("brand") or {}, "name") or chain.brand)
                        if isinstance(node.get("brand"), dict)
                        else str(_first(node, "brand") or chain.brand)
                    ),
                    description=node.get("description"),
                    valid_from=valid_from,
                    valid_to=valid_to,
                    image_url=_extract_image_url(
                        _first(node, "image") or _first(offer, "image"),
                        source_url,
                        fallback_image_url=effective_fallback,
                    ),
                    category=category_for(str(_first(node, "name") or "")) or chain.category,
                    scope=chain.scope if not stores else "store",
                    channel=(
                        chain.channel_name
                        if chain.channel_name in {"in_store", "online", "both"}
                        else "in_store"
                    ),
                )
            )
    return stores, promotions


def fetch_jsonld(
    client: PoliteClient, chain: ChainConfig, source: SourceConfig
) -> tuple[list[Store], list[Promotion]]:
    response = client.get(source.url, accept="text/html, application/ld+json;q=0.9")
    if response is None:
        return [], []
    return parse_jsonld(
        extract_jsonld(response.text),
        chain=chain,
        source_url=response.url,
        fallback_image_url=extract_page_image_url(response.text, response.url),
    )
