"""Conservative parsers for prices and dates found in retailer sources."""

from __future__ import annotations

import re
from datetime import date, datetime, timezone
from decimal import Decimal, InvalidOperation
from typing import Any


_NUMBER = re.compile(r"\d[\d.,\s\u00a0]*\d|\d")
_CURRENCY_CODES = {
    "EUR", "GBP", "USD", "CHF", "PLN", "RON", "BGN", "CZK", "HUF", "SEK",
    "NOK", "DKK", "AUD", "CAD", "NZD", "JPY",
}
_CURRENCY_SYMBOLS = {
    "€": "EUR", "£": "GBP", "$": "USD", "CHF": "CHF", "zł": "PLN",
    "lei": "RON", "Kč": "CZK", "Ft": "HUF", "kr": "SEK",
}


def parse_price(value: Any, *, default_currency: str = "GBP") -> tuple[float, str]:
    """Parse a price like ``1,99 €`` or ``1.299,99`` into amount and ISO currency."""
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        currency = default_currency.strip().upper()
        return _price_result(Decimal(str(value)), currency)

    text = str(value or "").strip()
    if not text:
        raise ValueError("empty price")
    currency = _detect_currency(text) or default_currency.strip().upper()
    match = _NUMBER.search(text)
    if match is None:
        raise ValueError(f"unparseable price: {value!r}")
    token = match.group(0).replace(" ", "").replace("\u00a0", "")
    if "," in token and "." in token:
        # The rightmost separator is the decimal separator.
        if token.rfind(",") > token.rfind("."):
            token = token.replace(".", "").replace(",", ".")
        else:
            token = token.replace(",", "")
    elif "," in token:
        parts = token.split(",")
        if len(parts) == 2 and len(parts[1]) in (1, 2):
            token = token.replace(",", ".")
        else:
            token = token.replace(",", "")
    elif "." in token:
        parts = token.split(".")
        if len(parts) > 2 or (len(parts) == 2 and len(parts[1]) == 3):
            token = token.replace(".", "")
    try:
        amount = Decimal(token)
    except InvalidOperation as error:
        raise ValueError(f"unparseable price: {value!r}") from error
    return _price_result(amount, currency)


def _price_result(amount: Decimal, currency: str) -> tuple[float, str]:
    currency = currency.strip().upper()
    if currency not in _CURRENCY_CODES:
        raise ValueError(f"unknown currency: {currency}")
    quantized = amount.quantize(Decimal("0.01"))
    if quantized <= 0:
        raise ValueError("price must be positive")
    return float(quantized), currency


def _detect_currency(text: str) -> str | None:
    match = re.search(r"\b([A-Z]{3})\b", text.upper())
    if match:
        return match.group(1)
    upper = text.upper()
    for code in _CURRENCY_CODES:
        if re.search(rf"\b{code}\b", upper):
            return code
    for symbol, code in _CURRENCY_SYMBOLS.items():
        if symbol in text:
            return code
    return None


def parse_date(value: Any, *, today: date | None = None) -> date | None:
    """Parse ISO, ``dd.mm.yyyy`` or epoch dates; return None for absent values."""
    if value in (None, "", 0, "0"):
        return None
    if isinstance(value, date) and not isinstance(value, datetime):
        return value
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return datetime.fromtimestamp(float(value), tz=timezone.utc).date()
    text = str(value).strip()
    if not text or text.lower() in {"null", "none", "n/a"}:
        return None
    if re.fullmatch(r"-?\d{9,13}", text):
        timestamp = int(text)
        if len(text) == 13:
            timestamp //= 1000
        return datetime.fromtimestamp(timestamp, tz=timezone.utc).date()
    try:
        return date.fromisoformat(text[:10])
    except ValueError:
        pass
    for pattern in ("%d.%m.%Y", "%d/%m/%Y", "%Y/%m/%d", "%d-%m-%Y"):
        try:
            return datetime.strptime(text[:10], pattern).date()
        except ValueError:
            continue
    raise ValueError(f"unparseable date: {value!r}")


def category_for(text: str | None) -> str:
    """Infer a store/product category from human-readable text."""
    lowered = (text or "").lower()
    rules = (
        (r"pharmacy|medicine|vitamin|health", "pharmacy"),
        (r"phone|laptop|computer|electronics", "electronics"),
        (r"home|diy|tool|paint|furniture", "home_diy"),
        (r"clothing|shirt|shoe|fashion", "clothing"),
        (r"food|grocery|coffee|tea|milk|bread|fruit|vegetable|supermarket", "groceries"),
    )
    for pattern, category in rules:
        if re.search(pattern, lowered):
            return category
    return "other"


def dotted_path(value: Any, path: str) -> Any:
    """Read a dotted field path from nested mappings and sequences."""
    current = value
    for part in path.split("."):
        if isinstance(current, dict):
            current = current.get(part)
        elif isinstance(current, list) and part.isdigit():
            index = int(part)
            current = current[index] if index < len(current) else None
        else:
            return None
    return current
