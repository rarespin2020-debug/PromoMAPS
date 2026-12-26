"""Data structures shared by sources, validation, and sinks."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date
from typing import Any


@dataclass(frozen=True)
class BoundingBox:
    south: float
    west: float
    north: float
    east: float

    def contains(self, latitude: float, longitude: float) -> bool:
        return (
            self.south <= latitude <= self.north
            and self.west <= longitude <= self.east
        )


@dataclass
class Store:
    name: str
    latitude: float
    longitude: float
    source_key: str
    brand: str | None = None
    address: str | None = None
    opening_hours: dict[str, str] = field(default_factory=dict)
    osm_type: str | None = None
    osm_id: int | None = None
    website_url: str | None = None
    category: str = "other"

    def __post_init__(self) -> None:
        self.name = self.name.strip()[:200]
        if self.brand is not None:
            self.brand = self.brand.strip()[:200] or None


@dataclass
class Promotion:
    title: str
    product_name: str
    promo_price: float
    currency: str
    source_url: str
    source_type: str
    confidence: float
    source_key: str
    store_key: str
    brand: str | None = None
    description: str | None = None
    regular_price: float | None = None
    discount_pct: float | None = None
    valid_from: date | None = None
    valid_to: date | None = None
    terms: str | None = None
    category: str = "other"
    image_url: str | None = None
    last_verified_at: str | None = None
    scope: str = "store"
    channel: str = "in_store"
    status: str = "review"
    reasons: list[str] = field(default_factory=list)

    def __post_init__(self) -> None:
        self.title = self.title.strip()[:300]
        self.product_name = self.product_name.strip()[:300]
        self.currency = self.currency.strip().upper()
        if self.brand is not None:
            self.brand = self.brand.strip()[:200] or None
        if self.description is not None:
            self.description = self.description[:4000]
        if self.terms is not None:
            self.terms = self.terms[:4000]


@dataclass
class SourceResult:
    source_key: str
    stores: list[Store] = field(default_factory=list)
    promotions: list[Promotion] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)
    blocked_by_robots: bool = False
    model_spend_eur: float = 0.0


@dataclass
class ChainReport:
    chain_slug: str
    found: int = 0
    stores_written: int = 0
    auto_published: int = 0
    written: int = 0
    updated: int = 0
    dropped: dict[str, int] = field(default_factory=dict)
    rejected: dict[str, int] = field(default_factory=dict)
    review: int = 0
    blocked_by_robots: int = 0
    model_spend_eur: float = 0.0
    errors: list[str] = field(default_factory=list)
    alerts: list[str] = field(default_factory=list)
    run_id: str | None = None

    def increment(self, bucket: dict[str, int], reason: str) -> None:
        bucket[reason] = bucket.get(reason, 0) + 1

    def to_dict(self) -> dict[str, Any]:
        return {
            "chain_slug": self.chain_slug,
            "found": self.found,
            "stores_written": self.stores_written,
            "auto_published": self.auto_published,
            "sent_to_review": self.review,
            "written": self.written,
            "updated": self.updated,
            "dropped": self.dropped,
            "rejected": self.rejected,
            "review": self.review,
            "blocked_by_robots": self.blocked_by_robots,
            "model_spend_eur": round(self.model_spend_eur, 4),
            "errors": self.errors,
            "alerts": self.alerts,
        }
