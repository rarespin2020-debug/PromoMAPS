#!/usr/bin/env python3
"""Fetch live Romania retail promotions from Kaufland and Auchan into scripts/auto_catalog/data."""
from __future__ import annotations

import json
import re
import subprocess
import sys
import time
import urllib.parse
import urllib.robotparser
from datetime import datetime, timezone
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
DATA_DIR = SCRIPT_DIR / "data"
DATA_DIR.mkdir(parents=True, exist_ok=True)

sys.path.insert(0, str(REPO_ROOT / "scripts"))
from promo_ingest.config import load_config
from promo_ingest.parse import category_for, parse_date
from promo_ingest.tv_ads import (
    _float_price,
    _https_url,
    parse_auchan_vtex_discounts,
    parse_kaufland_tv_offers,
    parse_lidl_featured_grid,
)

UA = "PromoMAPSBot/1.0 (+https://promomaps.web.app/support.html)"
_ROBOTS_CACHE: dict[str, urllib.robotparser.RobotFileParser] = {}

_NON_GROCERY_CLUTTER_PATTERNS = (
    r"\bglob\b", r"\bgloburi\b", r"\binstalati[ea]?\b", r"\binstalați[ea]?\b",
    r"\bdecoratiun", r"\bdecorațiun", r"\bcoronit", r"\bcoroniț", r"\bbrad artificial\b",
    r"\bjucari", r"\bjucări", r"\bplu[sș]\b", r"\bpapu[sș]", r"\bpăpu[sș]",
    r"\bcostum\b", r"\bmasca\b", r"\bmasc[aă]\b.*\bcarnaval", r"\bfelinar\b",
    r"\bfigurina\b", r"\bfigurin[aă]\b", r"\bghirland", r"\bbeteala\b", r"\bbeteal[aă]\b",
    r"\bcablu\s+hdmi\b", r"\bcablu\s+usb\b", r"\bbec\s+led\b", r"\bprelungitor\b",
    r"\bhusa\s+telefon\b", r"\bhus[aă]\s+telefon\b", r"\bcasti\b", r"\bc[aă][sș]ti\b",
    r"\bgeanta\s+voiaj\b", r"\btroler\b", r"\blanterna\b", r"\blantern[aă]\b",
)
_NON_GROCERY_CLUTTER_RE = re.compile("|".join(_NON_GROCERY_CLUTTER_PATTERNS), re.IGNORECASE)


def is_non_grocery_clutter(title: str) -> bool:
    """Return True if a title is seasonal decor, toys, or electronics clutter."""
    return bool(_NON_GROCERY_CLUTTER_RE.search(title or ""))


def append_loyalty_tag(title: str, loyalty_label: str | None) -> str:
    """Append '(cu <Label>)' once without duplicating existing tags."""
    clean = (title or "").strip()
    if not loyalty_label:
        return clean
    tag = f"(cu {loyalty_label})"
    if loyalty_label.lower() in clean.lower():
        return clean
    return f"{clean} {tag}".strip()


def select_grocery_focused_auchan(items: list[dict], limit: int = 180) -> list[dict]:
    """Filter out non-grocery clutter and maintain >= 75% grocery/household focus."""
    cleaned = [it for it in items if not is_non_grocery_clutter(it.get("title", ""))]
    groceries = [it for it in cleaned if it.get("category") in ("groceries", "pharmacy")]
    household = [it for it in cleaned if it.get("category") == "home_diy"]
    other = [it for it in cleaned if it.get("category") not in ("groceries", "pharmacy", "home_diy")]

    for bucket in (groceries, household, other):
        bucket.sort(key=lambda x: (-float(x.get("discount_pct") or 0), float(x.get("promo_price") or 0)))

    core = groceries + household
    # Cap non-core items to at most 20% of total (guaranteeing >= 80% >= 75% grocery/household)
    max_other = min(len(other), max(0, len(core) // 4))
    combined = core + other[:max_other]
    return combined[:limit]


def is_allowed_by_robots(url: str) -> bool:
    parsed = urllib.parse.urlsplit(url)
    origin = f"{parsed.scheme}://{parsed.netloc}"
    rp = _ROBOTS_CACHE.get(origin)
    if rp is None:
        rp = urllib.robotparser.RobotFileParser()
        st, body = fetch_url(f"{origin}/robots.txt", "text/plain", check_robots=False)
        if st == 200 and body:
            rp.parse(body.splitlines())
        else:
            rp.parse([])
        _ROBOTS_CACHE[origin] = rp
    return rp.can_fetch("PromoMAPSBot", url) and rp.can_fetch("*", url)


def fetch_url(url: str, accept: str = "*/*", check_robots: bool = True) -> tuple[int, str]:
    if check_robots and not is_allowed_by_robots(url):
        print(f"SKIPPED (disallowed by robots.txt): {url}")
        return 451, "Disallowed by robots.txt"
    proc = subprocess.run(
        [
            "curl", "-sS", "-L", "--max-time", "25",
            "-A", UA,
            "-H", f"Accept: {accept}",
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


def parse_all_kaufland_weekly(weekly_html: str, source_url: str):
    """Extract all discounted weekly offers from Kaufland's embedded categories JSON."""
    marker = '"categories":['
    idx = weekly_html.find(marker)
    if idx == -1:
        return []
    decoder = json.JSONDecoder()
    try:
        categories, _ = decoder.raw_decode(weekly_html, idx + len('"categories":'))
    except json.JSONDecodeError:
        return []
    out = []
    seen = set()
    for cat in categories:
        if not isinstance(cat, dict):
            continue
        for offer in cat.get("offers") or []:
            if not isinstance(offer, dict):
                continue
            klnr = str(offer.get("klNr") or "").strip()
            title = str(offer.get("title") or "").strip()
            subtitle = str(offer.get("subtitle") or "").replace("\n", " ").strip()
            unit = str(offer.get("unit") or "").strip()
            promo_price = _float_price(offer.get("price"))
            regular_price = _float_price(offer.get("oldPrice") or offer.get("formattedOldPrice"))
            if not title or not promo_price or promo_price <= 0:
                continue
            if not regular_price or regular_price <= promo_price:
                continue
            key = klnr or f"{title}:{promo_price}"
            if key in seen:
                continue
            seen.add(key)
            img = _https_url(
                source_url,
                offer.get("listImage")
                or (
                    offer.get("detailImages")[0]
                    if isinstance(offer.get("detailImages"), list) and offer.get("detailImages")
                    else None
                ),
            )
            if not img:
                continue
            try:
                vf = parse_date(offer.get("dateFrom"))
                vt = parse_date(offer.get("dateTo"))
            except ValueError:
                vf, vt = None, None
            parts = [title]
            if subtitle and subtitle.lower() not in title.lower():
                parts.append(subtitle)
            if unit and unit.lower() not in " ".join(parts).lower():
                parts.append(unit)
            full_title = " ".join(parts)
            if offer.get("loyaltyPrice") or offer.get("isLoyalty") or "kaufland-card" in source_url.lower():
                full_title = append_loyalty_tag(full_title, "Kaufland Card")
            disc = round((regular_price - promo_price) / regular_price * 100.0, 2)
            out.append({
                "klnr": klnr,
                "title": full_title,
                "product": title,
                "promo_price": round(promo_price, 2),
                "regular_price": round(regular_price, 2),
                "discount_pct": disc,
                "valid_from": vf.isoformat() if vf else None,
                "valid_to": vt.isoformat() if vt else None,
                "image_url": img,
                "source_url": source_url,
                "category": category_for(full_title),
            })
    return out


def main():
    cfg = load_config(REPO_ROOT / "sources.romania.json")
    by_slug = {c.slug: c for c in cfg.chains}
    result = {
        "fetched_at": datetime.now(timezone.utc).isoformat(),
        "kaufland_tv": [],
        "kaufland_weekly": [],
        "lidl": [],
        "auchan": [],
    }

    # 1. Kaufland TV + Weekly
    st_tv, body_tv = fetch_url(
        "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.kloffers.storeName=RO1000.json",
        "application/json",
    )
    st_wk, body_wk = fetch_url(
        "https://www.kaufland.ro/oferte/oferte-saptamanale/saptamana-curenta.html",
        "text/html",
    )
    print(f"Kaufland TV JSON: HTTP {st_tv} ({len(body_tv)} chars) | Weekly HTML: HTTP {st_wk} ({len(body_wk)} chars)")
    if st_tv == 200 and st_wk == 200:
        try:
            tv_json = json.loads(body_tv)
            _, tv_promos = parse_kaufland_tv_offers(
                tv_json,
                body_wk,
                chain=by_slug["kaufland-ro"],
                source_url="https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html",
                source_key="kaufland-ro-tv-offers",
            )
            result["kaufland_tv"] = [
                {
                    "title": p.title,
                    "product": p.product_name,
                    "promo_price": p.promo_price,
                    "regular_price": p.regular_price,
                    "valid_from": p.valid_from.isoformat() if p.valid_from else None,
                    "valid_to": p.valid_to.isoformat() if p.valid_to else None,
                    "image_url": p.image_url,
                    "source_url": p.source_url,
                    "category": p.category,
                }
                for p in tv_promos if p.image_url
            ]
        except Exception as e:
            print("  Kaufland TV parse err:", e)
    if st_wk == 200:
        wk_items = parse_all_kaufland_weekly(
            body_wk,
            "https://www.kaufland.ro/oferte/oferte-saptamanale/saptamana-curenta.html",
        )
        seen_kl = {it.get("klnr") or f"{it['title'].lower()}:{it['promo_price']}" for it in wk_items}
        # Merge additional public Kaufland weekly/weekend/card offer pages when active
        extra_kl_pages = (
            "https://www.kaufland.ro/oferte/oferte-de-weekend.html",
            "https://www.kaufland.ro/oferte/oferte-cu-kaufland-card.html",
        )
        for extra_url in extra_kl_pages:
            time.sleep(0.4)
            st_ex, body_ex = fetch_url(extra_url, "text/html")
            if st_ex == 200 and body_ex:
                for it in parse_all_kaufland_weekly(body_ex, extra_url):
                    k = it.get("klnr") or f"{it['title'].lower()}:{it['promo_price']}"
                    if k not in seen_kl:
                        seen_kl.add(k)
                        wk_items.append(it)
        # Also merge unique TV offers that carry valid images & prices
        for tv_it in result["kaufland_tv"]:
            k = f"{tv_it['title'].lower()}:{tv_it['promo_price']}"
            if k not in seen_kl and tv_it.get("regular_price") and tv_it["regular_price"] > tv_it["promo_price"]:
                seen_kl.add(k)
                wk_items.append(tv_it)
        result["kaufland_weekly"] = wk_items
    print(f"  Kaufland parsed: tv={len(result['kaufland_tv'])}, weekly_merged={len(result['kaufland_weekly'])}")

    # 2. Lidl home fallback
    st_lidl, body_lidl = fetch_url("https://www.lidl.ro/", "text/html")
    print(f"Lidl home: HTTP {st_lidl} ({len(body_lidl)} chars)")
    if st_lidl == 200:
        _, lidl_promos = parse_lidl_featured_grid(
            body_lidl,
            chain=by_slug["lidl-ro"],
            source_url="https://www.lidl.ro/",
            source_key="lidl-ro-tv-featured",
        )
        result["lidl"] = [
            {
                "title": p.title,
                "product": p.product_name,
                "promo_price": p.promo_price,
                "regular_price": p.regular_price,
                "valid_from": p.valid_from.isoformat() if p.valid_from else None,
                "valid_to": p.valid_to.isoformat() if p.valid_to else None,
                "image_url": p.image_url,
                "source_url": p.source_url,
                "category": p.category,
            }
            for p in lidl_promos if p.image_url
        ]
    print(f"  Lidl home parsed: {len(result['lidl'])}")

    # 3. Auchan Romania VTEX — paginated best discounts + grocery staple queries
    auchan_raw_items: list[dict] = []
    auchan_seen: set[str] = set()
    auchan_urls = [
        f"https://www.auchan.ro/api/catalog_system/pub/products/search?_from={start}&_to={start + 49}&O=OrderByBestDiscountDESC"
        for start in (0, 50, 100, 150, 200)
    ] + [
        "https://www.auchan.ro/api/catalog_system/pub/products/search?ft=cafea&_from=0&_to=39&O=OrderByBestDiscountDESC",
        "https://www.auchan.ro/api/catalog_system/pub/products/search?ft=detergent&_from=0&_to=39&O=OrderByBestDiscountDESC",
        "https://www.auchan.ro/api/catalog_system/pub/products/search?ft=lapte&_from=0&_to=39&O=OrderByBestDiscountDESC",
        "https://www.auchan.ro/api/catalog_system/pub/products/search?ft=ulei&_from=0&_to=39&O=OrderByBestDiscountDESC",
        "https://www.auchan.ro/api/catalog_system/pub/products/search?ft=ciocolata&_from=0&_to=39&O=OrderByBestDiscountDESC",
    ]
    for idx_u, auc_url in enumerate(auchan_urls):
        if idx_u > 0:
            time.sleep(0.5)
        st_auc, body_auc = fetch_url(auc_url, "application/json")
        if st_auc not in (200, 206):
            print(f"  Auchan page {idx_u + 1}: HTTP {st_auc} (skipped)")
            continue
        try:
            payload = json.loads(body_auc)
            if not isinstance(payload, list) or not payload:
                continue
            _, auc_promos = parse_auchan_vtex_discounts(
                payload,
                chain=by_slug["auchan-ro"],
                source_url="https://www.auchan.ro/cataloage",
                source_key="auchan-ro-best-discount",
            )
            for p in auc_promos:
                if not p.image_url:
                    continue
                key = p.title.strip().lower()[:40]
                if key in auchan_seen:
                    continue
                auchan_seen.add(key)
                disc = (
                    round((p.regular_price - p.promo_price) / p.regular_price * 100.0, 2)
                    if p.regular_price and p.regular_price > p.promo_price
                    else 0.0
                )
                auchan_raw_items.append({
                    "title": p.title,
                    "product": p.product_name,
                    "brand": p.brand,
                    "promo_price": p.promo_price,
                    "regular_price": p.regular_price,
                    "discount_pct": disc,
                    "image_url": p.image_url,
                    "source_url": p.source_url,
                    "category": p.category,
                })
        except Exception as e:
            print(f"  Auchan page {idx_u + 1} parse err:", e)
    result["auchan"] = select_grocery_focused_auchan(auchan_raw_items, limit=180)
    print(f"  Auchan parsed: raw_unique={len(auchan_raw_items)}, grocery_focused={len(result['auchan'])}")

    out_path = DATA_DIR / "live_sales_raw.json"
    out_path.write_text(json.dumps(result, indent=2, ensure_ascii=False), "utf-8")
    print(f"Saved raw live deals to {out_path}")


if __name__ == "__main__":
    main()
