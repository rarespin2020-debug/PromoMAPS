"""Import a bounded OSM store directory and configured official offer pages."""

from __future__ import annotations

import argparse
import html
import ipaddress
import json
import os
import re
import socket
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import date, datetime, timezone
from html.parser import HTMLParser
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_CONFIG = ROOT / "store_catalog_config.json"
OVERPASS_URL = "https://overpass-api.de/api/interpreter"
MAX_OVERPASS_BYTES = 12_000_000
MAX_PAGE_BYTES = 1_500_000
MAX_STORES = 500
MAX_OFFERS_PER_SOURCE = 50
MAX_ATTEMPTS = 3
USER_AGENT = "PromoMapStoreImporter/1.0"
ALLOWED_SHOPS = {
    "supermarket": "groceries",
    "convenience": "groceries",
    "greengrocer": "groceries",
    "bakery": "groceries",
    "butcher": "groceries",
    "chemist": "pharmacy",
    "pharmacy": "pharmacy",
    "electronics": "electronics",
    "computer": "electronics",
    "mobile_phone": "electronics",
    "doityourself": "home_diy",
    "hardware": "home_diy",
    "furniture": "home_diy",
    "clothes": "clothing",
    "shoes": "clothing",
    "department_store": "other",
    "variety_store": "other",
}
CATEGORY_BY_PRODUCT = (
    (re.compile(r"\b(pharmacy|medicine|vitamin|health)\b", re.I), "pharmacy"),
    (re.compile(r"\b(phone|laptop|computer|electronics)\b", re.I), "electronics"),
    (re.compile(r"\b(home|diy|tool|paint|furniture)\b", re.I), "home_diy"),
    (re.compile(r"\b(clothing|shirt|shoe|fashion)\b", re.I), "clothing"),
    (re.compile(r"\b(food|grocery|coffee|tea|milk|bread|fruit|vegetable)\b", re.I), "groceries"),
)
SALE_EVIDENCE = re.compile(
    r"\b(sale|offer|discount|deal|save|reduced|was|now|special|promotion)\b",
    re.I,
)


class ImportErrorCode(RuntimeError):
    """A bounded importer failure with a stable user-facing error code."""

    def __init__(
        self, code: str, message: str, *, retryable: bool = False
    ) -> None:
        super().__init__(f"[{code}] {message}")
        self.code = code
        self.retryable = retryable


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, response, code, message, headers, new_url):
        del request, response, code, message, headers, new_url
        return None


def _validate_https_url(url: str) -> urllib.parse.SplitResult:
    parsed = urllib.parse.urlsplit(url)
    if (
        parsed.scheme != "https"
        or not parsed.hostname
        or parsed.username is not None
        or parsed.password is not None
        or len(url) > 2048
    ):
        raise ImportErrorCode("CATALOG-400", "Configured source must be an HTTPS URL.")
    try:
        port = parsed.port
    except ValueError as error:
        raise ImportErrorCode("CATALOG-400", "Configured source URL is invalid.") from error
    if port not in (None, 443):
        raise ImportErrorCode("CATALOG-400", "Configured source uses an unsupported port.")
    return parsed


def _request_user_agent() -> str:
    contact = os.environ.get("PROMOMAP_IMPORT_CONTACT", "").strip()
    if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", contact):
        raise ImportErrorCode(
            "CATALOG-400",
            "Set PROMOMAP_IMPORT_CONTACT to the operator's contact email.",
        )
    return f"{USER_AGENT} (+mailto:{contact})"


def _fetch(
    url: str,
    *,
    data: bytes | None = None,
    headers: dict[str, str] | None = None,
    max_bytes: int,
    timeout: float = 25.0,
) -> bytes:
    parsed = _validate_https_url(url)
    try:
        addresses = socket.getaddrinfo(parsed.hostname, 443, type=socket.SOCK_STREAM)
    except OSError as error:
        raise ImportErrorCode("CATALOG-502", f"Source host lookup failed: {error}") from error
    resolved = {entry[4][0].split("%", 1)[0] for entry in addresses}
    if not resolved or any(not ipaddress.ip_address(address).is_global for address in resolved):
        raise ImportErrorCode(
            "CATALOG-400", "External import sources must resolve only to public IP addresses."
        )
    request_headers = {
        "User-Agent": _request_user_agent(),
        "Accept": "application/json, text/html;q=0.9, */*;q=0.5",
    }
    request_headers.update(headers or {})
    request = urllib.request.Request(url, data=data, headers=request_headers)
    opener = urllib.request.build_opener(_NoRedirect)
    try:
        with opener.open(request, timeout=timeout) as response:
            if response.status != 200:
                raise ImportErrorCode(
                    "CATALOG-502", f"Source returned HTTP {response.status}."
                )
            content_length = response.headers.get("Content-Length")
            if content_length and int(content_length) > max_bytes:
                raise ImportErrorCode("CATALOG-413", "Source response is too large.")
            body = response.read(max_bytes + 1)
            if len(body) > max_bytes:
                raise ImportErrorCode("CATALOG-413", "Source response is too large.")
            return body
    except urllib.error.HTTPError as error:
        raise ImportErrorCode(
            "CATALOG-502",
            f"Source returned HTTP {error.code}.",
            retryable=error.code == 429 or error.code >= 500,
        ) from error
    except (OSError, TimeoutError, ssl.SSLError) as error:
        raise ImportErrorCode(
            "CATALOG-502", f"Source request failed: {error}", retryable=True
        ) from error


def _fetch_with_retries(
    url: str,
    *,
    data: bytes | None = None,
    headers: dict[str, str] | None = None,
    max_bytes: int,
    timeout: float = 25.0,
    sleeper=time.sleep,
) -> tuple[bytes, int]:
    for attempt in range(1, MAX_ATTEMPTS + 1):
        try:
            return (
                _fetch(
                    url,
                    data=data,
                    headers=headers,
                    max_bytes=max_bytes,
                    timeout=timeout,
                ),
                attempt,
            )
        except ImportErrorCode as error:
            if not error.retryable or attempt == MAX_ATTEMPTS:
                error.attempts = attempt
                raise
            sleeper(min(2 ** (attempt - 1), 8))
    raise AssertionError("unreachable retry loop")


def _overpass_query(bbox: dict[str, Any]) -> str:
    south, west, north, east = (
        float(bbox[key]) for key in ("south", "west", "north", "east")
    )
    if (
        not (-90 <= south < north <= 90)
        or not (-180 <= west < east <= 180)
        or (north - south) * (east - west) > 0.1
    ):
        raise ImportErrorCode(
            "CATALOG-400",
            "Store import bounds are invalid or exceed 0.1 square degrees.",
        )
    shop_values = "|".join(sorted(ALLOWED_SHOPS))
    return (
        f'[out:json][timeout:25];(node["shop"~"^({shop_values})$"]'
        f"({south},{west},{north},{east});"
        f'way["shop"~"^({shop_values})$"]'
        f"({south},{west},{north},{east});"
        f'relation["shop"~"^({shop_values})$"]'
        f"({south},{west},{north},{east}););out center tags;"
    )


def _website(tags: dict[str, Any]) -> str | None:
    candidate = str(
        tags.get("website") or tags.get("contact:website") or ""
    ).strip()
    if not candidate:
        return None
    try:
        return _validate_https_url(candidate).geturl()
    except ImportErrorCode:
        return None


def _address(tags: dict[str, Any]) -> str | None:
    parts = [
        " ".join(
            part for part in (tags.get("addr:housenumber"), tags.get("addr:street"))
            if part
        ),
        tags.get("addr:suburb") or tags.get("addr:city"),
        tags.get("addr:postcode"),
    ]
    value = ", ".join(str(part).strip() for part in parts if part)
    return value[:500] or None


def normalize_osm_stores(elements: list[dict[str, Any]]) -> list[dict[str, Any]]:
    stores: dict[tuple[str, int], dict[str, Any]] = {}
    for element in elements:
        tags = element.get("tags")
        if not isinstance(tags, dict) or not str(tags.get("name", "")).strip():
            continue
        shop = tags.get("shop")
        category = ALLOWED_SHOPS.get(shop)
        if category is None:
            continue
        osm_type = element.get("type")
        osm_id = element.get("id")
        if osm_type not in {"node", "way", "relation"} or not isinstance(osm_id, int):
            continue
        latitude = element.get("lat")
        longitude = element.get("lon")
        if isinstance(element.get("center"), dict):
            latitude = element["center"].get("lat", latitude)
            longitude = element["center"].get("lon", longitude)
        try:
            latitude = float(latitude)
            longitude = float(longitude)
        except (TypeError, ValueError):
            continue
        if not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
            continue
        stores[(osm_type, osm_id)] = {
            "osm_type": osm_type,
            "osm_id": osm_id,
            "name": str(tags["name"]).strip()[:200],
            "brand": str(tags.get("brand", "")).strip()[:200] or None,
            "category": category,
            "latitude": latitude,
            "longitude": longitude,
            "address": _address(tags),
            "website_url": _website(tags),
            "opening_hours": str(tags.get("opening_hours", ""))[:500] or None,
        }
    if len(stores) > MAX_STORES:
        raise ImportErrorCode(
            "CATALOG-413",
            f"OpenStreetMap returned over {MAX_STORES} stores; narrow the configured bounds.",
        )
    return list(stores.values())


class _JsonLdParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._in_json_ld = False
        self._current: list[str] = []
        self.documents: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if (
            tag.lower() == "script"
            and (dict(attrs).get("type") or "").lower() == "application/ld+json"
        ):
            self._in_json_ld = True
            self._current = []

    def handle_data(self, data: str) -> None:
        if self._in_json_ld:
            self._current.append(data)

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "script" and self._in_json_ld:
            self.documents.append("".join(self._current))
            self._in_json_ld = False


def _jsonld_products(document: Any) -> list[dict[str, Any]]:
    if isinstance(document, list):
        return [item for value in document for item in _jsonld_products(value)]
    if not isinstance(document, dict):
        return []
    products: list[dict[str, Any]] = []
    graph = document.get("@graph")
    if isinstance(graph, list):
        products.extend(_jsonld_products(graph))
    kind = document.get("@type", [])
    kinds = {kind.lower()} if isinstance(kind, str) else {
        str(value).lower() for value in kind
    } if isinstance(kind, list) else set()
    if "product" in kinds:
        products.append(document)
    return products


def _scalar(value: Any) -> str | None:
    if isinstance(value, str):
        cleaned = html.unescape(value).strip()
        return cleaned[:4000] if cleaned else None
    if isinstance(value, (int, float)):
        return str(value)
    return None


def parse_offers(
    page_html: str,
    *,
    page_url: str,
    currency: str,
    default_category: str,
) -> list[dict[str, Any]]:
    parser = _JsonLdParser()
    parser.feed(page_html)
    results: dict[tuple[str, str], dict[str, Any]] = {}
    host = _validate_https_url(page_url).hostname
    for text in parser.documents:
        try:
            document = json.loads(text)
        except json.JSONDecodeError:
            continue
        for product in _jsonld_products(document):
            offer_value = product.get("offers")
            offers = offer_value if isinstance(offer_value, list) else [offer_value]
            for offer in offers:
                if not isinstance(offer, dict):
                    continue
                price = _scalar(offer.get("price"))
                product_name = _scalar(product.get("name"))
                if not product_name or not price:
                    continue
                try:
                    price_number = float(price)
                except ValueError:
                    continue
                if not (0 <= price_number <= 1_000_000):
                    continue
                offer_url = offer.get("url") or product.get("url") or page_url
                source_url = urllib.parse.urljoin(page_url, str(offer_url))
                try:
                    source = _validate_https_url(source_url)
                except ImportErrorCode:
                    continue
                if source.hostname != host:
                    continue
                high_price = _scalar(offer.get("highPrice"))
                regular_price = None
                if high_price:
                    try:
                        high = float(high_price)
                        if high > price_number:
                            regular_price = round(high, 2)
                    except ValueError:
                        pass
                valid_to = _scalar(offer.get("priceValidUntil"))
                if valid_to:
                    try:
                        valid_to = date.fromisoformat(valid_to[:10]).isoformat()
                    except ValueError:
                        valid_to = None
                if valid_to and valid_to < date.today().isoformat():
                    continue
                description = _scalar(product.get("description"))
                if (
                    regular_price is None
                    and valid_to is None
                    and not SALE_EVIDENCE.search(
                        f"{product_name} {description or ''}"
                    )
                ):
                    continue
                brand_value = product.get("brand")
                if isinstance(brand_value, dict):
                    brand_value = brand_value.get("name")
                title = product_name[:300]
                category_hint = _scalar(product.get("category")) or ""
                category = next(
                    (
                        result
                        for pattern, result in CATEGORY_BY_PRODUCT
                        if pattern.search(f"{product_name} {category_hint}")
                    ),
                    default_category,
                )
                discount_pct = (
                    round((regular_price - price_number) / regular_price * 100, 2)
                    if regular_price
                    else None
                )
                key = (source_url, product_name.casefold())
                results[key] = {
                    "title": title,
                    "product_name": product_name[:300],
                    "brand": _scalar(brand_value),
                    "description": description,
                    "category": category,
                    "promo_price": round(price_number, 2),
                    "regular_price": regular_price,
                    "currency": currency,
                    "discount_pct": discount_pct,
                    "valid_from": None,
                    "valid_to": valid_to,
                    "source_url": source_url,
                }
    return list(results.values())[:MAX_OFFERS_PER_SOURCE]


class SupabaseRest:
    def __init__(self, url: str, service_key: str) -> None:
        self.url = url.rstrip("/")
        self.service_key = service_key
        parsed = urllib.parse.urlsplit(self.url)
        if (
            parsed.scheme not in {"https", "http"}
            or not parsed.hostname
            or parsed.username is not None
            or parsed.password is not None
        ):
            raise ImportErrorCode("CATALOG-400", "SUPABASE_URL is invalid.")
        if parsed.scheme != "https" and not self._private_host(parsed.hostname):
            raise ImportErrorCode(
                "CATALOG-400", "Insecure Supabase URLs are only allowed for local testing."
            )

    @staticmethod
    def _private_host(hostname: str) -> bool:
        if hostname == "localhost":
            return True
        try:
            return ipaddress.ip_address(hostname).is_private
        except ValueError:
            return hostname.endswith(".local")

    def request(
        self, method: str, path: str, payload: Any = None, *, prefer: str | None = None
    ) -> Any:
        url = f"{self.url}/rest/v1/{path.lstrip('/')}"
        headers = {
            "apikey": self.service_key,
            "Authorization": f"Bearer {self.service_key}",
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        }
        if payload is not None:
            headers["Content-Type"] = "application/json"
        if prefer:
            headers["Prefer"] = prefer
        data = json.dumps(payload).encode() if payload is not None else None
        request = urllib.request.Request(url, data=data, headers=headers, method=method)
        opener = urllib.request.build_opener(_NoRedirect)
        try:
            with opener.open(request, timeout=25) as response:
                body = response.read(10_000_001)
                if len(body) > 10_000_000:
                    raise ImportErrorCode("CATALOG-413", "Supabase response is too large.")
                return json.loads(body) if body else None
        except urllib.error.HTTPError as error:
            detail = error.read(2048).decode("utf-8", "replace")
            raise ImportErrorCode(
                "CATALOG-502",
                f"Supabase request failed ({error.code}): {detail}",
            ) from error
        except (OSError, TimeoutError) as error:
            raise ImportErrorCode("CATALOG-502", f"Supabase request failed: {error}") from error


def _prepare_offer_source(
    rest: SupabaseRest, source_config: dict[str, Any]
) -> tuple[str, str, str]:
    chain_name = str(source_config.get("chain", "")).strip()
    website_url = str(source_config.get("website_url", "")).strip()
    page_url = str(source_config.get("page_url", "")).strip()
    if not source_config.get("verified"):
        raise ImportErrorCode(
            "CATALOG-403",
            f"Offer source for {chain_name or 'unknown chain'} is not marked verified.",
        )
    official = _validate_https_url(website_url)
    page = _validate_https_url(page_url)
    if official.hostname != page.hostname or not chain_name:
        raise ImportErrorCode(
            "CATALOG-400",
            "Offer pages must use the exact configured official website host.",
        )
    chain_rows = rest.request(
        "GET",
        "chains?select=id,name,website_url&name=ilike."
        + urllib.parse.quote(chain_name, safe=""),
    )
    if not isinstance(chain_rows, list) or not chain_rows:
        raise ImportErrorCode(
            "CATALOG-404",
            f"Chain {chain_name!r} is not in the store catalog; import its store first.",
        )
    chain = chain_rows[0]
    chain_id = chain["id"]
    store_id = None
    store_identity = source_config.get("store_osm")
    if store_identity:
        stores = rest.request(
            "GET",
            "stores?select=id&osm_type=eq."
            + urllib.parse.quote(str(store_identity["type"]), safe="")
            + "&osm_id=eq."
            + urllib.parse.quote(str(store_identity["id"]), safe=""),
        )
        if not isinstance(stores, list) or not stores:
            raise ImportErrorCode(
                "CATALOG-404",
                f"Configured OSM store {store_identity!r} was not imported.",
            )
        store_id = stores[0]["id"]
    existing = rest.request(
        "GET",
        "retailer_offer_sources?select=id&page_url=eq."
        + urllib.parse.quote(page_url, safe=""),
    )
    source_id = existing[0]["id"] if existing else None
    row = {
        "chain_id": chain_id,
        "store_id": store_id,
        "website_url": website_url,
        "page_url": page_url,
        "website_verified_at": datetime.now(timezone.utc).isoformat(),
        "enabled": True,
    }
    rest.request(
        "PATCH",
        "chains?id=eq."
        + urllib.parse.quote(chain_id, safe=""),
        {
            "website_url": website_url,
            "website_verified_at": row["website_verified_at"],
        },
    )
    if store_id:
        rest.request(
            "PATCH",
            "stores?id=eq." + urllib.parse.quote(store_id, safe=""),
            {
                "website_url": website_url,
                "website_verified_at": row["website_verified_at"],
            },
        )
    if source_id:
        rest.request(
            "PATCH",
            "retailer_offer_sources?id=eq."
            + urllib.parse.quote(source_id, safe=""),
            row,
        )
    else:
        created = rest.request(
            "POST",
            "retailer_offer_sources",
            row,
            prefer="return=representation",
        )
        source_id = created[0]["id"]
    return source_id, chain_id, store_id


def _admin_request_source(
    rest: SupabaseRest,
    source_id: str,
    chain_id: str,
    store_id: str | None,
    source_config: dict[str, Any],
) -> tuple[int, int]:
    page_url = str(source_config["page_url"])
    currency = str(source_config.get("currency", "GBP")).upper()
    if not re.fullmatch(r"[A-Z]{3}", currency):
        raise ImportErrorCode("CATALOG-400", "Offer source currency must be ISO 4217.")
    category = str(source_config.get("category", "other"))
    if category not in {
        "groceries", "pharmacy", "electronics", "home_diy", "clothing", "other"
    }:
        raise ImportErrorCode("CATALOG-400", "Offer source category is invalid.")
    page, attempts = _fetch_with_retries(
        page_url,
        headers={"Accept": "text/html,application/xhtml+xml"},
        max_bytes=MAX_PAGE_BYTES,
    )
    page = page.decode("utf-8", "replace")
    candidates = parse_offers(
        page,
        page_url=page_url,
        currency=currency,
        default_category=category,
    )
    if not candidates:
        return 0
    rows = [
        {
            **candidate,
            "source_id": source_id,
            "chain_id": chain_id,
            "store_id": store_id,
        }
        for candidate in candidates
    ]
    rest.request(
        "POST",
        "retailer_offer_candidates?on_conflict=source_id,source_url,product_name",
        rows,
        prefer="resolution=ignore-duplicates,return=representation",
    )
    return len(candidates), attempts


def run_import(config: dict[str, Any], rest: SupabaseRest) -> tuple[int, int, str]:
    run = rest.request(
        "POST",
        "catalog_import_runs",
        {"status": "running"},
        prefer="return=representation",
    )
    run_id = run[0]["id"]
    attempts = 0
    stores_imported = 0
    offers_queued = 0
    try:
        query = _overpass_query(config.get("bbox", {}))
        payload = urllib.parse.urlencode({"data": query}).encode()
        response, used_attempts = _fetch_with_retries(
            OVERPASS_URL,
            data=payload,
            headers={"Content-Type": "application/x-www-form-urlencoded"},
            max_bytes=MAX_OVERPASS_BYTES,
            timeout=40,
        )
        attempts += used_attempts
        try:
            elements = json.loads(response)["elements"]
        except (json.JSONDecodeError, KeyError, TypeError) as error:
            raise ImportErrorCode(
                "CATALOG-502", "OpenStreetMap returned an invalid response."
            ) from error
        stores = normalize_osm_stores(elements)
        if not stores:
            raise ImportErrorCode(
                "CATALOG-404", "No named stores were found inside the configured bounds."
            )
        stores_imported = rest.request(
            "POST", "rpc/upsert_osm_store_catalog", {"p_stores": stores}
        )

        for source_config in config.get("offer_sources", []):
            source_id, chain_id, store_id = _prepare_offer_source(rest, source_config)
            queued, used_attempts = _admin_request_source(
                rest, source_id, chain_id, store_id, source_config
            )
            attempts += used_attempts
            offers_queued += queued
        rest.request(
            "PATCH",
            f"catalog_import_runs?id=eq.{urllib.parse.quote(run_id, safe='')}",
            {
                "status": "succeeded",
                "completed_at": datetime.now(timezone.utc).isoformat(),
                "attempts": attempts,
                "stores_imported": stores_imported,
                "offers_queued": offers_queued,
            },
        )
        return stores_imported, offers_queued, run_id
    except Exception as error:
        error_code = getattr(error, "code", "CATALOG-999")
        if not re.fullmatch(r"CATALOG-[0-9]{3}", error_code):
            error_code = "CATALOG-999"
        attempts += getattr(error, "attempts", 0)
        try:
            rest.request(
                "PATCH",
                f"catalog_import_runs?id=eq.{urllib.parse.quote(run_id, safe='')}",
                {
                    "status": "failed",
                    "completed_at": datetime.now(timezone.utc).isoformat(),
                    "attempts": attempts,
                    "stores_imported": stores_imported,
                    "offers_queued": offers_queued,
                    "error_code": error_code,
                    "error_message": str(error)[:2000],
                },
            )
        except Exception as log_error:
            raise ImportErrorCode(
                "CATALOG-500",
                f"Import failed and run log {run_id} could not be finalized: {log_error}",
            ) from error
        raise


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    args = parser.parse_args(argv)
    try:
        config = json.loads(args.config.read_text(encoding="utf-8"))
        url = os.environ.get("SUPABASE_URL", "").strip()
        service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "").strip()
        if not url or not service_key:
            raise ImportErrorCode(
                "CATALOG-401",
                "Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in the environment.",
            )
        rest = SupabaseRest(url, service_key)
        stores, offers, run_id = run_import(config, rest)
        print(
            f"Run {run_id}: imported or updated {stores} stores; "
            f"queued {offers} offers for review."
        )
        return 0
    except (OSError, json.JSONDecodeError, ImportErrorCode) as error:
        print(str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
