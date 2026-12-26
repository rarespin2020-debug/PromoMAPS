#!/usr/bin/env python3
"""Harvest verified OpenStreetMap store locations for Carrefour & Penny across Romania.

Policy:
  - Carrefour: Hypermarket & Carrefour Market ONLY (strictly excludes Carrefour Express / Contact / convenience)
  - Penny: PENNY / Penny Market supermarkets ONLY (excludes warehouses / cafes / construction)
  - Polite single Overpass API query with proper User-Agent and mirror fallback
  - Merges cleanly into scripts/auto_catalog/osm_all_42_cities.json and mobile/assets/verified_stores.json
"""

from __future__ import annotations

import json
import math
import subprocess
import sys
import time
import urllib.parse
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
OSM_FILE = SCRIPT_DIR / "osm_all_42_cities.json"
CACHE_FILE = SCRIPT_DIR / "data/osm_carrefour_penny_raw.json"
VERIFIED_STORES_FILE = REPO_ROOT / "mobile/assets/verified_stores.json"

OVERPASS_ENDPOINTS = (
    "https://overpass-api.de/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
)

BAD_NAME_TOKENS = (
    "șantier",
    "santier",
    "depozit",
    "logistic",
    "construction",
    "desfiintare",
    "desființare",
    "parcare",
    "parking",
    "grill",
    "bistro",
    "farmac",
    "atm",
    "bancomat",
    "easybox",
    "locker",
)

CARREFOUR_EXCLUDED_TOKENS = (
    "express",
    "contact",
    "supeco",
    "bringo",
    "cafe",
    "cafenea",
)


def _norm(value: Any) -> str:
    return str(value or "").strip().lower()


def filter_carrefour_osm_store(tags: dict[str, Any]) -> bool:
    """Return True iff OSM tags represent a Carrefour Hypermarket or Carrefour Market."""
    shop = _norm(tags.get("shop"))
    if shop not in ("supermarket", "department_store", "hypermarket", "mall", ""):
        return False
    if shop == "convenience":
        return False
    if tags.get("amenity") or _norm(tags.get("building")) in ("warehouse", "construction"):
        return False

    name = _norm(tags.get("name"))
    brand = _norm(tags.get("brand"))
    operator = _norm(tags.get("operator"))
    combined = f"{name} {brand} {operator}"

    if "carrefour" not in combined:
        return False
    if any(tok in combined for tok in CARREFOUR_EXCLUDED_TOKENS):
        return False
    if any(tok in combined for tok in BAD_NAME_TOKENS):
        return False
    if not shop:
        return False
    return True


def filter_penny_osm_store(tags: dict[str, Any]) -> bool:
    """Return True iff OSM tags represent a PENNY / Penny Market grocery store."""
    shop = _norm(tags.get("shop"))
    if shop not in ("supermarket", "discount", "variety_store"):
        return False
    if tags.get("amenity") or _norm(tags.get("building")) in ("warehouse", "construction"):
        return False

    name = _norm(tags.get("name"))
    brand = _norm(tags.get("brand"))
    operator = _norm(tags.get("operator"))
    combined = f"{name} {brand} {operator}"

    if "penny" not in combined:
        return False
    if any(tok in combined for tok in BAD_NAME_TOKENS):
        return False
    return True


def haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    r = 6371.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def format_osm_address(tags: dict[str, Any], city: str) -> str:
    street = str(tags.get("addr:street") or "").strip()
    number = str(tags.get("addr:housenumber") or "").strip()
    if street and number:
        return f"{street} {number}, {city}"
    if street:
        return f"{street}, {city}"
    return city


def city_centroids(osm_data: dict[str, Any]) -> dict[str, tuple[float, float]]:
    centroids: dict[str, tuple[float, float]] = {}
    for city, entry in osm_data.items():
        lats, lngs = [], []
        if isinstance(entry, dict):
            stores_iter = [st for stores in entry.values() if isinstance(stores, list) for st in stores]
        elif isinstance(entry, list):
            stores_iter = entry
        else:
            continue
        for st in stores_iter:
            if not isinstance(st, dict):
                continue
            lat = st.get("latitude") if "latitude" in st else st.get("lat")
            lng = st.get("longitude") if "longitude" in st else st.get("lng")
            if isinstance(lat, (int, float)) and isinstance(lng, (int, float)):
                lats.append(float(lat))
                lngs.append(float(lng))
        if lats and lngs:
            centroids[city] = (sum(lats) / len(lats), sum(lngs) / len(lngs))
    return centroids


def query_overpass() -> list[dict[str, Any]]:
    # Exact tag matches use Overpass's B-tree index and complete in ~2-4 seconds
    # (unlike full-bbox case-insensitive regex scans which time out on shared mirrors).
    query = """
[out:json][timeout:45][bbox:43.6,20.2,48.3,29.8];
(
  nwr["brand:wikidata"="Q217599"];
  nwr["brand:wikidata"="Q2689639"];
  nwr["brand:wikidata"="Q284688"];
  nwr["brand"="Carrefour"];
  nwr["brand"="Carrefour Market"];
  nwr["brand"="PENNY"];
  nwr["brand"="PENNY."];
  nwr["brand"="Penny"];
  nwr["brand"="Penny Market"];
  nwr["name"="Carrefour"];
  nwr["name"="Carrefour Market"];
  nwr["name"="PENNY"];
  nwr["name"="PENNY."];
  nwr["name"="Penny"];
  nwr["name"="Penny Market"];
);
out center tags;
""".strip()
    encoded = urllib.parse.urlencode({"data": query})
    last_err = ""
    for attempt in range(2):
        for endpoint in OVERPASS_ENDPOINTS:
            proc = subprocess.run(
                [
                    "curl",
                    "-sS",
                    "--max-time",
                    "55",
                    "-A",
                    "PromoMAPS-Catalog-Harvester/1.0 (https://promomaps.web.app)",
                    "--data",
                    encoded,
                    endpoint,
                ],
                capture_output=True,
                text=True,
            )
            if proc.returncode == 0 and proc.stdout.strip().startswith("{"):
                try:
                    payload = json.loads(proc.stdout)
                    elements = payload.get("elements")
                    if isinstance(elements, list) and elements:
                        CACHE_FILE.parent.mkdir(parents=True, exist_ok=True)
                        CACHE_FILE.write_text(json.dumps(elements, ensure_ascii=False), "utf-8")
                        print(f"Overpass {endpoint} returned {len(elements)} raw elements")
                        return elements
                except json.JSONDecodeError as exc:
                    last_err = f"{endpoint}: JSON decode error ({exc})"
            else:
                snippet = (proc.stdout[:180] or proc.stderr[:180]).replace("\n", " ")
                last_err = f"{endpoint}: rc={proc.returncode} {snippet}"
        if attempt == 0:
            time.sleep(8)
    raise RuntimeError(f"All Overpass endpoints failed: {last_err}")


def dedupe_nearby(stores: list[dict[str, Any]], min_dist_km: float = 0.2) -> list[dict[str, Any]]:
    # Prefer stores with street address + Hypermarket over Market
    def score(st: dict[str, Any]) -> tuple[int, int, int]:
        has_street = 1 if "," in st["store_address"] else 0
        is_hyper = 0 if "market" in st["name"].lower() and st["chain_name"] == "Carrefour" else 1
        is_way = 1 if st["osm_id"].startswith("way:") else 0
        return (is_hyper, has_street, is_way)

    ranked = sorted(stores, key=score, reverse=True)
    kept: list[dict[str, Any]] = []
    for cand in ranked:
        if any(
            haversine_km(cand["latitude"], cand["longitude"], k["latitude"], k["longitude"])
            < min_dist_km
            for k in kept
        ):
            continue
        kept.append(cand)
    return kept


def merge_verified_stores_asset(osm_data: dict[str, Any]) -> int:
    if not VERIFIED_STORES_FILE.exists():
        return 0
    doc = json.loads(VERIFIED_STORES_FILE.read_text("utf-8"))
    stores = doc.get("stores", [])
    existing_keys = {
        (s.get("chain_name"), s.get("city"), round(float(s.get("latitude", 0)), 4), round(float(s.get("longitude", 0)), 4))
        for s in stores
    }
    added = 0
    for city, entry in osm_data.items():
        if isinstance(entry, dict):
            cand_pairs = [(chain, st) for chain in ("Carrefour", "Penny") for st in entry.get(chain, [])[:4]]
        elif isinstance(entry, list):
            cand_pairs = [
                (st.get("chain") or st.get("chain_name"), st)
                for st in entry
                if (st.get("chain") or st.get("chain_name")) in ("Carrefour", "Penny")
            ]
        else:
            continue
        for chain, st in cand_pairs:
            lat = st.get("latitude") if "latitude" in st else st.get("lat")
            lng = st.get("longitude") if "longitude" in st else st.get("lng")
            addr = st.get("store_address") or st.get("address") or city
            key = (chain, city, round(float(lat), 4), round(float(lng), 4))
            if key in existing_keys:
                continue
            existing_keys.add(key)
            osm_id = str(st["osm_id"]).replace("way:", "osm-w").replace("node:", "osm-n").replace("relation:", "osm-r")
            stores.append({
                "id": osm_id,
                "name": st["name"],
                "chain_name": chain,
                "shop_type": "supermarket",
                "address": addr,
                "city": city,
                "latitude": float(lat),
                "longitude": float(lng),
                "source": "OpenStreetMap",
            })
            added += 1
    doc["stores"] = stores
    VERIFIED_STORES_FILE.write_text(
        json.dumps(doc, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return added


def main() -> int:
    osm_data = json.loads(OSM_FILE.read_text("utf-8"))
    centroids = city_centroids(osm_data)
    elements = query_overpass()

    per_city: dict[str, dict[str, list[dict[str, Any]]]] = {
        city: {"Carrefour": [], "Penny": []} for city in centroids
    }

    carrefour_raw = 0
    penny_raw = 0

    for el in elements:
        tags = el.get("tags") or {}
        if filter_carrefour_osm_store(tags):
            chain = "Carrefour"
            carrefour_raw += 1
        elif filter_penny_osm_store(tags):
            chain = "Penny"
            penny_raw += 1
        else:
            continue

        lat = el.get("lat") if "lat" in el else (el.get("center") or {}).get("lat")
        lng = el.get("lon") if "lon" in el else (el.get("center") or {}).get("lon")
        if lat is None or lng is None:
            continue
        lat_f = round(float(lat), 6)
        lng_f = round(float(lng), 6)

        best_city = None
        best_dist = 1e9
        for city, (clat, clng) in centroids.items():
            d = haversine_km(lat_f, lng_f, clat, clng)
            limit = 22.0 if city == "Bucharest" else 16.0
            if d <= limit and d < best_dist:
                best_dist = d
                best_city = city
        if best_city is None:
            continue

        osm_id = f"{el.get('type', 'node')}:{el.get('id')}"
        raw_name = str(tags.get("name") or chain).strip()
        per_city[best_city][chain].append({
            "chain_name": chain,
            "city": best_city,
            "name": raw_name,
            "store_address": format_osm_address(tags, best_city),
            "latitude": lat_f,
            "longitude": lng_f,
            "osm_id": osm_id,
        })

    c_cities = 0
    p_cities = 0
    c_total = 0
    p_total = 0
    for city, chains in per_city.items():
        c_list = dedupe_nearby(chains["Carrefour"])[:8]
        p_list = dedupe_nearby(chains["Penny"])[:8]
        existing_entry = osm_data[city]
        if isinstance(existing_entry, dict):
            existing_entry["Carrefour"] = c_list
            existing_entry["Penny"] = p_list
        elif isinstance(existing_entry, list):
            kept_existing = [
                st for st in existing_entry
                if (st.get("chain") or st.get("chain_name")) not in ("Carrefour", "Penny")
            ]
            for st in c_list + p_list:
                kept_existing.append({
                    "chain": st["chain_name"],
                    "name": st["name"],
                    "address": st["store_address"],
                    "lat": st["latitude"],
                    "lng": st["longitude"],
                    "osm_id": st["osm_id"],
                    "city": city,
                })
            osm_data[city] = kept_existing
        if c_list:
            c_cities += 1
            c_total += len(c_list)
        if p_list:
            p_cities += 1
            p_total += len(p_list)

    OSM_FILE.write_text(
        json.dumps(osm_data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    added_mobile = merge_verified_stores_asset(osm_data)

    print(
        f"Filtered Romania-wide: Carrefour={carrefour_raw}, Penny={penny_raw}\n"
        f"Matched into 39 OSM cities (+3 TOWN_STORES = 42): "
        f"Carrefour={c_total} stores in {c_cities}/39 cities (+3 = {c_cities+3}/42), "
        f"Penny={p_total} stores in {p_cities}/39 cities (+3 = {p_cities+3}/42)\n"
        f"Added {added_mobile} verified stores to mobile/assets/verified_stores.json"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
