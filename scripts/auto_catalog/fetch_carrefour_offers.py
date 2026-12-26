#!/usr/bin/env python3
"""Fetch live Carrefour Romania grocery & household offers from public /bacanie-carrefour pages."""
from __future__ import annotations

import html as html_lib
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
from auto_catalog.fetch_live_sales import is_non_grocery_clutter

UA = "PromoMAPSBot/1.0 (+https://promomaps.web.app/support.html)"

CURATED_GROCERY_CATEGORIES = (
    "https://carrefour.ro/bacanie-carrefour",
    "https://carrefour.ro/bacanie-carrefour/alimente",
    "https://carrefour.ro/bacanie-carrefour/alimente/cafea",
    "https://carrefour.ro/bacanie-carrefour/alimente/cafea/cafea-boabe",
    "https://carrefour.ro/bacanie-carrefour/alimente/cafea/cafea-macinata",
    "https://carrefour.ro/bacanie-carrefour/alimente/ciocolata",
    "https://carrefour.ro/bacanie-carrefour/alimente/biscuiti-si-napolitane",
    "https://carrefour.ro/bacanie-carrefour/alimente/ulei",
    "https://carrefour.ro/bacanie-carrefour/alimente/paste-fainoase",
    "https://carrefour.ro/bacanie-carrefour/alimente/orez-si-legume-uscate",
    "https://carrefour.ro/bacanie-carrefour/alimente/conserve",
    "https://carrefour.ro/bacanie-carrefour/alimente/lapte-si-derivate-lapte-uht",
    "https://carrefour.ro/bacanie-carrefour/alimente/cereale-si-musli",
    "https://carrefour.ro/bacanie-carrefour/alimente/ceai",
    "https://carrefour.ro/bacanie-carrefour/alimente/snacks",
    "https://carrefour.ro/bacanie-carrefour/alimente/sosuri",
    "https://carrefour.ro/bacanie-carrefour/alimente/zahar-si-ingrediente-prajituri",
    "https://carrefour.ro/bacanie-carrefour/bauturi-alcoolice",
    "https://carrefour.ro/ingrijire-casa-si-rufe",
    "https://carrefour.ro/ingrijire-personala-si-cosmetice",
    "https://carrefour.ro/mama-si-copilul",
    "https://carrefour.ro/petshop",
)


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


def _parse_price_spans(fragment: str) -> float | None:
    """Parse Magento 2 split spans like '<span>30</span><span><span>45</span><span>Lei</span></span>'."""
    m_attr = re.search(r'data-price-amount="([\d.,]+)"', fragment)
    if m_attr:
        val = m_attr.group(1).replace(".", "").replace(",", ".") if "," in m_attr.group(1) else m_attr.group(1)
        try:
            return round(float(val), 2)
        except ValueError:
            pass
    nums = re.findall(r"<span[^>]*>\s*(\d+)\s*</span>", fragment)
    if len(nums) >= 2:
        try:
            return round(float(f"{nums[0]}.{nums[1][:2].zfill(2)}"), 2)
        except ValueError:
            return None
    if len(nums) == 1:
        try:
            return round(float(nums[0]), 2)
        except ValueError:
            return None
    return None


def parse_carrefour_category_offers(html: str, source_url: str) -> list[dict[str, Any]]:
    """Extract discounted Carrefour grocery offers from server-rendered category HTML."""
    # Split into individual product cards starting at productItem-features / productItem-image / productItem
    chunks = re.split(r'(?=<div[^>]*class="[^"]*\bproductItem\b(?:-features)?"[^>]*>)', html)
    if len(chunks) <= 1:
        chunks = re.split(r'(?=<a[^>]*class="productItem-image")', html)

    out: list[dict[str, Any]] = []
    seen: set[str] = set()

    for chunk in chunks:
        if "price-old" not in chunk or "price-final" not in chunk:
            continue

        old_m = re.search(r'<div[^>]*class="[^"]*price-old[^"]*"[^>]*>(.*?)</div>', chunk, re.S)
        final_m = re.search(r'<div[^>]*class="[^"]*price-final[^"]*"[^>]*>(.*?)</div>', chunk, re.S)
        if not old_m or not final_m:
            continue

        regular_price = _parse_price_spans(old_m.group(0))
        promo_price = _parse_price_spans(final_m.group(0))
        if not regular_price or not promo_price or promo_price <= 0 or regular_price <= promo_price:
            continue

        disc = round((regular_price - promo_price) / regular_price * 100.0, 2)
        if disc < 12.0 or disc > 78.0:
            continue

        # Product link & title
        name_m = re.search(
            r'<div[^>]*class="[^"]*productItem-name[^"]*"[^>]*>.*?<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
            chunk,
            re.S,
        )
        if not name_m:
            continue
        product_url = html_lib.unescape(name_m.group(1).strip())
        if not product_url.startswith("https://"):
            product_url = source_url
        title = re.sub(r"<[^>]+>", " ", name_m.group(2))
        title = re.sub(r"\s+", " ", html_lib.unescape(title)).strip()
        if not title or len(title) < 4 or is_non_grocery_clutter(title):
            continue

        # Product image — prefer data-src (lazy real photo), strictly skip AjaxLoader placeholder
        img_url = None
        for attr in ("data-src", "src"):
            for cand in re.findall(rf'{attr}="(https://cdn-media\.carrefour\.ro/[^"]+)"', chunk):
                if "ajaxloader" in cand.lower() or "placeholder" in cand.lower():
                    continue
                img_url = html_lib.unescape(cand)
                break
            if img_url:
                break
        if not img_url:
            continue

        key = title.lower()[:42]
        if key in seen:
            continue
        seen.add(key)

        out.append({
            "title": title,
            "product": title,
            "brand": "Carrefour",
            "promo_price": promo_price,
            "regular_price": regular_price,
            "discount_pct": disc,
            "image_url": img_url,
            "source_url": product_url,
            "category": category_for(title),
        })

    return out


def discover_bacanie_subcategories(html: str) -> list[str]:
    found = set(
        re.findall(
            r'https://carrefour\.ro/(?:bacanie-carrefour|ingrijire-casa-si-rufe|ingrijire-personala-si-cosmetice|petshop)/[a-z0-9-]+(?:/[a-z0-9-]+)?',
            html,
        )
    )
    return sorted(found)


def main() -> int:
    rp = urllib.robotparser.RobotFileParser()
    st_r, robots_txt = fetch_url("https://carrefour.ro/robots.txt")
    if st_r == 200 and robots_txt:
        rp.parse(robots_txt.splitlines())
    else:
        rp.parse([])

    root_url = "https://carrefour.ro/bacanie-carrefour"
    urls: list[str] = list(CURATED_GROCERY_CATEGORIES)
    if rp.can_fetch("PromoMAPSBot", root_url) and rp.can_fetch("*", root_url):
        st_root, html_root = fetch_url(root_url)
        print(f"Carrefour /bacanie-carrefour: HTTP {st_root} ({len(html_root)} chars)")
        if st_root == 200 and html_root:
            for u in discover_bacanie_subcategories(html_root):
                if u not in urls:
                    urls.append(u)

    now = datetime.now(timezone.utc)
    today = now.strftime("%Y-%m-%d")
    valid_to = (now + timedelta(days=2)).strftime("%Y-%m-%d")

    all_by_key: dict[str, dict[str, Any]] = {}
    scanned = 0
    for url in urls[:40]:
        if not (rp.can_fetch("PromoMAPSBot", url) and rp.can_fetch("*", url)):
            print(f"  SKIPPED (robots.txt): {url}")
            continue
        if scanned > 0:
            time.sleep(0.30)
        scanned += 1
        st, body = fetch_url(url)
        if st != 200 or not body:
            continue
        parsed = parse_carrefour_category_offers(body, url)
        if parsed:
            print(f"  {url} -> {len(parsed)} discounted grocery deals")
        for offer in parsed:
            k = offer["title"].lower()[:42]
            if k not in all_by_key:
                offer["valid_from"] = today
                offer["valid_to"] = valid_to
                all_by_key[k] = offer

    offers = list(all_by_key.values())
    offers.sort(key=lambda x: (-float(x["discount_pct"]), float(x["promo_price"])))
    out_path = DATA_DIR / "live_carrefour.json"
    out_path.write_text(json.dumps(offers, indent=2, ensure_ascii=False), "utf-8")
    print(f"Total unique live Carrefour grocery deals: {len(offers)} -> {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
