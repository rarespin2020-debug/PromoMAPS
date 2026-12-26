"""Business rules enforced in code, never delegated to source configuration."""

from __future__ import annotations

import hashlib
import json
from datetime import date, timedelta
from typing import Any

from .models import BoundingBox, Promotion, Store


def valid_store(store: Store, bbox: BoundingBox) -> bool:
    """Drop stores outside the launch area or at the null-island coordinate."""
    if not (-90 <= store.latitude <= 90 and -180 <= store.longitude <= 180):
        return False
    if abs(store.latitude) < 1e-9 and abs(store.longitude) < 1e-9:
        return False
    return bbox.contains(store.latitude, store.longitude)


def dedupe_key(promotion: Promotion) -> str:
    """Stable identity for a promotion, never based on volatile fetch metadata."""
    payload = {
        "name": promotion.product_name.strip().lower(),
        "brand": (promotion.brand or "").strip().lower(),
        "price": f"{promotion.promo_price:.2f}",
        "regular": (
            f"{promotion.regular_price:.2f}" if promotion.regular_price is not None else None
        ),
        "from": promotion.valid_from.isoformat() if promotion.valid_from else None,
        "to": promotion.valid_to.isoformat() if promotion.valid_to else None,
        "store": promotion.store_key,
    }
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


def validate_promotion(
    promotion: Promotion,
    *,
    today: date | None = None,
    allowed_currencies: set[str] | None = None,
    max_age_days: int | None = None,
) -> tuple[str, list[str]]:
    """Return one of ``active``/``review``/``reject`` and the reasons why."""
    today = today or date.today()
    reasons: list[str] = []
    review: list[str] = []

    if promotion.promo_price <= 0:
        reasons.append("price_not_positive")
    source_url = (promotion.source_url or "").strip()
    if not source_url.startswith(("https://", "http://")):
        reasons.append("unverified_source")
    currency = promotion.currency.strip().upper()
    if not (len(currency) == 3 and currency.isalpha()):
        reasons.append("unknown_currency")
    if allowed_currencies is not None and currency not in allowed_currencies:
        reasons.append("unknown_currency")
    if promotion.regular_price is not None:
        if promotion.regular_price <= 0:
            reasons.append("regular_price_not_positive")
        if promotion.promo_price >= promotion.regular_price:
            reasons.append("promo_not_below_regular")
        else:
            claimed_discount = promotion.discount_pct
            discount = (
                (promotion.regular_price - promotion.promo_price)
                / promotion.regular_price
                * 100
            )
            if (
                claimed_discount is not None
                and abs(float(claimed_discount) - discount) > 5.0
            ):
                reasons.append("fake_discount_mismatch")
            promotion.discount_pct = round(min(100.0, max(0.0, discount)), 2)
            if discount > 90:
                review.append("discount_over_90")
    else:
        review.append("no_regular_price")

    if promotion.valid_from and promotion.valid_to:
        if promotion.valid_to < promotion.valid_from:
            reasons.append("end_before_start")
    if promotion.valid_to and promotion.valid_to < today:
        reasons.append("already_expired")
    if (
        max_age_days is not None
        and promotion.valid_from is not None
        and (today - promotion.valid_from).days > max_age_days
    ):
        reasons.append("older_than_max_age")
    if promotion.valid_from is None or promotion.valid_to is None:
        review.append("no_end_date")
    elif promotion.valid_to - (promotion.valid_from or today) > timedelta(days=120):
        review.append("validity_over_120_days")
    if promotion.confidence < 0.8:
        review.append("low_confidence")

    if reasons:
        return "reject", reasons
    if review:
        return "review", review
    return "active", []


def to_row(
    promotion: Promotion,
    *,
    status: str,
    store_id: str | None,
    reasons: list[str] | None = None,
) -> dict[str, Any]:
    """Convert a promotion to the JSON payload expected by the Supabase RPC."""
    result: dict[str, Any] = {
        "dedupe_key": dedupe_key(promotion),
        "title": promotion.title,
        "product_name": promotion.product_name,
        "brand": promotion.brand,
        "description": promotion.description,
        "category": promotion.category,
        "promo_price": f"{promotion.promo_price:.2f}",
        "regular_price": (
            f"{promotion.regular_price:.2f}" if promotion.regular_price is not None else None
        ),
        "currency": promotion.currency.upper(),
        "discount_pct": (
            f"{promotion.discount_pct:.2f}" if promotion.discount_pct is not None else None
        ),
        "valid_from": promotion.valid_from.isoformat() if promotion.valid_from else None,
        "valid_to": promotion.valid_to.isoformat() if promotion.valid_to else None,
        "terms": promotion.terms,
        "latitude": None,
        "longitude": None,
        "confidence": f"{promotion.confidence:.2f}",
        "source_type": promotion.source_type,
        "source_url": promotion.source_url,
        "source_hash": hashlib.sha256(promotion.source_key.encode("utf-8")).hexdigest(),
        "chain_id": None,
        "store_id": store_id,
        "status": status,
        "image_url": promotion.image_url,
        "scope": promotion.scope,
        "channel": promotion.channel,
        "review_reasons": reasons or [],
    }
    return result
