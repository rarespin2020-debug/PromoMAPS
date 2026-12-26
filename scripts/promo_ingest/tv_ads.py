"""Adapters for official Romanian chain TV ad spotlights and live weekly offers.

All requests go through PoliteClient (enforcing robots.txt, rate limits, and User-Agent).
"""

from __future__ import annotations

import html as html_lib
import json
import re
from typing import Any
from urllib.parse import urljoin, urlsplit

from .client import PoliteClient
from .config import ChainConfig, SourceConfig
from .models import Promotion, Store
from .parse import category_for, parse_date


def _https_url(base_url: str, candidate: str | None) -> str | None:
    if not candidate:
        return None
    resolved = urljoin(base_url, str(candidate).strip())
    return resolved if urlsplit(resolved).scheme == "https" else None


def _float_price(value: Any) -> float | None:
    if value is None or value == "":
        return None
    if isinstance(value, (int, float)):
        return float(value)
    text = str(value).strip().replace(" ", "").replace(",", ".")
    text = re.sub(r"[^0-9.]", "", text)
    try:
        return float(text) if text else None
    except ValueError:
        return None


def parse_kaufland_tv_offers(
    tv_json: Any,
    weekly_html: str,
    *,
    chain: ChainConfig,
    source_url: str,
    source_key: str,
) -> tuple[list[Store], list[Promotion]]:
    """Join Kaufland's official TV-spot klNr manifest with weekly catalog offer objects."""
    if not isinstance(tv_json, list):
        return [], []
    tv_klnrs = {
        str(row.get("klNr")).strip()
        for row in tv_json
        if isinstance(row, dict) and row.get("klNr")
    }
    if not tv_klnrs:
        return [], []

    marker = '"categories":['
    idx = weekly_html.find(marker)
    if idx == -1:
        return [], []
    decoder = json.JSONDecoder()
    try:
        categories, _ = decoder.raw_decode(weekly_html, idx + len('"categories":'))
    except json.JSONDecodeError:
        return [], []
    if not isinstance(categories, list):
        return [], []

    promotions: list[Promotion] = []
    seen_klnrs: set[str] = set()
    for cat in categories:
        if not isinstance(cat, dict):
            continue
        for offer in cat.get("offers") or []:
            if not isinstance(offer, dict):
                continue
            klnr = str(offer.get("klNr") or "").strip()
            if not klnr or klnr not in tv_klnrs or klnr in seen_klnrs:
                continue
            promo_price = _float_price(offer.get("price"))
            regular_price = _float_price(
                offer.get("oldPrice") or offer.get("formattedOldPrice")
            )
            title = str(offer.get("title") or "").strip()
            if not title or promo_price is None or promo_price <= 0:
                continue
            if regular_price is None or regular_price <= promo_price:
                continue
            seen_klnrs.add(klnr)
            subtitle = str(offer.get("subtitle") or "").replace("\n", " ").strip()
            full_title = f"{title} {subtitle}".strip() if subtitle else title
            try:
                valid_from = parse_date(offer.get("dateFrom"))
                valid_to = parse_date(offer.get("dateTo"))
            except ValueError:
                valid_from, valid_to = None, None
            image_url = _https_url(
                source_url,
                offer.get("listImage")
                or (
                    offer.get("detailImages")[0]
                    if isinstance(offer.get("detailImages"), list)
                    and offer.get("detailImages")
                    else None
                ),
            )
            promotions.append(
                Promotion(
                    title=full_title,
                    product_name=title,
                    promo_price=promo_price,
                    regular_price=regular_price,
                    currency=chain.currency,
                    source_url=source_url,
                    source_type="website",
                    confidence=0.95,
                    source_key=f"{source_key}:tv:{klnr}:{promo_price}",
                    store_key="",
                    brand=chain.brand,
                    description=f"Ofertă Spot TV Kaufland România ({full_title}).",
                    valid_from=valid_from,
                    valid_to=valid_to,
                    image_url=image_url,
                    category=(
                        inferred_cat
                        if (inferred_cat := category_for(full_title)) != "other"
                        else chain.category
                    ),
                    scope=chain.scope,
                    channel="in_store",
                )
            )
    return [], promotions


def parse_lidl_featured_grid(
    page_html: str,
    *,
    chain: ChainConfig,
    source_url: str,
    source_key: str,
) -> tuple[list[Store], list[Promotion]]:
    """Extract discounted weekly/TV grid tiles embedded as data-grid-data JSON on lidl.ro."""
    promotions: list[Promotion] = []
    seen_keys: set[str] = set()
    for raw in re.findall(r'data-grid-data="([^"]+)"', page_html):
        try:
            obj = json.loads(html_lib.unescape(raw))
        except json.JSONDecodeError:
            continue
        if not isinstance(obj, dict):
            continue
        regions_prices = obj.get("regionsPrices")
        if not isinstance(regions_prices, dict) or not regions_prices:
            continue
        region = regions_prices.get("1") or next(iter(regions_prices.values()))
        if not isinstance(region, dict):
            continue
        current = region.get("currentPrice")
        if not isinstance(current, dict):
            continue
        promo_price = _float_price(current.get("price"))
        discount = current.get("discount") if isinstance(current.get("discount"), dict) else {}
        regular_price = _float_price(
            discount.get("deletedPrice")
            or (
                current.get("oldPrice", {}).get("price")
                if isinstance(current.get("oldPrice"), dict)
                else current.get("oldPrice")
            )
        )
        title = str(obj.get("fullTitle") or obj.get("title") or "").strip()
        if not title or promo_price is None or promo_price <= 0:
            continue
        if regular_price is None or regular_price <= promo_price:
            continue
        item_key = f"{title}:{promo_price}"
        if item_key in seen_keys:
            continue
        seen_keys.add(item_key)
        try:
            valid_from = parse_date(str(current.get("startDate") or "")[:10] or None)
            valid_to = parse_date(str(current.get("endDate") or "")[:10] or None)
        except ValueError:
            valid_from, valid_to = None, None
        img_list = obj.get("imageList_V1")
        raw_img = (
            img_list[0].get("image")
            if isinstance(img_list, list) and img_list and isinstance(img_list[0], dict)
            else None
        )
        image_url = _https_url(source_url, raw_img)
        item_url = _https_url(source_url, obj.get("canonicalUrl") or obj.get("canonicalPath")) or source_url
        promotions.append(
            Promotion(
                title=title,
                product_name=title,
                promo_price=promo_price,
                regular_price=regular_price,
                currency=chain.currency,
                source_url=item_url,
                source_type="website",
                confidence=0.92,
                source_key=f"{source_key}:grid:{obj.get('productId') or title}:{promo_price}",
                store_key="",
                brand=chain.brand,
                description=f"Ofertă săptămânală Lidl România: {title}.",
                valid_from=valid_from,
                valid_to=valid_to,
                image_url=image_url,
                category=(
                    inferred_cat
                    if (inferred_cat := category_for(title)) != "other"
                    else chain.category
                ),
                scope=chain.scope,
                channel="in_store",
            )
        )
    return [], promotions


def parse_auchan_vtex_discounts(
    payload: Any,
    *,
    chain: ChainConfig,
    source_url: str,
    source_key: str,
) -> tuple[list[Store], list[Promotion]]:
    """Parse discounted products from Auchan Romania's public VTEX catalog API."""
    if not isinstance(payload, list):
        return [], []
    promotions: list[Promotion] = []
    for product in payload:
        if not isinstance(product, dict):
            continue
        name = str(product.get("productName") or product.get("productTitle") or "").strip()
        if not name:
            continue
        items = product.get("items") or []
        item = items[0] if isinstance(items, list) and items and isinstance(items[0], dict) else {}
        sellers = item.get("sellers") or []
        seller = sellers[0] if isinstance(sellers, list) and sellers and isinstance(sellers[0], dict) else {}
        offer = seller.get("commertialOffer") if isinstance(seller.get("commertialOffer"), dict) else {}
        promo_price = _float_price(offer.get("Price"))
        regular_price = _float_price(offer.get("ListPrice"))
        if promo_price is None or promo_price <= 0:
            continue
        if regular_price is None or regular_price <= promo_price:
            continue
        imgs = item.get("images") or []
        raw_img = imgs[0].get("imageUrl") if isinstance(imgs, list) and imgs and isinstance(imgs[0], dict) else None
        promotions.append(
            Promotion(
                title=name,
                product_name=name,
                promo_price=promo_price,
                regular_price=regular_price,
                currency=chain.currency,
                source_url=str(product.get("link") or source_url),
                source_type="website",
                confidence=0.92,
                source_key=f"{source_key}:vtex:{product.get('productId') or name}:{promo_price}",
                store_key="",
                brand=str(product.get("brand") or chain.brand),
                description=f"Ofertă Auchan România: {name}.",
                image_url=_https_url(source_url, raw_img),
                category=(
                    inferred_cat
                    if (inferred_cat := category_for(name)) != "other"
                    else chain.category
                ),
                scope=chain.scope,
                channel="both",
            )
        )
    return [], promotions


def fetch_kaufland_tv(
    client: PoliteClient, chain: ChainConfig, source: SourceConfig
) -> tuple[list[Store], list[Promotion]]:
    tv_json_url = str(
        source.options.get("tv_json_url")
        or "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.kloffers.storeName=RO1000.json"
    )
    weekly_url = str(
        source.options.get("weekly_url")
        or "https://www.kaufland.ro/oferte/oferte-saptamanale/saptamana-curenta.html"
    )
    tv_resp = client.get(tv_json_url, accept="application/json")
    weekly_resp = client.get(weekly_url, accept="text/html")
    if tv_resp is None or weekly_resp is None:
        return [], []
    try:
        tv_json = json.loads(tv_resp.text)
    except json.JSONDecodeError:
        return [], []
    return parse_kaufland_tv_offers(
        tv_json,
        weekly_resp.text,
        chain=chain,
        source_url=source.url,
        source_key=source.key,
    )


def fetch_lidl_featured(
    client: PoliteClient, chain: ChainConfig, source: SourceConfig
) -> tuple[list[Store], list[Promotion]]:
    resp = client.get(source.url, accept="text/html")
    if resp is None:
        return [], []
    return parse_lidl_featured_grid(
        resp.text,
        chain=chain,
        source_url=resp.url,
        source_key=source.key,
    )


def fetch_auchan_discounts(
    client: PoliteClient, chain: ChainConfig, source: SourceConfig
) -> tuple[list[Store], list[Promotion]]:
    resp = client.get(source.url, accept="application/json")
    if resp is None:
        return [], []
    try:
        payload = json.loads(resp.text)
    except json.JSONDecodeError:
        return [], []
    return parse_auchan_vtex_discounts(
        payload,
        chain=chain,
        source_url="https://www.auchan.ro/cataloage",
        source_key=source.key,
    )


def register_builtin_adapters(register_fn: Any) -> None:
    register_fn("kaufland_tv", fetch_kaufland_tv)
    register_fn("lidl_featured", fetch_lidl_featured)
    register_fn("auchan_discounts", fetch_auchan_discounts)
