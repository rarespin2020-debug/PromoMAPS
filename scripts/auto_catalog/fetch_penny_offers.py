#!/usr/bin/env python3
"""Fetch live Penny Romania weekly & PENNY Card offers from public __NUXT_DATA__ SSR pages."""
from __future__ import annotations

import json
import re
import subprocess
import sys
import time
import urllib.robotparser
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
DATA_DIR = SCRIPT_DIR / "data"
DATA_DIR.mkdir(parents=True, exist_ok=True)

sys.path.insert(0, str(REPO_ROOT / "scripts"))
from promo_ingest.parse import category_for

UA = "PromoMAPSBot/1.0 (+https://promomaps.web.app/support.html)"


def fetch_url(url: str) -> tuple[int, str]:
    proc = subprocess.run(
        [
            "curl", "-sS", "-L", "--max-time", "22",
            "-A", UA,
            "-H", "Accept: text/html,application/xhtml+xml",
            "-H", "Accept-Language: ro-RO,ro;q=0.9,en;q=0.8",
            "-w", "\n__HTTP_CODE__:%{http_code}",
            url,
        ],
        capture_output=True,
    )
    if proc.returncode != 0:
        return 0, proc.stderr.decode("utf-8", "replace")
    raw = proc.stdout.decode("utf-8", "replace")
    marker = "\n__HTTP_CODE__:"
    if marker in raw:
        body, code_s = raw.rsplit(marker, 1)
        return int(code_s.strip() or 0), body
    return 0, raw


def _resolve_nuxt(arr: list[Any], value: Any, depth: int = 0) -> Any:
    if depth > 6:
        return None
    if isinstance(value, int) and 0 <= value < len(arr):
        value = arr[value]
    if isinstance(value, list):
        if (
            len(value) == 2
            and isinstance(value[0], str)
            and value[0] in ("ShallowReactive", "Reactive", "Ref", "ShallowRef", "EmptyRef")
        ):
            return _resolve_nuxt(arr, value[1], depth + 1)
        return [_resolve_nuxt(arr, item, depth + 1) for item in value]
    if isinstance(value, dict):
        return {k: _resolve_nuxt(arr, v, depth + 1) for k, v in value.items()}
    return value


def _clean_penny_title(name: str, amount: str | None) -> str:
    text = re.sub(r"\s+", " ", (name or "").strip())
    if not text:
        return ""
    # Convert shouting ALL CAPS to readable sentence/title case while keeping units clean
    if text == text.upper() and any(ch.isalpha() for ch in text):
        words = text.lower().split(" ")
        keep_upper = {"uht", "xl", "xxl", "xxl", "bio", "eco", "ph", "hd", "tv", "led", "usb", "dr.oetker"}
        titled = []
        for idx, w in enumerate(words):
            if w in keep_upper:
                titled.append("Dr. Oetker" if w == "dr.oetker" else w.upper())
            elif idx == 0 or len(w) > 3:
                titled.append(w.capitalize())
            else:
                titled.append(w)
        text = " ".join(titled)
    amt = re.sub(r"\s+", " ", str(amount or "").strip())
    if amt and amt.lower() not in text.lower():
        # Bare numeric amount like "50" without unit is ambiguous; attach only when unit or <=4 digits with unit
        if re.search(r"[a-zA-Z]", amt):
            text = f"{text} {amt}".strip()
    return text


def _bani_to_ron(raw: Any) -> float | None:
    if isinstance(raw, (int, float)) and raw > 0:
        # Penny NUXT prices are integer bani (e.g. 459 -> 4.59 RON)
        return round(float(raw) / 100.0, 2) if isinstance(raw, int) else round(float(raw), 2)
    return None


def _iso_date(val: Any) -> str | None:
    if not isinstance(val, str):
        return None
    m = re.match(r"^(\d{4}-\d{2}-\d{2})", val.strip())
    return m.group(1) if m else None


def parse_penny_nuxt_offers(html: str, source_url: str) -> list[dict[str, Any]]:
    """Parse discounted Penny offers from Nuxt 3 __NUXT_DATA__ SSR payload."""
    m = re.search(r'<script[^>]*id="__NUXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    if not m:
        return []
    try:
        arr = json.loads(m.group(1))
    except json.JSONDecodeError:
        return []
    if not isinstance(arr, list):
        return []

    out: list[dict[str, Any]] = []
    seen: set[str] = set()

    for entry in arr:
        if not isinstance(entry, dict):
            continue
        if "name" not in entry or "price" not in entry or "images" not in entry:
            continue

        resolved = _resolve_nuxt(arr, entry, depth=0)
        if not isinstance(resolved, dict):
            continue
        name = resolved.get("name")
        price_obj = resolved.get("price")
        images = resolved.get("images")
        if not isinstance(name, str) or not isinstance(price_obj, dict) or not isinstance(images, list):
            continue

        img_url = next(
            (u for u in images if isinstance(u, str) and u.startswith("https://")),
            None,
        )
        if not img_url:
            continue

        reg_obj = price_obj.get("regular") if isinstance(price_obj.get("regular"), dict) else {}
        loy_obj = price_obj.get("loyalty") if isinstance(price_obj.get("loyalty"), dict) else {}

        reg_val = _bani_to_ron(reg_obj.get("value"))
        loy_val = _bani_to_ron(loy_obj.get("value"))
        strike_val = _bani_to_ron(
            reg_obj.get("originalValue")
            or reg_obj.get("strikePrice")
            or reg_obj.get("previousPrice")
            or price_obj.get("strikePrice")
            or price_obj.get("oldPrice")
        )
        promo_val_explicit = _bani_to_ron(
            price_obj.get("promoPrice") or price_obj.get("offerPrice")
        )

        is_loyalty = False
        promo_price: float | None = None
        regular_price: float | None = None

        if loy_val and reg_val and loy_val < reg_val:
            promo_price = loy_val
            regular_price = reg_val
            is_loyalty = True
        elif reg_val and strike_val and reg_val < strike_val:
            promo_price = reg_val
            regular_price = strike_val
        elif promo_val_explicit and reg_val and promo_val_explicit < reg_val:
            promo_price = promo_val_explicit
            regular_price = reg_val
        else:
            # Skip non-discounted items (regular price with no genuine higher reference price)
            continue

        disc = round((regular_price - promo_price) / regular_price * 100.0, 2)
        if disc < 10.0 or disc > 78.0:
            continue

        title = _clean_penny_title(name, resolved.get("amount"))
        if not title:
            continue
        if is_loyalty and "penny card" not in title.lower():
            title = f"{title} (cu PENNY Card)"

        key = title.lower()[:42]
        if key in seen:
            continue
        seen.add(key)

        vf = _iso_date(price_obj.get("validityStart"))
        vt = _iso_date(price_obj.get("validityEnd"))

        out.append({
            "title": title,
            "product": _clean_penny_title(name, None),
            "brand": "Penny",
            "promo_price": promo_price,
            "regular_price": regular_price,
            "discount_pct": disc,
            "valid_from": vf,
            "valid_to": vt,
            "image_url": img_url,
            "source_url": source_url,
            "category": category_for(title),
            "loyalty": "PENNY Card" if is_loyalty else None,
        })

    return out


def discover_penny_offer_paths(html: str) -> list[str]:
    paths: set[str] = set()
    m = re.search(r'<script[^>]*id="__NUXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    if m:
        try:
            arr = json.loads(m.group(1))
            for item in arr:
                if isinstance(item, str) and item.startswith("/categorie/"):
                    paths.add(item)
        except json.JSONDecodeError:
            pass
    for match in re.findall(r'href="(/categorie/[^"\s]{2,100})"', html):
        paths.add(match)

    priority_tokens = (
        "oferte-site", "penny-card", "pliant", "oferte-speciale",
        "cafea", "carne", "lactate", "cascaval", "branza", "detergent",
        "bauturi", "apa", "bere", "alimente-de-baza", "conserve", "ciocolata",
        "mezeluri", "ulei", "biscuiti", "fructe", "legume", "ingrijire",
    )

    def rank(p: str) -> tuple[int, str]:
        low = p.lower()
        if "oferte" in low or "pliant" in low or "penny-card" in low:
            return (0, p)
        if any(tok in low for tok in priority_tokens):
            return (1, p)
        return (2, p)

    ordered = sorted(paths, key=rank)
    return ordered[:22]


def main() -> int:
    rp = urllib.robotparser.RobotFileParser()
    st_r, robots_txt = fetch_url("https://www.penny.ro/robots.txt")
    if st_r == 200 and robots_txt:
        rp.parse(robots_txt.splitlines())
    else:
        rp.parse([])

    root_url = "https://www.penny.ro/oferte"
    if not (rp.can_fetch("PromoMAPSBot", root_url) and rp.can_fetch("*", root_url)):
        print("SKIPPED Penny: disallowed by robots.txt")
        return 0

    st, root_html = fetch_url(root_url)
    print(f"Penny /oferte: HTTP {st} ({len(root_html)} chars)")
    if st != 200 or not root_html:
        print("Penny root fetch failed; keeping previous data if present.")
        return 0

    all_by_key: dict[str, dict[str, Any]] = {}
    for offer in parse_penny_nuxt_offers(root_html, root_url):
        all_by_key[offer["title"].lower()[:42]] = offer

    sub_paths = discover_penny_offer_paths(root_html)
    print(f"Discovered {len(sub_paths)} Penny offer category pages: {sub_paths}")
    for path in sub_paths:
        url = f"https://www.penny.ro{path}"
        if not (rp.can_fetch("PromoMAPSBot", url) and rp.can_fetch("*", url)):
            continue
        time.sleep(0.35)
        st_s, html_s = fetch_url(url)
        if st_s != 200 or not html_s:
            continue
        parsed = parse_penny_nuxt_offers(html_s, url)
        if parsed:
            print(f"  {url} -> {len(parsed)} discounted deals")
        for offer in parsed:
            k = offer["title"].lower()[:42]
            if k not in all_by_key:
                all_by_key[k] = offer

    # Ensure valid_to fallback if any page omitted dates
    now = datetime.now(timezone.utc)
    today = now.strftime("%Y-%m-%d")
    default_vt = (now + timedelta(days=5)).strftime("%Y-%m-%d")
    offers = list(all_by_key.values())
    for o in offers:
        if not o.get("valid_from"):
            o["valid_from"] = today
        if not o.get("valid_to"):
            o["valid_to"] = default_vt

    out_path = DATA_DIR / "live_penny.json"
    out_path.write_text(json.dumps(offers, indent=2, ensure_ascii=False), "utf-8")
    print(f"Total unique live Penny deals: {len(offers)} -> {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
