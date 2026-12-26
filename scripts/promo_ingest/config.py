"""Configuration parsing and the non-negotiable permission gate."""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

from .errors import IngestError
from .models import BoundingBox

_KINDS = {"osm", "jsonld", "embedded_json", "json_endpoint", "flyer", "adapter"}
_CATEGORIES = {"groceries", "pharmacy", "electronics", "home_diy", "clothing", "other"}
_SCOPES = {"chain_wide", "region", "store"}
_WEEKDAYS = {
    "monday": 0,
    "tuesday": 1,
    "wednesday": 2,
    "thursday": 3,
    "friday": 4,
    "saturday": 5,
    "sunday": 6,
}
_CURRENCY = re.compile(r"^[A-Z]{3}$")


def parse_weekday(value: Any) -> int | None:
    if value is None or value == "":
        return None
    if isinstance(value, int) and not isinstance(value, bool):
        return value if 0 <= value <= 6 else None
    token = str(value).strip().lower()
    if token.isdigit() and 0 <= int(token) <= 6:
        return int(token)
    return _WEEKDAYS.get(token)


@dataclass
class SourceConfig:
    kind: str
    url: str
    key: str
    enabled: bool = True
    options: dict[str, Any] = field(default_factory=dict)


@dataclass
class ChainConfig:
    slug: str
    name: str
    chain_id: str
    brand: str
    currency: str
    category: str
    channel_name: str | None
    permission: dict[str, Any]
    sources: list[SourceConfig]
    scope: str = "store"
    enabled: bool = True
    flyer_weekday: int | None = None

    def permitted(self, today: date | None = None) -> bool:
        """Zero requests unless the full onboarding record is complete and current."""
        if not self.enabled:
            return False
        today = today or datetime.now(timezone.utc).date()
        basis = str(self.permission.get("basis") or "").strip()
        reviewed = _parse_config_date(self.permission.get("reviewed_on"))
        if not basis or reviewed is None:
            return False
        if not (today - timedelta(days=365) <= reviewed <= today):
            return False
        if not isinstance(self.permission.get("contact_asked"), bool):
            return False
        terms_notes = str(
            self.permission.get("terms_notes")
            or self.permission.get("terms_of_use_notes")
            or ""
        ).strip()
        if not terms_notes:
            return False
        robots_map = self.permission.get("robots_txt")
        if not isinstance(robots_map, dict) or not robots_map:
            return False
        for source in self.sources:
            if not source.enabled:
                continue
            status = str(robots_map.get(source.url) or "").strip().lower()
            if status != "allowed":
                return False
        weekday = (
            self.flyer_weekday
            if self.flyer_weekday is not None
            else parse_weekday(self.permission.get("flyer_weekday"))
        )
        if weekday is None:
            return False
        if self.scope not in _SCOPES or not self.currency or not self.sources:
            return False
        return True

    def resolved_flyer_weekday(self) -> int | None:
        if self.flyer_weekday is not None:
            return self.flyer_weekday
        return parse_weekday(self.permission.get("flyer_weekday"))


@dataclass
class Config:
    area_name: str
    bbox: BoundingBox
    user_agent_contact: str
    allowed_currencies: set[str]
    chains: list[ChainConfig]
    state_file: Path
    supabase_url: str | None = None
    max_eur_per_run: float = 2.0
    max_age_days: int | None = None


def _parse_config_date(value: Any) -> date | None:
    if value in (None, ""):
        return None
    try:
        return date.fromisoformat(str(value)[:10])
    except ValueError as error:
        raise IngestError("INGEST-400", f"Invalid configuration date: {value!r}") from error


def _require(value: Any, message: str) -> str:
    result = str(value or "").strip()
    if not result:
        raise IngestError("INGEST-400", message)
    return result


def _validate_source(item: dict[str, Any], index: int) -> SourceConfig:
    kind = _require(item.get("kind"), f"Source {index} has no kind.")
    if kind not in _KINDS:
        raise IngestError("INGEST-400", f"Unknown source kind: {kind}")
    url = _require(item.get("url"), f"Source {index} has no URL.")
    options = item.get("options") or {}
    if not isinstance(options, dict):
        raise IngestError("INGEST-400", f"Source {index} options must be an object.")
    if urlsplit(url).scheme != "https" or not urlsplit(url).hostname:
        raise IngestError("INGEST-400", f"Source {index} must be an HTTPS URL.")
    if kind == "adapter" and not options.get("name"):
        raise IngestError("INGEST-400", "Adapter sources require options.name.")
    return SourceConfig(
        kind=kind,
        url=url,
        key=_require(item.get("key"), f"Source {index} has no key."),
        enabled=bool(item.get("enabled", True)),
        options=options,
    )


def load_config(path: Path) -> Config:
    """Load and validate sources.example.json-style configuration."""
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise IngestError("INGEST-400", f"Cannot read configuration: {error}") from error
    if not isinstance(raw, dict):
        raise IngestError("INGEST-400", "Configuration root must be an object.")

    bbox_raw = raw.get("bbox") or {}
    try:
        bbox = BoundingBox(
            south=float(bbox_raw["south"]),
            west=float(bbox_raw["west"]),
            north=float(bbox_raw["north"]),
            east=float(bbox_raw["east"]),
        )
    except (KeyError, TypeError, ValueError) as error:
        raise IngestError("INGEST-400", "bbox must contain south/west/north/east numbers.") from error
    if not (-90 <= bbox.south < bbox.north <= 90 and -180 <= bbox.west <= bbox.east <= 180):
        raise IngestError("INGEST-400", "Invalid launch area bounding box.")

    contact = _require(raw.get("user_agent_contact"), "user_agent_contact is required.")
    currencies = {str(code).strip().upper() for code in (raw.get("allowed_currencies") or ["GBP"])}
    if not currencies or any(not _CURRENCY.match(code) for code in currencies):
        raise IngestError("INGEST-400", "allowed_currencies must be ISO-4217 codes.")

    chains: list[ChainConfig] = []
    seen: set[str] = set()
    for index, item in enumerate(raw.get("chains") or []):
        if not isinstance(item, dict):
            raise IngestError("INGEST-400", f"Chain {index} must be an object.")
        slug = _require(item.get("slug"), f"Chain {index} has no slug.")
        if slug in seen:
            raise IngestError("INGEST-400", f"Duplicate chain slug: {slug}")
        seen.add(slug)
        category = _require(item.get("category") or "other", "Chain category is required.")
        if category not in _CATEGORIES:
            raise IngestError("INGEST-400", f"Invalid category: {category}")
        currency = _require(item.get("currency") or "GBP", "Chain currency is required.").upper()
        if currency not in currencies:
            raise IngestError("INGEST-400", f"Chain {slug} uses a disallowed currency.")
        chain_id = _require(item.get("chain_id"), f"Chain {slug} has no chain_id.")
        permission = item.get("permission") or {}
        if not isinstance(permission, dict):
            raise IngestError("INGEST-400", f"Chain {slug} permission must be an object.")
        scope = str(item.get("scope") or permission.get("scope") or "store").strip()
        if scope not in _SCOPES:
            raise IngestError("INGEST-400", f"Invalid scope for chain {slug}: {scope}")
        flyer_weekday = parse_weekday(
            item.get("flyer_weekday")
            if item.get("flyer_weekday") is not None
            else permission.get("flyer_weekday")
        )
        sources_raw = item.get("sources") or []
        if not isinstance(sources_raw, list):
            raise IngestError("INGEST-400", f"Chain {slug} sources must be an array.")
        chains.append(
            ChainConfig(
                slug=slug,
                name=_require(item.get("name"), f"Chain {slug} has no name."),
                chain_id=chain_id,
                brand=_require(item.get("brand"), f"Chain {slug} has no brand."),
                currency=currency,
                category=category,
                channel_name=item.get("channel_name"),
                permission=permission,
                sources=[_validate_source(source, index) for source in sources_raw],
                scope=scope,
                enabled=bool(item.get("enabled", True)),
                flyer_weekday=flyer_weekday,
            )
        )

    max_eur_per_run = float(raw.get("max_eur_per_run", 2.0))
    if max_eur_per_run < 0:
        raise IngestError("INGEST-400", "max_eur_per_run must be non-negative.")
    raw_max_age = raw.get("max_age_days")
    max_age_days: int | None = None
    if raw_max_age is not None:
        try:
            max_age_days = int(raw_max_age)
        except (TypeError, ValueError) as error:
            raise IngestError("INGEST-400", "max_age_days must be a positive integer.") from error
        if max_age_days < 1:
            raise IngestError("INGEST-400", "max_age_days must be at least 1.")
    state_file = Path(raw.get("state_file") or path.parent / "promo_ingest_state.json")
    return Config(
        area_name=_require(raw.get("area_name") or "launch area", "area_name is required."),
        bbox=bbox,
        user_agent_contact=contact,
        allowed_currencies=currencies,
        chains=chains,
        state_file=state_file,
        supabase_url=raw.get("supabase_url"),
        max_eur_per_run=max_eur_per_run,
        max_age_days=max_age_days,
    )
