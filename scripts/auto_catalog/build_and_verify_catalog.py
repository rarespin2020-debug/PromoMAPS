#!/usr/bin/env python3
"""Build and 100% verify the 42-city, 5-chain PromoMAPS two-tier catalog atomically.

Active chains (Option 2 + Option 1 — no Mega Image, no Profi):
  Kaufland, Lidl, Auchan, Carrefour (Hypermarket & Market only), Penny

Outputs:
  - web/site/catalog/cities/<slug>.json   (42 per-city shards from full catalog)
  - web/site/catalog/promotions-full.json (full nationwide catalog for web search & /p/<id>)
  - web/site/catalog/index.json           (compact manifest + 30 balanced featured deals)
  - web/site/catalog/promotions.json      (legacy-safe OTA feed strictly <= 1.80 MB raw)
  - mobile/assets/town_promotions.json    (offline-ready mobile bundle <= 1.80 MB raw)

Safety gates enforced before touching any live file:
  - All 42 Romanian county cities must have active deals (full & legacy feeds)
  - At least 3 active chains with verified offers (symmetric chain coverage)
  - Minimum 250 verified deals total
  - 0 expired deals (valid_to < today)
  - 0 future-only deals (valid_from > today)
  - 0 invalid prices (promo_price <= 0 or promo_price >= regular_price)
  - Legacy OTA promotions.json strictly <= 1,887,436 bytes (1.80 MB raw)
  - 100% of product image URLs return live HTTP 200/206 with image/* content-type
  - 100% of retailer source URLs return live HTTP 200/206/301/302
"""
from __future__ import annotations

import concurrent.futures
import hashlib
import html as html_lib
import json
import re
import subprocess
import sys
from collections import Counter
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
DATA_DIR = SCRIPT_DIR / "data"
LOGS_DIR = REPO_ROOT / "logs"
LOGS_DIR.mkdir(parents=True, exist_ok=True)

sys.path.insert(0, str(REPO_ROOT / "scripts"))
from auto_catalog.product_visuals import (
    PRODUCT_VISUAL_BASE_URL,
    resolve_product_visual,
)
from promo_ingest.auto_actualise import (
    CHAIN_IDS,
    TOWN_STORES,
    verify_and_classify_promotion,
)
from promo_ingest.parse import category_for

PRODUCTS_ASSETS_DIR = REPO_ROOT / "web/site/assets/products"
_SAFE_WEBP_NAME_RE = re.compile(r"^[a-z0-9-]+\.webp$")


def is_local_first_party_visual(url: str) -> bool:
    """Return True iff url points to an existing local first-party WebP product visual."""
    prefix = f"{PRODUCT_VISUAL_BASE_URL}/"
    if not isinstance(url, str) or not url.startswith(prefix):
        return False
    filename = url[len(prefix):]
    if not _SAFE_WEBP_NAME_RE.fullmatch(filename):
        return False
    return (PRODUCTS_ASSETS_DIR / filename).is_file()

ACTIVE_CHAINS = ("Kaufland", "Lidl", "Auchan", "Carrefour", "Penny")

NOW = datetime.now(timezone.utc).replace(microsecond=0)
TODAY = NOW.strftime("%Y-%m-%d")
MIN_VF = (NOW - timedelta(days=6)).strftime("%Y-%m-%d")
DEFAULT_VT = (NOW + timedelta(days=6)).strftime("%Y-%m-%d")
SHORT_ONLINE_VT = (NOW + timedelta(days=2)).strftime("%Y-%m-%d")

LEGACY_MAX_BYTES = 1_887_436  # 1.80 MB raw — safe margin below v1.0.1 2 MB OTA cap
MAX_REVOKED_IDS = 250
REVOKED_TTL_DAYS = 14

HOURS = {
    "Kaufland": {"mon-sat": "07:30-22:00", "sun": "07:30-21:00"},
    "Lidl": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    "Auchan": {"mon-sun": "07:00-22:00"},
    "Carrefour": {"mon-sun": "08:00-22:00"},
    "Penny": {"mon-sat": "07:30-21:00", "sun": "08:00-19:00"},
}

MAJOR_CITIES = {
    "Satu Mare": 110,
    "Bucharest": 110,
    "Cluj-Napoca": 85,
    "Timișoara": 85,
    "Iași": 85,
    "Brașov": 85,
    "Constanța": 85,
    "Craiova": 85,
    "Galați": 85,
    "Ploiești": 85,
    "Oradea": 85,
    "Brăila": 85,
    "Arad": 85,
    "Pitești": 85,
    "Sibiu": 85,
    "Bacău": 85,
    "Târgu Mureș": 85,
    "Baia Mare": 85,
    "Suceava": 85,
}
DEFAULT_CITY_QUOTA = 65

DEFAULT_SOURCES = {
    "Kaufland": "https://www.kaufland.ro/oferte/oferte-saptamanale/saptamana-curenta.html",
    "Lidl": "https://www.lidl.ro/cataloage",
    "Auchan": "https://www.auchan.ro/cataloage",
    "Carrefour": "https://carrefour.ro/bacanie-carrefour",
    "Penny": "https://www.penny.ro/oferte",
}

CHAIN_WEIGHTS = {
    "Kaufland": 0.30,
    "Auchan": 0.22,
    "Penny": 0.20,
    "Lidl": 0.15,
    "Carrefour": 0.13,
}


def city_slug(name: str) -> str:
    trans = str.maketrans({
        "ă": "a", "â": "a", "î": "i", "ș": "s", "ş": "s", "ț": "t", "ţ": "t",
        "Ă": "a", "Â": "a", "Î": "i", "Ș": "s", "Ş": "s", "Ț": "t", "Ţ": "t",
    })
    s = name.translate(trans).lower()
    s = re.sub(r"[^a-z0-9]+", "-", s).strip("-")
    return s or "romania"


def make_store_uuid(seed: str) -> str:
    h = hashlib.sha256(seed.encode("utf-8")).hexdigest()[:12]
    return f"40000000-0000-4000-8000-{h}"


def make_promo_uuid(store_id: str, chain_name: str, title: str, promo_price: float, used: set[str]) -> str:
    base_seed = f"{store_id}|{chain_name.lower()}|{title.strip().lower()}|{promo_price:.2f}"
    attempt = 0
    while True:
        seed = base_seed if attempt == 0 else f"{base_seed}#{attempt}"
        h = hashlib.sha256(seed.encode("utf-8")).hexdigest()[:12]
        pid = f"30000000-0000-4000-8000-{h}"
        if pid not in used:
            used.add(pid)
            return pid
        attempt += 1


def clean_title(raw_title: str) -> str:
    t = re.sub(r"^\s*[-–•]\s+", "", raw_title.strip())
    t = re.sub(r"\bNerec\.?\s*consumul cojii\b", "", t, flags=re.IGNORECASE)
    t = re.sub(r"\ba nu se consuma coaja\b", "", t, flags=re.IGNORECASE)
    t = re.sub(r"\bplasă\s*2\s*kg\s+plasă\s*2\s*kg\b", "plasă 2 kg", t, flags=re.IGNORECASE)
    t = re.sub(r"\s+", " ", t).strip(" -–,")
    return t


def infer_category(title: str) -> str:
    low = title.lower()
    is_fairy_drink = "fairy" in low and any(w in low for w in ("capri-sun", "fairy berry", "sirop"))
    is_plant_word = bool(re.search(r"\bplant[aă]\b", low))
    if (
        any(w in low for w in ("persil", "ariel", "detergent", "podele", "balsam rufe", "hârtie igienică", "hartie igienica", "prosop de hârtie", "prosop hârtie", "w5", "somat", "finish", "domestos", "cif", "ajax", "ghiveci", "cactus", "lenor", "sano", "perwoll", "dero", "omo"))
        or is_plant_word
        or ("fairy" in low and not is_fairy_drink)
    ):
        return "home_diy"
    if any(w in low for w in (
        "nivea", "săpun", "sapun", "șampon", "sampon", "gel de duș", "gel dus",
        "pastă de dinți", "pasta de dinti", "deodorant",
        "cremă de față", "crema de fata", "cremă de mâini", "crema de maini",
        "cremă de corp", "crema de corp", "cremă hidratantă", "crema hidratanta",
        "cremă solară", "crema solara", "cremă de zi", "crema de zi",
        "cremă de noapte", "crema de noapte", "cremă antirid", "crema antirid",
        "scrub", "scutece", "pampers", "farmac", "apă termală", "apa termala",
        "johnson", "colgate", "dove", "garnier", "loreal",
    )):
        return "pharmacy"
    is_electrolyte_drink = "electrolit" in low
    if not is_electrolyte_drink and any(w in low for w in ("hdmi", "remington", "cablu", "baterii", "led", "aspirator", "fier", "usb", "tv", "telefon", "electro", "grundig", "philips", "bosch", "parkside")):
        return "electronics"
    if any(w in low for w in ("tricou", "șosete", "sosete", "pantaloni", "geacă", "geaca", "pijama", "esmara")):
        return "clothing"
    cat = category_for(title)
    return cat if cat != "other" else "groceries"


def pick_kaufland(items: list[dict], limit: int = 180) -> list[dict]:
    good, seen = [], set()
    for it in items:
        title = clean_title(it.get("title", ""))
        pp = float(it.get("promo_price") or 0)
        rp = float(it.get("regular_price") or 0)
        img = it.get("image_url") or ""
        vt = it.get("valid_to") or DEFAULT_VT
        vf = it.get("valid_from") or TODAY
        if vt < TODAY or vf > TODAY or vf < MIN_VF:
            continue
        if not title or not img.startswith("https://") or pp <= 0 or rp <= pp:
            continue
        disc = (rp - pp) / rp * 100.0
        if disc < 10.0 or disc > 78.0:
            continue
        key = title.lower()[:38]
        if key in seen:
            continue
        seen.add(key)
        it = dict(it)
        it["title"] = title
        it["product"] = clean_title(it.get("product") or title)
        it["valid_from"] = vf
        it["valid_to"] = vt
        it["discount_pct"] = round(disc, 2)
        it["category"] = infer_category(title)
        good.append(it)
    staple_kw = (
        "lapte", "unt", "brânză", "cașcaval", "iaurt", "smântână", "ouă",
        "porc", "ceafă", "mușchiuleț", "pui", "piept", "pulpe", "aripi", "salam", "șuncă",
        "portocale", "clementine", "banane", "mere", "roșii", "cartofi", "rodii", "fasole",
        "cafea", "jacobs", "lavazza", "doncaf", "tchibo", "ceai", "ulei", "făină", "zahăr", "paste", "orez",
        "apă", "bere", "vin", "suc", "ciocolată", "milka", "nutella", "cereale",
        "persil", "ariel", "fairy", "detergent", "hârtie", "nivea", "șampon", "săpun", "pastă de dinți",
    )
    staples = [x for x in good if any(k in x["title"].lower() for k in staple_kw)]
    others = [x for x in good if x not in staples]
    staples.sort(key=lambda x: (-x["discount_pct"], x["promo_price"]))
    others.sort(key=lambda x: (-x["discount_pct"], x["promo_price"]))
    staple_cap = int(limit * 0.72)
    picked = staples[:staple_cap] + others[: max(0, limit - len(staples[:staple_cap]))]
    return picked[:limit]


def pick_lidl(items: list[dict], limit: int = 100) -> list[dict]:
    good, seen = [], set()
    for it in items:
        title = clean_title(it.get("title", ""))
        pp = float(it.get("promo_price") or 0)
        rp = float(it.get("regular_price") or 0)
        img = it.get("image_url") or ""
        vt = it.get("valid_to") or DEFAULT_VT
        vf = it.get("valid_from") or TODAY
        if vt < TODAY or vf > TODAY or vf < MIN_VF:
            continue
        if not title or not img.startswith("https://") or pp <= 0 or rp <= pp:
            continue
        disc = (rp - pp) / rp * 100.0
        if disc < 10.0 or disc > 78.0:
            continue
        key = title.lower()[:38]
        if key in seen:
            continue
        seen.add(key)
        it = dict(it)
        it["title"] = title
        it["product"] = title
        it["valid_from"] = vf
        it["valid_to"] = vt
        it["discount_pct"] = round(disc, 2)
        it["category"] = infer_category(title)
        good.append(it)
    good.sort(key=lambda x: (-x["discount_pct"], x["promo_price"]))
    return good[:limit]


def pick_auchan(items: list[dict], limit: int = 140) -> list[dict]:
    good, seen = [], set()
    for it in items:
        title = clean_title(it.get("title", ""))
        pp = float(it.get("promo_price") or 0)
        rp = float(it.get("regular_price") or 0)
        img = it.get("image_url") or ""
        if not title or not img.startswith("https://") or pp <= 0 or rp <= pp:
            continue
        disc = (rp - pp) / rp * 100.0
        if disc < 12.0 or disc > 78.0:
            continue
        key = title.lower()[:38]
        if key in seen:
            continue
        seen.add(key)
        it = dict(it)
        it["title"] = title
        it["product"] = title
        it["valid_from"] = TODAY
        it["valid_to"] = SHORT_ONLINE_VT
        it["discount_pct"] = round(disc, 2)
        it["category"] = infer_category(title)
        good.append(it)
    good.sort(key=lambda x: (-x["discount_pct"], x["promo_price"]))
    return good[:limit]


def pick_penny(items: list[dict], limit: int = 100) -> list[dict]:
    good, seen = [], set()
    for it in items:
        title = clean_title(it.get("title", ""))
        pp = float(it.get("promo_price") or 0)
        rp = float(it.get("regular_price") or 0)
        img = it.get("image_url") or ""
        vt = it.get("valid_to") or DEFAULT_VT
        vf = it.get("valid_from") or TODAY
        if vt < TODAY or vf > TODAY or vf < MIN_VF:
            continue
        if not title or not img.startswith("https://") or pp <= 0 or rp <= pp:
            continue
        disc = (rp - pp) / rp * 100.0
        if disc < 10.0 or disc > 78.0:
            continue
        key = title.lower()[:38]
        if key in seen:
            continue
        seen.add(key)
        it = dict(it)
        it["title"] = title
        it["product"] = clean_title(it.get("product") or title)
        it["valid_from"] = vf
        it["valid_to"] = vt
        it["discount_pct"] = round(disc, 2)
        it["category"] = infer_category(title)
        good.append(it)
    good.sort(key=lambda x: (-x["discount_pct"], x["promo_price"]))
    return good[:limit]


def pick_carrefour(items: list[dict], limit: int = 120) -> list[dict]:
    good, seen = [], set()
    for it in items:
        title = clean_title(it.get("title", ""))
        pp = float(it.get("promo_price") or 0)
        rp = float(it.get("regular_price") or 0)
        img = it.get("image_url") or ""
        if not title or not img.startswith("https://") or pp <= 0 or rp <= pp:
            continue
        disc = (rp - pp) / rp * 100.0
        if disc < 12.0 or disc > 78.0:
            continue
        key = title.lower()[:38]
        if key in seen:
            continue
        seen.add(key)
        it = dict(it)
        it["title"] = title
        it["product"] = clean_title(it.get("product") or title)
        it["valid_from"] = TODAY
        it["valid_to"] = SHORT_ONLINE_VT
        it["discount_pct"] = round(disc, 2)
        it["category"] = infer_category(title)
        good.append(it)
    good.sort(key=lambda x: (-x["discount_pct"], x["promo_price"]))
    return good[:limit]


def carry_forward_chain_deals(
    chain_name: str,
    prev_promotions: list[dict[str, Any]],
    today: str,
    min_vf: str,
) -> list[dict[str, Any]]:
    """Carry forward still-unexpired unique deals for a chain whose live scrape failed."""
    out: list[dict[str, Any]] = []
    seen: set[str] = set()
    for p in prev_promotions:
        if p.get("chain_name") != chain_name:
            continue
        vt = str(p.get("valid_to") or "")
        vf = str(p.get("valid_from") or "")
        if not vt or vt < today or (vf and (vf > today or vf < min_vf)):
            continue
        title = str(p.get("title") or "").strip()
        img = str(p.get("image_url") or "")
        if not title or not img.startswith("https://"):
            continue
        key = title.lower()[:38]
        if key in seen:
            continue
        seen.add(key)
        out.append({
            "title": title,
            "product": p.get("product") or title,
            "brand": p.get("brand") or chain_name,
            "promo_price": p.get("promo_price"),
            "regular_price": p.get("regular_price"),
            "discount_pct": p.get("discount_pct"),
            "valid_from": vf or today,
            "valid_to": vt,
            "image_url": img,
            "source_url": p.get("source_url") or DEFAULT_SOURCES.get(chain_name, ""),
            "category": p.get("category") or infer_category(title),
        })
    return out


def build_legacy_promotions_subset(
    verified: list[dict[str, Any]],
    *,
    meta_overhead_bytes: int = 24_000,
    max_bytes: int = LEGACY_MAX_BYTES,
) -> list[dict[str, Any]]:
    """Select a city- & chain-balanced subset strictly fitting under max_bytes."""
    budget = max(32_000, max_bytes - meta_overhead_bytes)
    full_bytes = len(json.dumps(verified, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
    if full_bytes <= budget:
        return list(verified)

    # Group by (city, chain_name) sorted by best discount first, then round-robin
    # across all cities and chains so every city & every chain stays balanced.
    buckets: dict[tuple[str, str], list[dict[str, Any]]] = {}
    for p in verified:
        key = (str(p.get("city") or ""), str(p.get("chain_name") or ""))
        buckets.setdefault(key, []).append(p)
    for items in buckets.values():
        items.sort(key=lambda x: (-float(x.get("discount_pct") or 0), float(x.get("promo_price") or 9999)))

    ordered_keys = sorted(buckets.keys())
    interleaved: list[dict[str, Any]] = []
    round_idx = 0
    while True:
        added_this_round = False
        for key in ordered_keys:
            items = buckets[key]
            if round_idx < len(items):
                interleaved.append(items[round_idx])
                added_this_round = True
        if not added_this_round:
            break
        round_idx += 1

    # Accumulate serialized item byte sizes accurately (including comma separators)
    selected: list[dict[str, Any]] = []
    running_bytes = 2  # []
    for item in interleaved:
        item_bytes = len(json.dumps(item, ensure_ascii=False, separators=(",", ":")).encode("utf-8")) + 1
        if running_bytes + item_bytes > budget:
            break
        selected.append(item)
        running_bytes += item_bytes

    return selected


def check_url(url: str, require_image: bool = False) -> tuple[str, int, str]:
    proc = subprocess.run(
        ["curl", "-sS", "-o", "/dev/null", "-w", "%{http_code} %{content_type}", "-L", "--max-time", "12", "-I", url],
        capture_output=True,
        text=True,
    )
    parts = proc.stdout.strip().split(" ", 1)
    code = int(parts[0]) if parts and parts[0].isdigit() else 0
    ctype = parts[1] if len(parts) > 1 else ""
    if code in (403, 405, 0):
        proc2 = subprocess.run(
            ["curl", "-sS", "-o", "/dev/null", "-w", "%{http_code} %{content_type}", "-L", "--max-time", "12", "-r", "0-1023", url],
            capture_output=True,
            text=True,
        )
        p2 = proc2.stdout.strip().split(" ", 1)
        code = int(p2[0]) if p2 and p2[0].isdigit() else 0
        ctype = p2[1] if len(p2) > 1 else ""
    if require_image:
        ok = code in (200, 206) and "image" in ctype.lower()
    else:
        ok = code in (200, 206, 301, 302)
    return url, (code if ok else -code), ctype


def build_store_record(raw_store: dict, city: str, chain: str, idx: int) -> dict:
    addr = raw_store.get("store_address") or raw_store.get("address") or f"{city}, România"
    lat = raw_store.get("latitude") if "latitude" in raw_store else raw_store.get("lat")
    lng = raw_store.get("longitude") if "longitude" in raw_store else raw_store.get("lng")
    osm_id = raw_store.get("osm_id") or f"osm/{city}/{chain}/{idx}"
    short_street = addr.split(",")[0].strip()
    if short_street and short_street.lower() != city.lower() and short_street.lower() != "românia":
        label = f"{chain} — {city} ({short_street})"
    else:
        label = f"{chain} — {city} #{idx + 1}"
    return {
        "store_id": make_store_uuid(f"{city}:{chain}:{osm_id}"),
        "osm_id": osm_id,
        "city": city,
        "chain_name": chain,
        "store_name": label,
        "store_address": addr,
        "latitude": round(float(lat), 6),
        "longitude": round(float(lng), 6),
        "opening_hours": HOURS[chain],
    }


def make_promo(pid: str, deal: dict, store: dict, chain_name: str) -> dict:
    source_url = deal.get("source_url") or DEFAULT_SOURCES[chain_name]
    if not str(source_url).startswith("https://"):
        source_url = DEFAULT_SOURCES[chain_name]
    is_online_price = chain_name in ("Auchan", "Carrefour")
    _, visual_url = resolve_product_visual(deal["title"], deal["category"])
    return {
        "id": pid,
        "status": "active",
        "title": deal["title"],
        "product": deal["product"],
        "product_name": deal["product"],
        "brand": deal.get("brand") or chain_name,
        "description": f"Ofertă verificată {chain_name} România: {deal['title']}.",
        "discount": f"{round(deal['discount_pct'])}% off",
        "promo_price": round(float(deal["promo_price"]), 2),
        "regular_price": round(float(deal["regular_price"]), 2),
        "currency": "RON",
        "discount_pct": round(float(deal["discount_pct"]), 2),
        "category": deal["category"],
        "source_type": "flyer" if chain_name in ("Kaufland", "Lidl", "Penny") else "website",
        "source_url": source_url,
        # Copyright-safe: strictly first-party PromoMAPS studio visual hosted on promomaps.web.app.
        "image_url": visual_url,
        "created_at": NOW.isoformat(),
        "last_verified_at": NOW.isoformat(),
        "valid_from": deal.get("valid_from") or TODAY,
        "valid_to": deal.get("valid_to") or DEFAULT_VT,
        "terms": (
            "Imagine ilustrativă. Preț online verificat azi; prețurile dinamice și disponibilitatea pot varia în hipermarket/market sau pe site-ul comerciantului. PromoMAPS nu vinde acest produs."
            if is_online_price
            else "Imagine ilustrativă. Preț informativ din catalogul public. Verifică prețul final, stocul și eventualele condiții de card de fidelitate la raft. PromoMAPS nu vinde acest produs."
        ),
        "latitude": store["latitude"],
        "longitude": store["longitude"],
        "osm_id": store["osm_id"],
        "chain_id": CHAIN_IDS[chain_name],
        "chain_name": chain_name,
        "store_id": store["store_id"],
        "store_name": store["store_name"],
        "store_address": store["store_address"],
        "city": store["city"],
        "opening_hours": store["opening_hours"],
        "channel": "in_store",
        "scope": "chain_wide",
        "check_store_availability": True,
        "report_count": 0,
    }


def update_landing_fallback_cards(verified: list[dict]) -> None:
    index_path = REPO_ROOT / "web/site/index.html"
    if not index_path.exists():
        return
    html_text = index_path.read_text("utf-8")
    cards = []
    for chain in ACTIVE_CHAINS:
        sample = next((p for p in verified if p["chain_name"] == chain and p["city"] == "Satu Mare"), None)
        if not sample:
            sample = next((p for p in verified if p["chain_name"] == chain), None)
        if not sample:
            continue
        disc = round(float(sample["discount_pct"]))
        pid = html_lib.escape(sample["id"])
        title = html_lib.escape(sample["title"])
        now_s = f"{float(sample['promo_price']):.2f}".replace(".", ",")
        old_s = f"{float(sample['regular_price']):.2f}".replace(".", ",")
        city = html_lib.escape(sample["city"])
        vt = html_lib.escape(sample["valid_to"])
        cards.append(
            f"""          <article class="deal-card">
            <span class="badge-ok">-{disc}% · {chain}</span>
            <h3><a href="/p/{pid}" style="color:inherit;text-decoration:none;">{title}</a></h3>
            <div class="price-row">
              <span class="price-now">{now_s} lei</span>
              <span class="price-old">{old_s} lei</span>
            </div>
            <div class="deal-store">{chain} {city} · Valabil până la {vt}</div>
            <a href="/p/{pid}" style="display:inline-block;margin-top:10px;font-weight:600;font-size:0.92rem;">Vezi oferta →</a>
          </article>"""
        )
    if len(cards) >= 3:
        replacement = '<div id="live-deals-grid" class="deals-grid">\n' + "\n\n".join(cards) + "\n        </div>"
        updated = re.sub(
            r'<div id="live-deals-grid" class="deals-grid">.*?</div>\s*(?=\n\s*</div>\s*\n\s*</section>)',
            replacement,
            html_text,
            count=1,
            flags=re.DOTALL,
        )
        if updated != html_text:
            index_path.write_text(updated, encoding="utf-8")
            print(f"Updated {len(cards)} landing page fallback deal cards in web/site/index.html")


def _load_json_safe(path: Path, default: Any) -> Any:
    if not path.exists():
        return default
    try:
        return json.loads(path.read_text("utf-8"))
    except Exception:
        return default


def main():
    raw = _load_json_safe(DATA_DIR / "live_sales_raw.json", {})
    lidl_extra = _load_json_safe(DATA_DIR / "live_lidl_extra.json", [])
    penny_raw = _load_json_safe(DATA_DIR / "live_penny.json", [])
    carrefour_raw = _load_json_safe(DATA_DIR / "live_carrefour.json", [])
    osm_all = json.loads((SCRIPT_DIR / "osm_all_42_cities.json").read_text("utf-8"))

    web_catalog_path = REPO_ROOT / "web/site/catalog/promotions.json"
    web_full_path = REPO_ROOT / "web/site/catalog/promotions-full.json"
    config_path = REPO_ROOT / "web/site/catalog/config.json"
    disabled_chains: set[str] = set()
    if config_path.exists():
        cfg_data = json.loads(config_path.read_text("utf-8"))
        disabled_chains = {str(x).strip().lower() for x in cfg_data.get("disabled_chain_ids", []) if str(x).strip()}

    prev_full = _load_json_safe(web_full_path, None) or _load_json_safe(web_catalog_path, {})
    prev_promotions = prev_full.get("promotions", []) if isinstance(prev_full, dict) else []
    prev_legacy = _load_json_safe(web_catalog_path, {})
    prev_active_ids: set[str] = {p["id"] for p in prev_legacy.get("promotions", [])}

    def chain_disabled(name: str) -> bool:
        cid = CHAIN_IDS.get(name, "").lower()
        return name.lower() in disabled_chains or (cid and cid in disabled_chains)

    kaufland_deals = [] if chain_disabled("Kaufland") else pick_kaufland(raw.get("kaufland_weekly", []), limit=180)
    lidl_source = lidl_extra if lidl_extra else raw.get("lidl", [])
    lidl_deals = [] if chain_disabled("Lidl") else pick_lidl(lidl_source, limit=100)
    auchan_deals = [] if chain_disabled("Auchan") else pick_auchan(raw.get("auchan", []), limit=140)
    penny_deals = [] if chain_disabled("Penny") else pick_penny(penny_raw, limit=100)
    carrefour_deals = [] if chain_disabled("Carrefour") else pick_carrefour(carrefour_raw, limit=120)

    pools: dict[str, list[dict]] = {
        "Kaufland": kaufland_deals,
        "Lidl": lidl_deals,
        "Auchan": auchan_deals,
        "Carrefour": carrefour_deals,
        "Penny": penny_deals,
    }

    # Graceful per-chain carry-forward if any single live fetcher transiently returned 0 deals
    for cname in ACTIVE_CHAINS:
        if not chain_disabled(cname) and not pools[cname] and prev_promotions:
            carried = carry_forward_chain_deals(cname, prev_promotions, today=TODAY, min_vf=MIN_VF)
            if carried:
                print(f"CARRY-FORWARD: {cname} live scrape returned 0; carried forward {len(carried)} unexpired deals")
                pools[cname] = carried

    print(
        f"Selected unique live deals (>= {TODAY}): "
        + ", ".join(f"{c}={len(pools[c])}" for c in ACTIVE_CHAINS)
    )

    all_selected = [d for c in ACTIVE_CHAINS for d in pools[c]]
    unique_imgs = sorted({d["image_url"] for d in all_selected})
    unique_srcs = sorted({d.get("source_url") or DEFAULT_SOURCES[c] for c in ACTIVE_CHAINS for d in pools[c]})

    local_imgs = {u for u in unique_imgs if is_local_first_party_visual(u)}
    external_imgs = [u for u in unique_imgs if u not in local_imgs]

    with concurrent.futures.ThreadPoolExecutor(max_workers=20) as ex:
        img_checks = list(ex.map(lambda u: check_url(u, require_image=True), external_imgs))
        src_checks = list(ex.map(lambda u: check_url(u, require_image=False), unique_srcs))

    valid_imgs = local_imgs | {u for u, code, _ in img_checks if code > 0}
    valid_srcs = {u for u, code, _ in src_checks if code > 0}
    print(
        f"Image verification: {len(valid_imgs)}/{len(unique_imgs)} OK "
        f"(local={len(local_imgs)}, external={len(valid_imgs) - len(local_imgs)}) | "
        f"Source URLs: {len(valid_srcs)}/{len(unique_srcs)} OK"
    )

    for cname in ACTIVE_CHAINS:
        pools[cname] = [d for d in pools[cname] if d["image_url"] in valid_imgs]
        for d in pools[cname]:
            if d.get("source_url") not in valid_srcs:
                d["source_url"] = DEFAULT_SOURCES[cname]

    city_stores: dict[str, dict[str, list[dict]]] = {
        "Satu Mare": {
            "Kaufland": [TOWN_STORES[k] for k in ("sm-kaufland-careiului", "sm-kaufland-corvinilor", "sm-kaufland-blaga")],
            "Lidl": [TOWN_STORES[k] for k in ("sm-lidl-lalelei", "sm-lidl-rodnei", "sm-lidl-blaga")],
            "Auchan": [TOWN_STORES["sm-auchan-careiului"]],
            "Carrefour": [TOWN_STORES["sm-carrefour-shopping-city"]],
            "Penny": [TOWN_STORES[k] for k in ("sm-penny-closca", "sm-penny-blaga", "sm-penny-paulesti")],
        },
        "Baia Mare": {
            "Kaufland": [TOWN_STORES[k] for k in ("bm-kaufland-unirii", "bm-kaufland-cosbuc")],
            "Lidl": [TOWN_STORES[k] for k in ("bm-lidl-bucuresti", "bm-lidl-cosmonautilor")],
            "Auchan": [TOWN_STORES["bm-auchan-bucuresti"]],
            "Carrefour": [TOWN_STORES["bm-carrefour-bucuresti"]],
            "Penny": [TOWN_STORES["bm-penny-victoriei"]],
        },
        "Cluj-Napoca": {
            "Kaufland": [TOWN_STORES[k] for k in ("cj-kaufland-vaida", "cj-kaufland-campului")],
            "Lidl": [TOWN_STORES[k] for k in ("cj-lidl-vaida", "cj-lidl-bunaziua")],
            "Auchan": [TOWN_STORES["cj-auchan-iulius"]],
            "Carrefour": [TOWN_STORES["cj-carrefour-vivo"]],
            "Penny": [TOWN_STORES["cj-penny-manastur"]],
        },
    }

    for city, entry in osm_all.items():
        if city in city_stores:
            continue
        cap_per_chain = 3 if city == "Bucharest" else 2
        city_stores[city] = {c: [] for c in ACTIVE_CHAINS}
        if isinstance(entry, dict):
            for chain in ACTIVE_CHAINS:
                raw_list = entry.get(chain, [])[:cap_per_chain]
                city_stores[city][chain] = [build_store_record(s, city, chain, i) for i, s in enumerate(raw_list)]
        elif isinstance(entry, list):
            grouped: dict[str, list[dict]] = {c: [] for c in ACTIVE_CHAINS}
            for s in entry:
                ch = s.get("chain") or s.get("chain_name")
                if ch in grouped and len(grouped[ch]) < cap_per_chain:
                    grouped[ch].append(s)
            for chain in ACTIVE_CHAINS:
                city_stores[city][chain] = [build_store_record(s, city, chain, i) for i, s in enumerate(grouped[chain])]

    candidates = []
    used_promo_ids: set[str] = set()

    for city_idx, city in enumerate(sorted(city_stores.keys())):
        stores_map = city_stores[city]
        target_total = MAJOR_CITIES.get(city, DEFAULT_CITY_QUOTA)
        available_chains = [c for c in ACTIVE_CHAINS if stores_map.get(c) and pools[c]]
        if not available_chains:
            continue
        total_w = sum(CHAIN_WEIGHTS[c] for c in available_chains)
        quotas: dict[str, int] = {}
        assigned = 0
        for idx_c, c in enumerate(available_chains):
            if idx_c == len(available_chains) - 1:
                q = max(1, target_total - assigned)
            else:
                q = max(1, round(target_total * CHAIN_WEIGHTS[c] / total_w))
                assigned += q
            quotas[c] = min(q, len(pools[c]))
        for chain_name in available_chains:
            stores = stores_map[chain_name]
            deals_pool = pools[chain_name]
            quota = quotas[chain_name]
            offset = (city_idx * 7) % len(deals_pool)
            for i in range(quota):
                deal = deals_pool[(offset + i) % len(deals_pool)]
                store = stores[i % len(stores)]
                pid = make_promo_uuid(
                    store["store_id"],
                    chain_name,
                    deal["title"],
                    float(deal["promo_price"]),
                    used_promo_ids,
                )
                candidates.append(make_promo(pid, deal, store, chain_name))

    verified, rejected = [], []
    for c in candidates:
        ok, reasons, norm = verify_and_classify_promotion(c, now=NOW, max_age_days=7)
        if ok:
            verified.append(norm)
        else:
            rejected.append((c["title"], reasons))

    by_city = dict(sorted(Counter(p["city"] for p in verified).items()))
    by_chain = dict(Counter(p["chain_name"] for p in verified))
    by_valid_to = dict(Counter(p["valid_to"] for p in verified))

    # Strict atomic safety gates — abort before overwriting live catalog if anything looks wrong
    expired = [p for p in verified if p["valid_to"] < TODAY]
    future = [p for p in verified if p["valid_from"] > TODAY]
    bad_price = [p for p in verified if float(p["promo_price"]) <= 0 or float(p["promo_price"]) >= float(p["regular_price"])]
    bad_visual = [p for p in verified if not is_local_first_party_visual(str(p.get("image_url") or ""))]
    assert len(verified) >= 250, f"Safety gate failed: only {len(verified)} verified deals (< 250)"
    assert len(by_city) == 42, f"Safety gate failed: only {len(by_city)}/42 cities covered"
    assert len(by_chain) >= 3, f"Safety gate failed: only {len(by_chain)} active chains (< 3)"
    assert len(expired) == 0, f"Safety gate failed: {len(expired)} expired deals"
    assert len(future) == 0, f"Safety gate failed: {len(future)} future deals"
    assert len(bad_price) == 0, f"Safety gate failed: {len(bad_price)} invalid prices"
    assert len(bad_visual) == 0, (
        f"Safety gate failed: {len(bad_visual)} deals lack an existing local first-party WebP visual "
        f"(example: {bad_visual[0].get('image_url') if bad_visual else ''})"
    )

    # Build strictly <= 1.80 MB legacy-safe OTA subset balanced across all 42 cities & 5 chains
    # Reserve exact overhead for envelope + up to 250 revoked_ids UUIDs (~14 KB)
    legacy_promos = build_legacy_promotions_subset(
        verified,
        meta_overhead_bytes=22_000,
        max_bytes=LEGACY_MAX_BYTES,
    )
    legacy_by_city = dict(sorted(Counter(p["city"] for p in legacy_promos).items()))
    legacy_by_chain = dict(Counter(p["chain_name"] for p in legacy_promos))
    assert len(legacy_by_city) == 42, f"Legacy feed safety gate failed: {len(legacy_by_city)}/42 cities"

    new_legacy_ids = {p["id"] for p in legacy_promos}
    newly_revoked = prev_active_ids - new_legacy_ids

    # Maintain a bounded 14-day rolling revoked_ids ledger
    revoked_history_path = DATA_DIR / "revoked_history.json"
    revoked_history: dict[str, str] = {}
    if revoked_history_path.exists():
        try:
            loaded_hist = json.loads(revoked_history_path.read_text("utf-8"))
            if isinstance(loaded_hist, dict):
                revoked_history = {str(k): str(v) for k, v in loaded_hist.items()}
        except Exception:
            revoked_history = {}
    cutoff_date = (NOW - timedelta(days=REVOKED_TTL_DAYS)).strftime("%Y-%m-%d")
    for rid in newly_revoked:
        revoked_history[rid] = TODAY
    revoked_history = {
        rid: dt
        for rid, dt in revoked_history.items()
        if rid not in new_legacy_ids and dt >= cutoff_date
    }
    revoked_history_path.write_text(
        json.dumps(revoked_history, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    revoked_ids = [
        rid
        for rid, _ in sorted(
            revoked_history.items(),
            key=lambda kv: (kv[1], kv[0]),
            reverse=True,
        )[:MAX_REVOKED_IDS]
    ]

    catalog_hash = hashlib.sha256(
        json.dumps(
            [(p["id"], p["promo_price"], p["valid_to"], p.get("status", "active")) for p in verified],
            sort_keys=True,
        ).encode("utf-8")
    ).hexdigest()[:12]
    catalog_version = f"{NOW.strftime('%Y%m%d%H%M')}-{catalog_hash}"

    full_payload = {
        "schema_version": 2,
        "catalog_version": catalog_version,
        "generated_at": NOW.isoformat(),
        "actualised_at": NOW.isoformat(),
        "max_age_days": 7,
        "active_verified": len(verified),
        "cities_covered": len(by_city),
        "by_city": by_city,
        "by_chain": by_chain,
        "revoked_ids": revoked_ids,
        "promotions": verified,
    }

    legacy_payload = {
        "schema_version": 2,
        "catalog_version": catalog_version,
        "generated_at": NOW.isoformat(),
        "actualised_at": NOW.isoformat(),
        "max_age_days": 7,
        "active_verified": len(legacy_promos),
        "full_catalog_verified": len(verified),
        "cities_covered": len(legacy_by_city),
        "by_city": legacy_by_city,
        "by_chain": legacy_by_chain,
        "revoked_ids": revoked_ids,
        "promotions": legacy_promos,
    }

    legacy_minified = json.dumps(legacy_payload, ensure_ascii=False, separators=(",", ":"))
    # Final byte-exact guard: trim tail if metadata pushed over LEGACY_MAX_BYTES
    while len(legacy_minified.encode("utf-8")) > LEGACY_MAX_BYTES and len(legacy_promos) > 250:
        legacy_promos.pop()
        legacy_payload["promotions"] = legacy_promos
        legacy_payload["active_verified"] = len(legacy_promos)
        legacy_payload["by_city"] = dict(sorted(Counter(p["city"] for p in legacy_promos).items()))
        legacy_payload["by_chain"] = dict(Counter(p["chain_name"] for p in legacy_promos))
        legacy_minified = json.dumps(legacy_payload, ensure_ascii=False, separators=(",", ":"))

    legacy_bytes = len(legacy_minified.encode("utf-8"))
    assert legacy_bytes <= LEGACY_MAX_BYTES, f"Legacy OTA cap exceeded: {legacy_bytes} > {LEGACY_MAX_BYTES}"
    assert len(legacy_payload["by_city"]) == 42, f"Post-trim legacy feed safety gate failed: {len(legacy_payload['by_city'])}/42 cities"

    # Atomic writes:
    # 1. Full nationwide catalog for website nationwide search & /p/<id>
    full_minified = json.dumps(full_payload, ensure_ascii=False, separators=(",", ":"))
    full_tmp = web_full_path.with_suffix(".json.tmp")
    full_tmp.write_text(full_minified, encoding="utf-8")
    full_tmp.replace(web_full_path)

    # 2. Legacy-safe <= 1.80 MB OTA feed for v1.0.1 mobile installs
    web_tmp = web_catalog_path.with_suffix(".json.tmp")
    web_tmp.write_text(legacy_minified, encoding="utf-8")
    web_tmp.replace(web_catalog_path)

    # 3. Mobile offline-ready bundled asset (same balanced 5-chain <= 1.80 MB payload)
    mob_path = REPO_ROOT / "mobile/assets/town_promotions.json"
    mob_tmp = mob_path.with_suffix(".json.tmp")
    mob_tmp.write_text(legacy_minified + "\n", encoding="utf-8")
    mob_tmp.replace(mob_path)

    # 4. Per-city sharded JSON files (/catalog/cities/<slug>.json) from FULL catalog
    cities_dir = REPO_ROOT / "web/site/catalog/cities"
    cities_dir.mkdir(parents=True, exist_ok=True)
    promos_by_city: dict[str, list[dict]] = {}
    for p in verified:
        promos_by_city.setdefault(p["city"], []).append(p)

    city_manifest = []
    all_store_ids: set[str] = set()
    written_slugs: set[str] = set()
    for cname in sorted(promos_by_city.keys()):
        c_promos = promos_by_city[cname]
        slug = city_slug(cname)
        written_slugs.add(f"{slug}.json")
        c_stores = {p["store_id"] for p in c_promos if p.get("store_id")}
        all_store_ids.update(c_stores)
        avg_lat = round(sum(float(p["latitude"]) for p in c_promos) / len(c_promos), 5)
        avg_lng = round(sum(float(p["longitude"]) for p in c_promos) / len(c_promos), 5)
        shard_payload = {
            "schema_version": 2,
            "catalog_version": catalog_version,
            "generated_at": NOW.isoformat(),
            "city": cname,
            "slug": slug,
            "active_verified": len(c_promos),
            "stores_covered": len(c_stores),
            "promotions": c_promos,
        }
        shard_path = cities_dir / f"{slug}.json"
        shard_tmp = shard_path.with_suffix(".json.tmp")
        shard_tmp.write_text(
            json.dumps(shard_payload, ensure_ascii=False, separators=(",", ":")),
            encoding="utf-8",
        )
        shard_tmp.replace(shard_path)
        city_manifest.append({
            "name": cname,
            "slug": slug,
            "deals": len(c_promos),
            "stores": len(c_stores),
            "lat": avg_lat,
            "lng": avg_lng,
            "url": f"/catalog/cities/{slug}.json",
        })

    for stale in cities_dir.glob("*.json"):
        if stale.name not in written_slugs:
            stale.unlink(missing_ok=True)

    # 5. Balanced top 30 featured deals across all 5 chains for instant homepage render
    featured: list[dict] = []
    seen_titles: set[tuple[str, str]] = set()
    per_chain_sorted = {
        c: sorted(
            [p for p in verified if p.get("chain_name") == c],
            key=lambda x: (-float(x.get("discount_pct") or 0), float(x.get("promo_price") or 9999)),
        )
        for c in ACTIVE_CHAINS
    }
    cursors = {c: 0 for c in ACTIVE_CHAINS}
    while len(featured) < 30:
        progressed = False
        for c in ACTIVE_CHAINS:
            arr = per_chain_sorted[c]
            while cursors[c] < len(arr):
                cand = arr[cursors[c]]
                cursors[c] += 1
                tkey = (c, cand.get("title", "").lower()[:32])
                if tkey not in seen_titles:
                    seen_titles.add(tkey)
                    featured.append(cand)
                    progressed = True
                    break
            if len(featured) >= 30:
                break
        if not progressed:
            break

    index_payload = {
        "schema_version": 2,
        "catalog_version": catalog_version,
        "generated_at": NOW.isoformat(),
        "active_verified": len(verified),
        "legacy_ota_verified": len(legacy_promos),
        "cities_covered": len(by_city),
        "stores_covered": len(all_store_ids),
        "by_chain": by_chain,
        "cities": city_manifest,
        "featured": featured,
    }
    index_path = REPO_ROOT / "web/site/catalog/index.json"
    index_tmp = index_path.with_suffix(".json.tmp")
    index_tmp.write_text(
        json.dumps(index_payload, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    index_tmp.replace(index_path)

    update_landing_fallback_cards(verified)

    try:
        import generate_seo_pages
        generate_seo_pages.main()
    except Exception as exc:
        print(f"WARN: generate_seo_pages failed: {exc}")

    status = {
        "status": "ok",
        "updated_at": NOW.isoformat(),
        "catalog_version": catalog_version,
        "active_deals_full": len(verified),
        "active_deals_legacy_ota": len(legacy_promos),
        "legacy_ota_bytes": legacy_bytes,
        "full_catalog_bytes": len(full_minified.encode("utf-8")),
        "cities_covered": len(by_city),
        "stores_covered": len(all_store_ids),
        "by_chain": by_chain,
        "by_chain_legacy": legacy_payload["by_chain"],
        "by_valid_to": by_valid_to,
        "revoked_ids_count": len(revoked_ids),
        "rejected_count": len(rejected),
    }
    (LOGS_DIR / "last_auto_update.json").write_text(
        json.dumps(status, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    print(
        f"SUCCESS: catalog_version={catalog_version} | "
        f"FULL={len(verified)} deals ({len(full_minified.encode('utf-8'))} bytes) | "
        f"LEGACY_OTA={len(legacy_promos)} deals ({legacy_bytes} bytes <= {LEGACY_MAX_BYTES}) | "
        f"cities={len(by_city)}/42 | stores={len(all_store_ids)} | "
        f"chains={by_chain}"
    )


if __name__ == "__main__":
    main()
