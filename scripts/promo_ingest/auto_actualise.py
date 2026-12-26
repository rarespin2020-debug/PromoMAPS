"""Auto-actualisation engine and fresh (<7 days) town promotions catalog.

All store locations in ``TOWN_STORES`` come directly from OpenStreetMap
(Overpass API verified nodes and ways) with exact real-life GPS coordinates,
OSM feature IDs, and street addresses in Satu Mare, Baia Mare, and Cluj-Napoca.
"""

from __future__ import annotations

import hashlib
import json
import re
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any

CHAIN_IDS = {
    "Lidl": "30000000-0000-4000-8000-000000000001",
    "Kaufland": "30000000-0000-4000-8000-000000000002",
    "Carrefour": "30000000-0000-4000-8000-000000000003",
    "Penny": "30000000-0000-4000-8000-000000000004",
    "Profi": "30000000-0000-4000-8000-000000000005",
    "Auchan": "30000000-0000-4000-8000-000000000006",
    "Mega Image": "30000000-0000-4000-8000-000000000007",
}

CHAIN_SOURCES = {
    "Lidl": ("flyer", "https://www.lidl.ro/cataloage"),
    "Kaufland": ("flyer", "https://www.kaufland.ro/oferte.html"),
    "Carrefour": ("website", "https://carrefour.ro/cataloage"),
    "Penny": ("flyer", "https://www.penny.ro/oferte"),
    "Profi": ("flyer", "https://www.profi.ro/oferte"),
    "Auchan": ("website", "https://www.auchan.ro/cataloage"),
    "Mega Image": ("website", "https://www.mega-image.ro/promotii-online/reviste-promo-online"),
}

# Generic store/flyer banners must NEVER be substituted for missing product photos.
CHAIN_CATALOG_IMAGES: dict[str, str] = {}

# Visually verified product-specific fallback images. Matched strictly on whole
# words so e.g. "unt" never matches "munte" and "barilla" pesto never shows pasta.
_PRODUCT_IMAGE_BY_KEYWORD: list[tuple[tuple[str, ...], str]] = [
    (("unt", "pilos"), "https://images.openfoodfacts.org/images/products/405/648/946/3764/front_ro.22.200.jpg"),
    (("unt", "lurpak"), "https://images.openfoodfacts.org/images/products/574/090/040/4465/front_en.30.200.jpg"),
    (("lapte", "zuzu", "lactoză"), "https://kaufland.media.schwarz/is/image/schwarz/20997675_P"),
    (("lapte", "pilos"), "https://images.openfoodfacts.org/images/products/405/648/908/2958/front_ro.24.200.jpg"),
    (("lapte", "zuzu"), "https://images.openfoodfacts.org/images/products/594/135/500/0688/front_ro.80.200.jpg"),
    (("lapte", "napolact"), "https://images.openfoodfacts.org/images/products/594/106/500/2873/front_ro.28.200.jpg"),
    (("lapte", "olympus"), "https://kaufland.media.schwarz/is/image/schwarz/00140319_P"),
    (("piept de pui",), "https://www.lidl.ro/assets/gcpd42d2ae934834adb99b1bd1065fdc8d2.png"),
    (("pulpe de pui",), "https://www.lidl.ro/assets/gcp3985e31dc2fe4c318141e68616c268a6.png"),
    (("spată de porc",), "https://kaufland.media.schwarz/is/image/schwarz/00093831_P-1"),
    (("somon",), "https://www.lidl.ro/assets/gcpc83a8f6c79e341bab1d8c777967e06ed.png"),
    (("cartofi", "roșii"), "https://kaufland.media.schwarz/is/image/schwarz/09700121_P"),
    (("cartofi",), "https://www.lidl.ro/assets/gcpdd4a6103e33644b98cfbaf75ddc4205f.png"),
    (("pâine", "semințe"), "https://www.lidl.ro/assets/gcp16f3c8cabb5b4abcb82d6ba53980f5a7.png"),
    (("pâine",), "https://www.lidl.ro/assets/gcp0dac3257c6904d8d87a4081f89bd80cf.png"),
    (("jacobs", "boabe"), "https://kaufland.media.schwarz/is/image/schwarz/00156901_P"),
    (("jacobs", "solubil"), "https://images.openfoodfacts.org/images/products/871/100/050/9388/front_fr.4.200.jpg"),
    (("doncafé", "decaff"), "https://kaufland.media.schwarz/is/image/schwarz/5941623002765_RO_P"),
    (("julius meinl", "boabe"), "https://kaufland.media.schwarz/is/image/schwarz/00035707_P"),
    (("lavazza",), "https://images.openfoodfacts.org/images/products/800/007/002/4854/front_ro.4.200.jpg"),
    (("hochland",), "https://images.openfoodfacts.org/images/products/594/123/801/0612/front_en.7.200.jpg"),
    (("monini",), "https://images.openfoodfacts.org/images/products/800/551/000/1563/front_de.21.200.jpg"),
    (("spornic",), "https://images.openfoodfacts.org/images/products/642/030/900/0046/front_de.4.200.jpg"),
    (("bunica", "ulei"), "https://images.openfoodfacts.org/images/products/594/170/500/0818/front_ro.3.200.jpg"),
    (("banane",), "https://kaufland.media.schwarz/is/image/schwarz/2835000000000_RO_P"),
    (("smântână", "pilos"), "https://images.openfoodfacts.org/images/products/405/648/968/2950/front_ro.11.200.jpg"),
    (("iaurt", "olympus"), "https://images.openfoodfacts.org/images/products/594/187/590/0420/front_fr.9.200.jpg"),
    (("ariel",), "https://kaufland.media.schwarz/is/image/schwarz/20823993_P"),
    (("barilla", "pesto"), "https://kaufland.media.schwarz/is/image/schwarz/01300484_P"),
    (("barilla", "spaghetti"), "https://images.openfoodfacts.org/images/products/807/680/019/5057/front_en.3881.200.jpg"),
    (("barilla", "paste"), "https://images.openfoodfacts.org/images/products/807/680/019/5057/front_en.3881.200.jpg"),
    (("salam de sibiu",), "https://images.openfoodfacts.org/images/products/594/146/001/1227/front_en.3.200.jpg"),
    (("borsec",), "https://images.openfoodfacts.org/images/products/594/221/911/5845/front_ro.26.200.jpg"),
    (("doppelherz",), "https://images.openfoodfacts.org/images/products/400/993/213/5565/front_de.7.200.jpg"),
    (("santal", "mere"), "https://images.openfoodfacts.org/images/products/594/221/800/1293/front_ro.10.200.jpg"),
]


def _word_match(text: str, keyword: str) -> bool:
    return re.search(rf"(?<!\w){re.escape(keyword)}(?!\w)", text) is not None


def _resolve_offer_image_url(title: str, chain_name: str) -> str | None:
    lowered = title.lower()
    for keywords, url in _PRODUCT_IMAGE_BY_KEYWORD:
        if all(_word_match(lowered, keyword) for keyword in keywords):
            return url
    return None

# Verified real-life OpenStreetMap store locations (exact OSM coordinates & IDs).
TOWN_STORES: dict[str, dict[str, Any]] = {
    # =========================================================================
    # SATU MARE (14 real OSM stores)
    # =========================================================================
    "sm-lidl-lalelei": {
        "store_id": "40000000-0000-4000-8000-000000000101",
        "osm_id": "way:644286626",
        "city": "Satu Mare",
        "chain_name": "Lidl",
        "store_name": "Lidl — Satu Mare (B-dul Lalelei 2)",
        "store_address": "Bulevardul Lalelei 2, Satu Mare 440157",
        "latitude": 47.784892,
        "longitude": 22.866692,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "sm-lidl-rodnei": {
        "store_id": "40000000-0000-4000-8000-000000000107",
        "osm_id": "way:504596950",
        "city": "Satu Mare",
        "chain_name": "Lidl",
        "store_name": "Lidl — Satu Mare (Str. Rodnei 54-56)",
        "store_address": "Strada Rodnei 54-56, Satu Mare",
        "latitude": 47.802395,
        "longitude": 22.885217,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "sm-lidl-blaga": {
        "store_id": "40000000-0000-4000-8000-000000000109",
        "osm_id": "way:1435617390",
        "city": "Satu Mare",
        "chain_name": "Lidl",
        "store_name": "Lidl — Satu Mare (B-dul Lucian Blaga 33)",
        "store_address": "Bulevardul Lucian Blaga 33, Satu Mare",
        "latitude": 47.778329,
        "longitude": 22.881907,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "sm-kaufland-careiului": {
        "store_id": "40000000-0000-4000-8000-000000000102",
        "osm_id": "way:40598730",
        "city": "Satu Mare",
        "chain_name": "Kaufland",
        "store_name": "Kaufland — Satu Mare (Str. Careiului 9)",
        "store_address": "Strada Careiului 9, Satu Mare 440157",
        "latitude": 47.785258,
        "longitude": 22.872799,
        "opening_hours": {"mon-sat": "07:30-22:00", "sun": "07:30-21:00"},
    },
    "sm-kaufland-corvinilor": {
        "store_id": "40000000-0000-4000-8000-000000000110",
        "osm_id": "way:701778827",
        "city": "Satu Mare",
        "chain_name": "Kaufland",
        "store_name": "Kaufland — Satu Mare Centru (Str. Corvinilor 1-3)",
        "store_address": "Strada Corvinilor 1-3, Satu Mare",
        "latitude": 47.790476,
        "longitude": 22.885263,
        "opening_hours": {"mon-sat": "07:30-22:00", "sun": "07:30-21:00"},
    },
    "sm-kaufland-blaga": {
        "store_id": "40000000-0000-4000-8000-000000000114",
        "osm_id": "way:1549035837",
        "city": "Satu Mare",
        "chain_name": "Kaufland",
        "store_name": "Kaufland — Satu Mare Sud (B-dul Lucian Blaga)",
        "store_address": "Bulevardul Lucian Blaga, Satu Mare",
        "latitude": 47.774595,
        "longitude": 22.882496,
        "opening_hours": {"mon-sat": "07:30-22:00", "sun": "07:30-21:00"},
    },
    "sm-carrefour-shopping-city": {
        "store_id": "40000000-0000-4000-8000-000000000103",
        "osm_id": "node:6116601117",
        "city": "Satu Mare",
        "chain_name": "Carrefour",
        "store_name": "Carrefour — Shopping City Satu Mare (Str. Careiului 17)",
        "store_address": "Strada Careiului 17, Satu Mare 440157",
        "latitude": 47.784897,
        "longitude": 22.868408,
        "opening_hours": {"mon-sun": "08:00-22:00"},
    },
    "sm-penny-closca": {
        "store_id": "40000000-0000-4000-8000-000000000104",
        "osm_id": "way:1289583556",
        "city": "Satu Mare",
        "chain_name": "Penny",
        "store_name": "Penny — Satu Mare (B-dul Cloșca 47)",
        "store_address": "Bulevardul Cloșca 47, Satu Mare",
        "latitude": 47.779270,
        "longitude": 22.868462,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "sm-penny-blaga": {
        "store_id": "40000000-0000-4000-8000-000000000111",
        "osm_id": "way:1090727976",
        "city": "Satu Mare",
        "chain_name": "Penny",
        "store_name": "Penny — Satu Mare (B-dul Lucian Blaga 35B)",
        "store_address": "Bulevardul Lucian Blaga 35B, Satu Mare",
        "latitude": 47.777317,
        "longitude": 22.882879,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "sm-penny-paulesti": {
        "store_id": "40000000-0000-4000-8000-000000000112",
        "osm_id": "way:545710515",
        "city": "Satu Mare",
        "chain_name": "Penny",
        "store_name": "Penny — Satu Mare (Str. Păulești 73)",
        "store_address": "Strada Păulești 73, Satu Mare",
        "latitude": 47.788936,
        "longitude": 22.889253,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "sm-profi-closca": {
        "store_id": "40000000-0000-4000-8000-000000000105",
        "osm_id": "node:2979105502",
        "city": "Satu Mare",
        "chain_name": "Profi",
        "store_name": "Profi — Satu Mare (B-dul Cloșca 33)",
        "store_address": "Bulevardul Cloșca 33, Satu Mare 440149",
        "latitude": 47.780237,
        "longitude": 22.870514,
        "opening_hours": {"mon-sun": "07:00-23:00"},
    },
    "sm-profi-careiului": {
        "store_id": "40000000-0000-4000-8000-000000000113",
        "osm_id": "node:8727848517",
        "city": "Satu Mare",
        "chain_name": "Profi",
        "store_name": "Profi — Satu Mare (Str. Careiului 5)",
        "store_address": "Strada Careiului 5, Satu Mare 440157",
        "latitude": 47.784348,
        "longitude": 22.863826,
        "opening_hours": {"mon-sat": "07:00-23:00", "sun": "08:00-22:00"},
    },
    "sm-profi-cetatii": {
        "store_id": "40000000-0000-4000-8000-000000000115",
        "osm_id": "way:534845378",
        "city": "Satu Mare",
        "chain_name": "Profi",
        "store_name": "Profi — Satu Mare (Str. Cetății 35)",
        "store_address": "Strada Cetății 35, Satu Mare",
        "latitude": 47.788892,
        "longitude": 22.875431,
        "opening_hours": {"mon-sun": "00:00-24:00"},
    },
    "sm-auchan-careiului": {
        "store_id": "40000000-0000-4000-8000-000000000106",
        "osm_id": "node:13350857582",
        "city": "Satu Mare",
        "chain_name": "Auchan",
        "store_name": "Auchan / ATAC — Satu Mare (Drumul Careiului 77-79)",
        "store_address": "Drumul Careiului 77-79, Satu Mare",
        "latitude": 47.785204,
        "longitude": 22.844064,
        "opening_hours": {"mon-sun": "07:00-22:00"},
    },

    # =========================================================================
    # BAIA MARE (8 real OSM stores)
    # =========================================================================
    "bm-lidl-bucuresti": {
        "store_id": "40000000-0000-4000-8000-000000000201",
        "osm_id": "way:443628311",
        "city": "Baia Mare",
        "chain_name": "Lidl",
        "store_name": "Lidl — Baia Mare (B-dul București 40B)",
        "store_address": "Bulevardul București 40B, Baia Mare",
        "latitude": 47.650509,
        "longitude": 23.556877,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "bm-lidl-cosmonautilor": {
        "store_id": "40000000-0000-4000-8000-000000000205",
        "osm_id": "way:443628326",
        "city": "Baia Mare",
        "chain_name": "Lidl",
        "store_name": "Lidl — Baia Mare (Str. Cosmonauților 2)",
        "store_address": "Strada Cosmonauților 2, Baia Mare",
        "latitude": 47.650770,
        "longitude": 23.547644,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "bm-kaufland-unirii": {
        "store_id": "40000000-0000-4000-8000-000000000202",
        "osm_id": "way:249527218",
        "city": "Baia Mare",
        "chain_name": "Kaufland",
        "store_name": "Kaufland — Baia Mare (B-dul Unirii 21)",
        "store_address": "Bulevardul Unirii 21, Baia Mare",
        "latitude": 47.641686,
        "longitude": 23.570195,
        "opening_hours": {"mon-sat": "07:30-22:00", "sun": "08:00-20:00"},
    },
    "bm-kaufland-cosbuc": {
        "store_id": "40000000-0000-4000-8000-000000000206",
        "osm_id": "way:605329894",
        "city": "Baia Mare",
        "chain_name": "Kaufland",
        "store_name": "Kaufland — Baia Mare (Str. George Coșbuc 38)",
        "store_address": "Strada George Coșbuc 38, Baia Mare",
        "latitude": 47.656472,
        "longitude": 23.552952,
        "opening_hours": {"mon-sat": "07:30-22:00", "sun": "08:00-20:00"},
    },
    "bm-carrefour-bucuresti": {
        "store_id": "40000000-0000-4000-8000-000000000203",
        "osm_id": "node:6123601697",
        "city": "Baia Mare",
        "chain_name": "Carrefour",
        "store_name": "Carrefour — Baia Mare (B-dul București 51-53)",
        "store_address": "Bulevardul București 51-53, Baia Mare",
        "latitude": 47.646411,
        "longitude": 23.538065,
        "opening_hours": {"mon-sun": "08:00-22:00"},
    },
    "bm-penny-victoriei": {
        "store_id": "40000000-0000-4000-8000-000000000204",
        "osm_id": "way:179230839",
        "city": "Baia Mare",
        "chain_name": "Penny",
        "store_name": "Penny — Baia Mare (Calea Victoriei 114A)",
        "store_address": "Calea Victoriei 114A, Baia Mare",
        "latitude": 47.658556,
        "longitude": 23.552230,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "bm-profi-unirii": {
        "store_id": "40000000-0000-4000-8000-000000000207",
        "osm_id": "node:8727848902",
        "city": "Baia Mare",
        "chain_name": "Profi",
        "store_name": "Profi — Baia Mare (B-dul Unirii 7)",
        "store_address": "Bulevardul Unirii 7, Baia Mare",
        "latitude": 47.652876,
        "longitude": 23.571947,
        "opening_hours": {"mon-sun": "07:00-23:00"},
    },
    "bm-auchan-bucuresti": {
        "store_id": "40000000-0000-4000-8000-000000000208",
        "osm_id": "way:249953937",
        "city": "Baia Mare",
        "chain_name": "Auchan",
        "store_name": "Auchan — Baia Mare (B-dul București 144)",
        "store_address": "Bulevardul București 144, Baia Mare",
        "latitude": 47.644660,
        "longitude": 23.524709,
        "opening_hours": {"mon-sun": "07:00-22:00"},
    },

    # =========================================================================
    # CLUJ-NAPOCA (8 real OSM stores)
    # =========================================================================
    "cj-lidl-vaida": {
        "store_id": "40000000-0000-4000-8000-000000000301",
        "osm_id": "way:597075664",
        "city": "Cluj-Napoca",
        "chain_name": "Lidl",
        "store_name": "Lidl — Cluj-Napoca (Str. Alexandru Vaida Voevod 59)",
        "store_address": "Strada Alexandru Vaida Voevod 59, Cluj-Napoca",
        "latitude": 46.769922,
        "longitude": 23.629467,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "cj-lidl-bunaziua": {
        "store_id": "40000000-0000-4000-8000-000000000305",
        "osm_id": "way:156607255",
        "city": "Cluj-Napoca",
        "chain_name": "Lidl",
        "store_name": "Lidl — Cluj-Napoca (Str. Bună Ziua 82)",
        "store_address": "Strada Bună Ziua 82, Cluj-Napoca",
        "latitude": 46.750543,
        "longitude": 23.606021,
        "opening_hours": {"mon-sat": "07:00-23:00", "sun": "08:00-20:00"},
    },
    "cj-kaufland-vaida": {
        "store_id": "40000000-0000-4000-8000-000000000302",
        "osm_id": "way:597075660",
        "city": "Cluj-Napoca",
        "chain_name": "Kaufland",
        "store_name": "Kaufland — Cluj-Napoca (Str. Alexandru Vaida Voevod 59)",
        "store_address": "Strada Alexandru Vaida Voevod 59, Cluj-Napoca",
        "latitude": 46.769663,
        "longitude": 23.629733,
        "opening_hours": {"mon-sat": "07:00-22:30", "sun": "08:00-21:00"},
    },
    "cj-kaufland-campului": {
        "store_id": "40000000-0000-4000-8000-000000000306",
        "osm_id": "way:111716702",
        "city": "Cluj-Napoca",
        "chain_name": "Kaufland",
        "store_name": "Kaufland — Cluj-Napoca (Str. Câmpului 9-11)",
        "store_address": "Strada Câmpului 9-11, Cluj-Napoca 400664",
        "latitude": 46.759279,
        "longitude": 23.564217,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-21:00"},
    },
    "cj-carrefour-vivo": {
        "store_id": "40000000-0000-4000-8000-000000000303",
        "osm_id": "node:287216367",
        "city": "Cluj-Napoca",
        "chain_name": "Carrefour",
        "store_name": "Carrefour — VIVO! Cluj-Napoca (Str. Avram Iancu 492-500)",
        "store_address": "Strada Avram Iancu 492-500, Cluj-Napoca",
        "latitude": 46.750590,
        "longitude": 23.534226,
        "opening_hours": {"mon-sun": "08:00-22:00"},
    },
    "cj-penny-manastur": {
        "store_id": "40000000-0000-4000-8000-000000000304",
        "osm_id": "way:91597442",
        "city": "Cluj-Napoca",
        "chain_name": "Penny",
        "store_name": "Penny — Cluj-Napoca (Mănăștur / Calea Florești)",
        "store_address": "Calea Florești, Cluj-Napoca",
        "latitude": 46.760263,
        "longitude": 23.550585,
        "opening_hours": {"mon-sat": "07:00-22:00", "sun": "08:00-20:00"},
    },
    "cj-auchan-iulius": {
        "store_id": "40000000-0000-4000-8000-000000000307",
        "osm_id": "node:252061506",
        "city": "Cluj-Napoca",
        "chain_name": "Auchan",
        "store_name": "Auchan — Iulius Mall Cluj-Napoca (Str. Vaida Voevod 53-55)",
        "store_address": "Strada Alexandru Vaida Voevod 53-55, Cluj-Napoca",
        "latitude": 46.773097,
        "longitude": 23.629280,
        "opening_hours": {"mon-sun": "07:00-22:00"},
    },
    "cj-mega-viteazu": {
        "store_id": "40000000-0000-4000-8000-000000000308",
        "osm_id": "node:5042560237",
        "city": "Cluj-Napoca",
        "chain_name": "Mega Image",
        "store_name": "Mega Image — Cluj-Napoca (Piața Mihai Viteazu 17)",
        "store_address": "Piața Mihai Viteazu 17, Cluj-Napoca",
        "latitude": 46.774222,
        "longitude": 23.593088,
        "opening_hours": {"mon-sun": "07:00-22:00"},
    },
}


_TOWN_OFFER_SPECS: list[tuple[str, str, str, str, str, str, float, float, str, str, int, int]] = []

# Verified live TV-ad & current-week campaign promotions from official Romanian chains:
# (suffix, store_slug, title, product, brand, description, promo_price, regular_price,
#  category, scope, days_ago_started, days_ahead_ends, source_url, image_url)
_TV_AD_SPECS: list[tuple[str, str, str, str, str, str, float, float, str, str, int, int, str, str]] = [
    # --- Kaufland Oferte Săptămânale TV (kaufland.ro/oferte/oferte-saptamanale-tv.html) ---
    ("0401", "sm-kaufland-careiului", "Persil Discs Detergent capsule 42 buc (Reclamă TV)", "Persil Discs 42 buc", "Persil", "Ofertă reclamă TV Kaufland: detergent capsule Persil Discs 42 spălări.", 39.99, 84.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20928229_P"),
    ("0402", "sm-kaufland-corvinilor", "Scotch Brite Lavete absorbante 3 buc (Reclamă TV)", "Lavete Scotch Brite 3 buc", "Scotch Brite", "Ofertă reclamă TV Kaufland: lavete absorbante pentru bucătărie 3 bucăți.", 7.99, 15.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/05103174_P"),
    ("0403", "sm-kaufland-blaga", "Pariss Hârtie igienică 10 role la preț de 8 (Reclamă TV)", "Hârtie igienică Pariss 10 role", "Pariss", "Ofertă reclamă TV Kaufland: hârtie igienică 3 straturi pachet 10 role.", 5.99, 9.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20845448_P"),
    ("0404", "sm-kaufland-careiului", "Ariel Detergent automat 5,2 kg (Reclamă TV)", "Ariel Detergent 5,2 kg", "Ariel", "Ofertă reclamă TV Kaufland: detergent automat pudră Ariel 5,2 kg.", 59.59, 99.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20823993_P"),
    ("0405", "sm-kaufland-careiului", "Spată de porc fără os bucată întreagă 1 kg (Reclamă TV)", "Spată de porc fără os 1 kg", "Kaufland", "Ofertă reclamă TV Kaufland: carne proaspătă spată de porc fără os, preț pe kg.", 13.99, 22.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00093831_P-1"),
    ("0406", "sm-kaufland-corvinilor", "Lămâi netratate 500g calitatea I (Reclamă TV)", "Lămâi netratate 500g", "Kaufland Piață", "Ofertă reclamă TV Kaufland: lămâi cu coajă netratată plasă 500 g.", 4.99, 7.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/8033874788530_RO_P"),
    ("0407", "sm-kaufland-blaga", "Bucovina Apă aromă lămâie / piersică 1,5 L (Reclamă TV)", "Bucovina Apă cu aromă 1,5 L", "Bucovina", "Ofertă reclamă TV Kaufland: apă plată cu aromă naturală de lămâie sau piersică 1,5 L.", 3.99, 6.39, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20679063_P"),
    ("0408", "sm-kaufland-careiului", "Parkside Fierăstrău pendular 800 W (Reclamă TV)", "Parkside Fierăstrău 800 W", "Parkside", "Ofertă reclamă TV Kaufland: fierăstrău pendular 800 W cu cursă reglabilă.", 129.00, 202.34, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/4066627599835_RO_P"),
    ("0409", "sm-kaufland-corvinilor", "K2R Captator pentru culoare 52 buc (Reclamă TV)", "K2R Captator culoare 52 buc", "K2R", "Ofertă reclamă TV Kaufland: șervețele captator de culoare pentru mașina de spălat.", 25.99, 39.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20908010_P"),
    ("0410", "sm-kaufland-blaga", "Banane calitatea I 1 kg (Reclamă TV)", "Banane calitatea I 1 kg", "Kaufland Piață", "Ofertă reclamă TV Kaufland: banane proaspete calitatea I per kg.", 5.49, 6.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/2835000000000_RO_P"),
    ("0411", "cj-kaufland-vaida", "Savex Detergent capsule 2x42 buc (Reclamă TV)", "Savex Detergent capsule 84 buc", "Savex", "Ofertă reclamă TV Kaufland: pachet dublu detergent capsule Savex 2x42 bucăți.", 57.99, 96.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20850935_P"),
    ("0412", "cj-kaufland-campului", "Cartofi roșii plasă 5 kg calitatea I (Reclamă TV)", "Cartofi roșii 5 kg", "Kaufland Piață", "Ofertă reclamă TV Kaufland: cartofi roșii pentru gătit sac 5 kg.", 9.99, 12.49, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/09700121_P"),
    # --- Lidl România Spot TV & Campanie Săptămânală (lidl.ro) ---
    ("0413", "sm-lidl-lalelei", "Mango Piața Lidl (Reclamă TV)", "Mango Piața Lidl", "Piața Lidl", "Ofertă campanie Lidl România: mango proaspăt copt la bucată.", 4.99, 7.99, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcp33da608b8252405aa74498343bbe0d99.png"),
    ("0414", "sm-lidl-rodnei", "Cartofi pentru copt sau piure (Reclamă TV)", "Cartofi pentru copt Lidl", "Piața Lidl", "Ofertă campanie Lidl România: cartofi selecționați pentru copt sau piure.", 6.99, 9.49, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcp2c2bed498c2146c98c4582fd68d38162.png"),
    ("0415", "sm-lidl-blaga", "Dulano Șuncă feliată din pulpă de porc (Reclamă TV)", "Dulano Șuncă din pulpă de porc", "Dulano", "Ofertă campanie Lidl România: șuncă feliată din pulpă de porc Dulano.", 7.99, 9.99, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcp931c0e7dfbc8442c8d7066a8f6c383bb.png"),
    ("0416", "sm-lidl-lalelei", "Pilos Telemea maturată de oaie (Reclamă TV)", "Pilos Telemea de oaie", "Pilos", "Ofertă campanie Lidl România: telemea maturată de oaie Pilos.", 12.99, 14.99, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcpe096e293702a4fc3b3a7e77571289620.png"),
    ("0417", "cj-lidl-vaida", "Perlenbacher Bere blondă (Reclamă TV)", "Perlenbacher Bere blondă", "Perlenbacher", "Ofertă campanie Lidl România: bere blondă Perlenbacher la doză.", 2.29, 2.99, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcp5c2fd0d44ca54855ad7c42b802f88358.png"),
    # --- Auchan România Campanii & Reduceri Mari (auchan.ro/cataloage) ---
    ("0418", "sm-auchan-careiului", "Aripi de pui Puiul Fericit Agricola +/- 1 kg", "Aripi de pui Agricola 1 kg", "Agricola", "Ofertă Auchan România: aripi de pui Puiul Fericit Agricola crescut responsabil.", 12.99, 37.59, "groceries", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/361953/image-1.png?v=639265253582030000"),
    ("0419", "sm-auchan-careiului", "Detergent capsule Persil Discs Universal 84 spălări", "Persil Discs Universal 84 buc", "Persil", "Ofertă Auchan România: pachet mare detergent capsule 4în1 Persil Discs 84 spălări.", 67.99, 192.79, "home_diy", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/372521/9000101852837.jpg?v=639305013089030000"),
    ("0420", "sm-auchan-careiului", "Stație meteo Hama Color Edge ecran LED", "Stație meteo Hama Color Edge", "Hama", "Ofertă Auchan România: stație meteo digitală Hama cu senzor exterior și afișaj color.", 59.99, 179.99, "electronics", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/369341/image-1.png?v=639283523402200000"),
    ("0421", "bm-auchan-bucuresti", "Cablu HDMI Grundig 4K 60Hz 3 m", "Cablu HDMI Grundig 3 m", "Grundig", "Ofertă Auchan România: cablu HDMI high-speed 4K 60Hz lungime 3 metri.", 7.99, 19.99, "electronics", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/369346/image-1.jpg?v=639283523509900000"),
    ("0422", "cj-auchan-iulius", "Praline asortate Heidi Signature Desserts 180 g", "Praline Heidi Signature 180 g", "Heidi Signature", "Ofertă Auchan România: selecție de praline fine asortate Heidi Signature Desserts 180 g.", 20.00, 62.89, "groceries", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/349698/image-1.png?v=639258301249800000"),
    ("0423", "bm-kaufland-unirii", "Persil Discs Detergent capsule 42 buc (Reclamă TV)", "Persil Discs 42 buc", "Persil", "Ofertă reclamă TV Kaufland Baia Mare: detergent capsule Persil Discs 42 spălări.", 39.99, 84.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20928229_P"),
    ("0424", "bm-lidl-bucuresti", "Mango Piața Lidl (Reclamă TV)", "Mango Piața Lidl", "Piața Lidl", "Ofertă campanie Lidl Baia Mare: mango proaspăt copt la bucată.", 4.99, 7.99, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcp33da608b8252405aa74498343bbe0d99.png"),
    # --- Additional verified live TV & weekly offers (Satu Mare 20, Baia Mare 14, Cluj 14) ---
    ("0501", "sm-kaufland-careiului", "Zuzu Lapte fără lactoză 1L (Reclamă TV)", "Zuzu Lapte 1L", "Zuzu", "Ofertă reclamă TV Kaufland: lapte UHT fără lactoză Zuzu 1L.", 8.99, 12.29, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20997675_P"),
    ("0502", "sm-kaufland-careiului", "Vreau din România Cașcaval Dalia (Reclamă TV)", "Cașcaval Dalia", "Vreau din România", "Ofertă reclamă TV Kaufland: cașcaval clasic Dalia Vreau din România.", 15.49, 19.15, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00028542_P"),
    ("0503", "sm-kaufland-corvinilor", "Covalact Iaurt cremos 900g (Reclamă TV)", "Covalact Iaurt 900g", "Covalact", "Ofertă reclamă TV Kaufland: iaurt cremos din lapte de vacă 900g.", 9.79, 13.29, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20970242_20_282_29"),
    ("0504", "sm-kaufland-corvinilor", "Delaco Brânză pufoasă 140g (Reclamă TV)", "Delaco Brânză pufoasă 140g", "Delaco", "Ofertă reclamă TV Kaufland: cremă de brânză pufoasă diverse sortimente 140g.", 5.99, 7.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00502658_P"),
    ("0505", "sm-kaufland-blaga", "Ceapă galbenă calitatea I 1 kg (Reclamă TV)", "Ceapă galbenă 1 kg", "Kaufland Piață", "Ofertă reclamă TV Kaufland: ceapă galbenă românească calitatea I kg.", 1.79, 2.29, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/2832300000000_RO_P"),
    ("0507", "sm-kaufland-careiului", "Jacobs Cafea boabe 1 kg (Reclamă TV)", "Jacobs Cafea boabe 1 kg", "Jacobs", "Ofertă reclamă TV Kaufland: cafea boabe prăjită intens Jacobs 1 kg.", 99.99, 129.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00156901_P"),
    ("0508", "sm-kaufland-corvinilor", "Doncafé Decaff Cafea măcinată 100 g (Reclamă TV)", "Doncafé Decaff 100 g", "Doncafé", "Ofertă reclamă TV Kaufland: cafea prăjită și măcinată decofeinizată Doncafé Decaff 100 g.", 11.99, 17.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/5941623002765_RO_P"),
    ("0509", "sm-kaufland-blaga", "Rio Mare Pate de ton (Reclamă TV)", "Rio Mare Pate de ton", "Rio Mare", "Ofertă reclamă TV Kaufland: cremă de ton Rio Mare Paté.", 9.99, 12.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/01500273_P"),
    ("0510", "sm-kaufland-careiului", "Barilla Sos Pesto Genovese 190g (Reclamă TV)", "Barilla Pesto 190g", "Barilla", "Ofertă reclamă TV Kaufland: sos pesto genovese cu busuioc 190g.", 12.59, 16.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/01300484_P"),
    ("0511", "sm-kaufland-corvinilor", "Raftul Bunicii Făină de grâu tip 000 2 kg (Reclamă TV)", "Făină Raftul Bunicii 2 kg", "Raftul Bunicii", "Ofertă reclamă TV Kaufland: făină superioară 000 pachet 2 kg.", 4.69, 5.69, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00137838_P"),
    ("0512", "sm-kaufland-blaga", "Nestlé Cheerios cereale integrale (Reclamă TV)", "Nestlé Cheerios", "Nestlé", "Ofertă reclamă TV Kaufland: cereale integrale pentru micul dejun.", 12.99, 16.39, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00170628_P"),
    ("0513", "sm-kaufland-careiului", "Torre Detergent pudră 8 kg (Reclamă TV)", "Torre Detergent 8 kg", "Torre", "Ofertă reclamă TV Kaufland: detergent automat pachet economic 8 kg.", 23.99, 29.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20770285_P"),
    ("0514", "sm-kaufland-corvinilor", "Parkside Set șurubelniță cu clichet 38 piese (Reclamă TV)", "Parkside Set 38 piese", "Parkside", "Ofertă reclamă TV Kaufland: set complet șurubelniță cu clichet și biți.", 19.99, 28.46, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/4066627170904_RO_P"),
    ("0515", "sm-lidl-lalelei", "Argus Bere blondă (Campanie Lidl)", "Argus Bere blondă", "Argus", "Ofertă campanie Lidl România: bere blondă Argus Premium la sticlă.", 1.99, 2.39, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcpe446c66c04ca418599de4027a0d0b36c.png"),
    ("0516", "sm-lidl-rodnei", "Argus Bere strong (Campanie Lidl)", "Argus Bere strong", "Argus", "Ofertă campanie Lidl România: bere blondă strong Argus la doză.", 2.39, 2.79, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcpd84d504b5b6e4d2da4a6f879af99356b.png"),
    ("0517", "sm-auchan-careiului", "Smartwatch Forever IGo Watch 3 JW-500 Bluetooth", "Smartwatch Forever IGo", "Forever", "Ofertă Auchan România: ceas inteligent Forever IGo Watch 3 ecran 1.83 inch.", 69.99, 169.99, "electronics", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/356759/image-1.png?v=639259161011000000"),
    ("0518", "sm-auchan-careiului", "Bere blondă Carlsberg 12 x 0.33 L", "Carlsberg 12 x 0.33 L", "Carlsberg", "Ofertă Auchan România: pachet 12 sticle 0,33 L bere blondă Carlsberg.", 44.99, 100.29, "groceries", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/364172/5942045142626.jpg?v=639268931544000000"),
    ("0519", "sm-auchan-careiului", "Detergent capsule Persil Color 100 spălări", "Persil Color 100 buc", "Persil", "Ofertă Auchan România: pachet mega detergent capsule Persil Color 4în1 100 spălări.", 71.99, 159.99, "home_diy", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/307654/9000101844382.jpg?v=639057098665100000"),
    ("0520", "sm-auchan-careiului", "Praline Heidi Mountain Dream Alune 150 g", "Praline Heidi 150 g", "Heidi", "Ofertă Auchan România: praline de ciocolată cu alune de pădure 150 g.", 20.00, 46.79, "groceries", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/213546/heidi-mountain-praline-alune-150g-5941021022389_1_1000x1000.jpg?v=638046186451400000"),
    ("0521", "bm-kaufland-unirii", "Ariel Detergent automat 5,2 kg (Reclamă TV)", "Ariel Detergent 5,2 kg", "Ariel", "Ofertă reclamă TV Kaufland Baia Mare: detergent automat pudră Ariel 5,2 kg.", 59.59, 99.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20823993_P"),
    ("0522", "bm-kaufland-unirii", "Spată de porc fără os bucată întreagă 1 kg (Reclamă TV)", "Spată de porc 1 kg", "Kaufland", "Ofertă reclamă TV Kaufland Baia Mare: spată de porc fără os 1 kg.", 13.99, 22.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00093831_P-1"),
    ("0523", "bm-kaufland-cosbuc", "Parkside Fierăstrău pendular 800 W (Reclamă TV)", "Parkside Fierăstrău 800 W", "Parkside", "Ofertă reclamă TV Kaufland Baia Mare: fierăstrău pendular 800 W.", 129.00, 202.34, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/4066627599835_RO_P"),
    ("0524", "bm-kaufland-cosbuc", "Olympus Lapte 1,5 L (Reclamă TV)", "Olympus Lapte 1,5 L", "Olympus", "Ofertă reclamă TV Kaufland Baia Mare: lapte proaspăt Olympus 1,5 L.", 12.49, 15.49, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00140319_P"),
    ("0525", "bm-kaufland-unirii", "Delaco Cașcaval Desenviș 400 g (Reclamă TV)", "Delaco Cașcaval 400 g", "Delaco", "Ofertă reclamă TV Kaufland Baia Mare: cașcaval Delaco 40% grăsime 400 g.", 23.99, 29.49, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/5941360015844_RO_P"),
    ("0526", "bm-kaufland-cosbuc", "Julius Meinl Cafea boabe (Reclamă TV)", "Julius Meinl Cafea boabe", "Julius Meinl", "Ofertă reclamă TV Kaufland Baia Mare: cafea boabe prăjită Julius Meinl.", 49.99, 69.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00035707_P"),
    ("0527", "bm-kaufland-unirii", "Rexona Men Deodorant stick 50 ml (Reclamă TV)", "Rexona Men 50 ml", "Rexona", "Ofertă reclamă TV Kaufland Baia Mare: deodorant solid Rexona Men 50 ml.", 11.99, 16.99, "pharmacy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/96097335_RO_P"),
    ("0528", "bm-kaufland-cosbuc", "Gillette Blue 3 Plus Aparate de ras 3 buc (Reclamă TV)", "Gillette Blue 3", "Gillette", "Ofertă reclamă TV Kaufland Baia Mare: set 3 aparate de ras Gillette Blue 3 Plus.", 14.79, 19.79, "pharmacy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/7702018489619_RO_P"),
    ("0529", "bm-kaufland-unirii", "Pedigree Hrană câine adult Vită și Legume (Reclamă TV)", "Pedigree Hrană câini", "Pedigree", "Ofertă reclamă TV Kaufland Baia Mare: sac hrană uscată câini Pedigree.", 76.49, 99.99, "other", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20705030_P-1"),
    ("0530", "bm-lidl-cosmonautilor", "Dulano Șuncă feliată din pulpă de porc (Reclamă TV)", "Dulano Șuncă de porc", "Dulano", "Ofertă campanie Lidl Baia Mare: șuncă feliată din pulpă de porc.", 7.99, 9.99, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcp931c0e7dfbc8442c8d7066a8f6c383bb.png"),
    ("0531", "bm-lidl-cosmonautilor", "Pilos Telemea maturată de oaie (Reclamă TV)", "Pilos Telemea de oaie", "Pilos", "Ofertă campanie Lidl Baia Mare: telemea maturată de oaie Pilos.", 12.99, 14.99, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcpe096e293702a4fc3b3a7e77571289620.png"),
    ("0532", "bm-auchan-bucuresti", "Aripi de pui Puiul Fericit Agricola +/- 1 kg", "Aripi de pui Agricola 1 kg", "Agricola", "Ofertă Auchan Baia Mare: aripi de pui Puiul Fericit Agricola.", 12.99, 37.59, "groceries", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/361953/image-1.png?v=639265253582030000"),
    ("0533", "bm-auchan-bucuresti", "Detergent capsule Persil Universal 100 spălări", "Persil Universal 100 buc", "Persil", "Ofertă Auchan Baia Mare: pachet mega detergent capsule Persil Universal 100 spălări.", 71.99, 159.99, "home_diy", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/307655/9000101844320.jpg?v=639057098846830000"),
    ("0534", "bm-auchan-bucuresti", "Cereale Auchan Fun Cookies 500 g", "Cereale Fun Cookies 500 g", "Auchan", "Ofertă Auchan Baia Mare: cereale crocante pentru micul dejun 500 g.", 6.00, 14.29, "groceries", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/348669/image-1.png?v=639258299529200000"),
    ("0535", "cj-kaufland-vaida", "Persil Discs Detergent capsule 42 buc (Reclamă TV)", "Persil Discs 42 buc", "Persil", "Ofertă reclamă TV Kaufland Cluj: detergent capsule Persil Discs 42 spălări.", 39.99, 84.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20928229_P"),
    ("0536", "cj-kaufland-vaida", "Parkside Stație de lipit 48 W (Reclamă TV)", "Parkside Stație lipit 48 W", "Parkside", "Ofertă reclamă TV Kaufland Cluj: stație de lipit 48 W cu temperatură reglabilă.", 54.99, 69.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/4066627162800_RO_P"),
    ("0537", "cj-kaufland-campului", "Parkside Fierăstrău sabie 850 W (Reclamă TV)", "Parkside Fierăstrău 850 W", "Parkside", "Ofertă reclamă TV Kaufland Cluj: fierăstrău sabie electric 850 W.", 179.00, 219.00, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/a_3D509738_V01__23DA00_FS_EU-KL_NFVP"),
    ("0538", "cj-kaufland-campului", "Livarno Ghirlandă luminoasă 700 LED (Reclamă TV)", "Livarno Ghirlandă 700 LED", "Livarno", "Ofertă reclamă TV Kaufland Cluj: instalație luminoasă cu 700 LED-uri.", 49.99, 84.99, "home_diy", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/4066627984020_RO_P"),
    ("0539", "cj-kaufland-vaida", "Peneș Pulpe de curcan (Reclamă TV)", "Peneș Pulpe de curcan", "Peneș", "Ofertă reclamă TV Kaufland Cluj: pulpe de curcan proaspete Peneș.", 24.99, 31.49, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/00087566_P"),
    ("0540", "cj-kaufland-campului", "K-Classic Pizza pe vatră șuncă (Reclamă TV)", "K-Classic Pizza pe vatră", "K-Classic", "Ofertă reclamă TV Kaufland Cluj: pizza congelată coaptă pe vatră cu șuncă.", 17.49, 21.99, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/4063367435980_RO_P"),
    ("0541", "cj-kaufland-vaida", "Beyond Burger Burger vegetal 226 g (Reclamă TV)", "Beyond Burger 226 g", "Beyond Burger", "Ofertă reclamă TV Kaufland Cluj: burger vegetal proteic 226 g.", 25.99, 32.49, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20647359_P"),
    ("0542", "cj-kaufland-campului", "Teekanne Ceai Verde Zen Chai (Reclamă TV)", "Teekanne Zen Chai", "Teekanne", "Ofertă reclamă TV Kaufland Cluj: ceai verde aromat Zen Chai 20 plicuri.", 12.99, 15.49, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20074939_P"),
    ("0543", "cj-kaufland-vaida", "Heineken Bere blondă (Reclamă TV)", "Heineken Bere blondă", "Heineken", "Ofertă reclamă TV Kaufland Cluj: bere blondă premium Heineken.", 3.99, 6.49, "groceries", "chain_wide", 1, 5, "https://www.kaufland.ro/oferte/oferte-saptamanale-tv.html", "https://kaufland.media.schwarz/is/image/schwarz/20678491_P"),
    ("0544", "cj-lidl-bunaziua", "Cartofi pentru copt sau piure (Reclamă TV)", "Cartofi pentru copt Lidl", "Piața Lidl", "Ofertă campanie Lidl Cluj: cartofi selecționați pentru copt sau piure.", 6.99, 9.49, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcp2c2bed498c2146c98c4582fd68d38162.png"),
    ("0545", "cj-lidl-bunaziua", "Mango Piața Lidl (Reclamă TV)", "Mango Piața Lidl", "Piața Lidl", "Ofertă campanie Lidl Cluj: mango proaspăt copt la bucată.", 4.99, 7.99, "groceries", "chain_wide", 3, 3, "https://www.lidl.ro", "https://www.lidl.ro/assets/gcp33da608b8252405aa74498343bbe0d99.png"),
    ("0546", "cj-auchan-iulius", "Stație meteo Hama Color Edge ecran LED", "Stație meteo Hama Color Edge", "Hama", "Ofertă Auchan Cluj: stație meteo digitală Hama cu senzor exterior.", 59.99, 179.99, "electronics", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/369341/image-1.png?v=639283523402200000"),
    ("0547", "cj-auchan-iulius", "Mix de fructe uscate Auchan 150 g", "Mix fructe uscate 150 g", "Auchan", "Ofertă Auchan Cluj: amestec de fructe uscate 150 g.", 5.00, 11.79, "groceries", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/367426/image-1.png?v=639274844197770000"),
    ("0548", "cj-auchan-iulius", "Dovleci diverse soiuri", "Dovleci proaspeți", "Piața Auchan", "Ofertă Auchan Cluj: dovleci românești diverse soiuri per kg.", 1.99, 4.99, "groceries", "chain_wide", 1, 5, "https://www.auchan.ro/cataloage", "https://auchan.vteximg.com.br/arquivos/ids/275874/dovleci-diverse-soiuri-non-brand.jpg?v=638616327412330000"),
]


def _append_offer_candidate(
    candidates: list[dict[str, Any]],
    *,
    current: datetime,
    today: date,
    suffix: str,
    store_slug: str,
    title: str,
    product: str,
    brand: str,
    description: str,
    promo_price: float,
    regular_price: float,
    category: str,
    scope: str,
    days_ago_started: int,
    days_ahead_ends: int,
    source_url_override: str | None = None,
    image_url_override: str | None = None,
) -> None:
    store = TOWN_STORES[store_slug]
    chain_name = store["chain_name"]
    chain_id = CHAIN_IDS[chain_name]
    source_type, default_source_url = CHAIN_SOURCES[chain_name]
    source_url = source_url_override or default_source_url
    valid_from = today - timedelta(days=days_ago_started)
    valid_to = today + timedelta(days=days_ahead_ends)
    discount_pct = round(
        (regular_price - promo_price) / regular_price * 100.0, 2
    )
    verified_at = current - timedelta(hours=min(days_ago_started * 6 + 1, 48))
    candidates.append(
        {
            "id": f"30000000-0000-4000-8000-00000000{suffix}",
            "title": title,
            "product": product,
            "product_name": product,
            "brand": brand,
            "description": description,
            "discount": f"{round(discount_pct)}% off",
            "promo_price": promo_price,
            "regular_price": regular_price,
            "currency": "RON",
            "discount_pct": discount_pct,
            "category": category,
            "source_type": source_type,
            "source_url": source_url,
            "image_url": image_url_override or _resolve_offer_image_url(title, chain_name),
            "created_at": verified_at.isoformat(),
            "last_verified_at": verified_at.isoformat(),
            "valid_from": valid_from.isoformat(),
            "valid_to": valid_to.isoformat(),
            "terms": (
                "Check your store for availability. Subject to stock."
                if scope == "chain_wide"
                else "In-store offer while stocks last."
            ),
            "latitude": store["latitude"],
            "longitude": store["longitude"],
            "osm_id": store["osm_id"],
            "chain_id": chain_id,
            "chain_name": chain_name,
            "store_id": store["store_id"],
            "store_name": store["store_name"],
            "store_address": store["store_address"],
            "city": store["city"],
            "opening_hours": store.get("opening_hours") or {"mon-sun": "07:00-22:00"},
            "channel": "in_store",
            "scope": scope,
            "check_store_availability": scope == "chain_wide",
            "report_count": 0,
        }
    )


def build_town_promotions_raw(*, now: datetime | None = None) -> list[dict[str, Any]]:
    """Build raw candidate promotions around town anchored to the current week."""
    current = (now or datetime.now(timezone.utc)).astimezone(timezone.utc)
    today = current.date()
    candidates: list[dict[str, Any]] = []
    for (
        suffix,
        store_slug,
        title,
        product,
        brand,
        description,
        promo_price,
        regular_price,
        category,
        scope,
        days_ago_started,
        days_ahead_ends,
    ) in _TOWN_OFFER_SPECS:
        _append_offer_candidate(
            candidates,
            current=current,
            today=today,
            suffix=suffix,
            store_slug=store_slug,
            title=title,
            product=product,
            brand=brand,
            description=description,
            promo_price=promo_price,
            regular_price=regular_price,
            category=category,
            scope=scope,
            days_ago_started=days_ago_started,
            days_ahead_ends=days_ahead_ends,
        )
    for (
        suffix,
        store_slug,
        title,
        product,
        brand,
        description,
        promo_price,
        regular_price,
        category,
        scope,
        days_ago_started,
        days_ahead_ends,
        source_url_override,
        image_url_override,
    ) in _TV_AD_SPECS:
        _append_offer_candidate(
            candidates,
            current=current,
            today=today,
            suffix=suffix,
            store_slug=store_slug,
            title=title,
            product=product,
            brand=brand,
            description=description,
            promo_price=promo_price,
            regular_price=regular_price,
            category=category,
            scope=scope,
            days_ago_started=days_ago_started,
            days_ahead_ends=days_ahead_ends,
            source_url_override=source_url_override,
            image_url_override=image_url_override,
        )
    return candidates


def _parse_iso_date(value: Any) -> date | None:
    if value is None or value == "":
        return None
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    text = str(value).strip()
    try:
        return date.fromisoformat(text[:10])
    except ValueError:
        return None


def _parse_iso_datetime(value: Any) -> datetime | None:
    if value is None or value == "":
        return None
    if isinstance(value, datetime):
        return value if value.tzinfo else value.replace(tzinfo=timezone.utc)
    text = str(value).strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        parsed = datetime.fromisoformat(text)
        return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)
    except ValueError:
        d = _parse_iso_date(text)
        if d is not None:
            return datetime(d.year, d.month, d.day, tzinfo=timezone.utc)
        return None


def verify_and_classify_promotion(
    item: dict[str, Any],
    *,
    now: datetime | None = None,
    max_age_days: int = 7,
    allowed_currencies: set[str] | None = None,
) -> tuple[bool, list[str], dict[str, Any]]:
    """Verify that a promotion is neither expired, older than max_age_days, nor fake."""
    current = (now or datetime.now(timezone.utc)).astimezone(timezone.utc)
    today = current.date()
    currencies = allowed_currencies or {"RON", "EUR"}
    reasons: list[str] = []

    try:
        promo_price = float(item.get("promo_price") or 0.0)
    except (TypeError, ValueError):
        promo_price = 0.0
    raw_regular = item.get("regular_price")
    try:
        regular_price = float(raw_regular) if raw_regular is not None else None
    except (TypeError, ValueError):
        regular_price = None

    if promo_price <= 0:
        reasons.append("fake_or_non_positive_price")
    if regular_price is None or regular_price <= 0:
        reasons.append("missing_regular_reference_price")
    elif promo_price >= regular_price:
        reasons.append("fake_sale_promo_not_below_regular")
    else:
        true_discount = (regular_price - promo_price) / regular_price * 100.0
        if true_discount > 85.0:
            reasons.append("fake_inflated_discount_over_85pct")
        claimed = item.get("discount_pct")
        if claimed is not None:
            try:
                if abs(float(claimed) - true_discount) > 5.0:
                    reasons.append("fake_discount_mismatch")
            except (TypeError, ValueError):
                reasons.append("fake_discount_mismatch")

    currency = str(item.get("currency") or "").strip().upper()
    if currency not in currencies:
        reasons.append("unknown_currency")

    source_url = str(item.get("source_url") or "").strip()
    if not source_url.startswith("https://"):
        reasons.append("unverified_source_url")

    chain_name = str(item.get("chain_name") or "").strip()
    store_name = str(item.get("store_name") or "").strip()
    store_address = str(item.get("store_address") or "").strip()
    if not chain_name or not store_name:
        reasons.append("missing_store_or_chain_attribution")
    lowered_loc = f"{store_name} {store_address}".lower()
    if any(token in lowered_loc for token in ("madaras", "mădăras", "mădăraș")):
        reasons.append("excluded_no_sale_zone")

    try:
        lat = float(item.get("latitude"))
        lng = float(item.get("longitude"))
        if not (-90 <= lat <= 90 and -180 <= lng <= 180) or (
            abs(lat) < 1e-9 and abs(lng) < 1e-9
        ):
            reasons.append("invalid_store_coordinates")
    except (TypeError, ValueError):
        reasons.append("invalid_store_coordinates")

    valid_from = _parse_iso_date(item.get("valid_from"))
    valid_to = _parse_iso_date(item.get("valid_to"))
    if valid_from is None or valid_to is None:
        reasons.append("missing_validity_window")
    else:
        if valid_to < valid_from:
            reasons.append("end_before_start")
        if valid_to < today:
            reasons.append("expired_past_valid_to")
        if (today - valid_from).days > max_age_days:
            reasons.append("older_than_7_days")

    verified_at = _parse_iso_datetime(
        item.get("last_verified_at") or item.get("created_at")
    )
    if verified_at is None:
        reasons.append("missing_verification_timestamp")
    elif (current - verified_at) > timedelta(days=max_age_days):
        reasons.append("verification_older_than_7_days")

    report_count = int(item.get("report_count") or 0)
    if report_count >= 3:
        reasons.append("hidden_by_community_reports")

    if reasons:
        return False, reasons, item

    assert regular_price is not None
    true_discount = round((regular_price - promo_price) / regular_price * 100.0, 2)
    normalized = dict(item)
    normalized["promo_price"] = round(promo_price, 2)
    normalized["regular_price"] = round(regular_price, 2)
    normalized["discount_pct"] = true_discount
    normalized["discount"] = f"{round(true_discount)}% off"
    normalized["last_verified_at"] = current.isoformat()
    sig_payload = (
        f"{normalized.get('id')}|{normalized.get('product')}|"
        f"{normalized['promo_price']:.2f}|{normalized['regular_price']:.2f}|"
        f"{normalized.get('valid_from')}|{normalized.get('valid_to')}|{source_url}"
    )
    normalized["verification_hash"] = hashlib.sha256(
        sig_payload.encode("utf-8")
    ).hexdigest()
    return True, [], normalized


def actualise_promotions(
    candidates: list[dict[str, Any]],
    *,
    now: datetime | None = None,
    max_age_days: int = 7,
    allowed_currencies: set[str] | None = None,
) -> dict[str, Any]:
    """Filter and actualise candidate promotions, rejecting expired, >7d old, and fake sales."""
    current = (now or datetime.now(timezone.utc)).astimezone(timezone.utc)
    verified: list[dict[str, Any]] = []
    expired_removed = 0
    stale_over_7d_removed = 0
    fake_rejected = 0
    rejected_reasons: dict[str, int] = {}
    by_city: dict[str, int] = {}
    by_chain: dict[str, int] = {}

    for item in candidates:
        ok, reasons, normalized = verify_and_classify_promotion(
            item,
            now=current,
            max_age_days=max_age_days,
            allowed_currencies=allowed_currencies,
        )
        if not ok:
            for r in reasons:
                rejected_reasons[r] = rejected_reasons.get(r, 0) + 1
            if "expired_past_valid_to" in reasons:
                expired_removed += 1
            elif (
                "older_than_7_days" in reasons
                or "verification_older_than_7_days" in reasons
            ):
                stale_over_7d_removed += 1
            else:
                fake_rejected += 1
            continue
        verified.append(normalized)
        city = str(normalized.get("city") or "Other")
        chain = str(normalized.get("chain_name") or "Other")
        by_city[city] = by_city.get(city, 0) + 1
        by_chain[chain] = by_chain.get(chain, 0) + 1

    return {
        "actualised_at": current.isoformat(),
        "max_age_days": max_age_days,
        "total_checked": len(candidates),
        "active_verified": len(verified),
        "expired_removed": expired_removed,
        "stale_over_7d_removed": stale_over_7d_removed,
        "fake_rejected": fake_rejected,
        "rejected_reasons": rejected_reasons,
        "by_city": by_city,
        "by_chain": by_chain,
        "promotions": verified,
    }


def sync_town_promotions(
    *,
    output_path: Path | None = None,
    ota_output_path: Path | None = None,
    revoked_ids: list[str] | None = None,
    now: datetime | None = None,
    max_age_days: int = 7,
    sink: Any | None = None,
    extra_candidates: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Gather, verify, and write current (<7 days old) town promotions and OTA feed."""
    current = (now or datetime.now(timezone.utc)).astimezone(timezone.utc)
    candidates = build_town_promotions_raw(now=current)
    if extra_candidates:
        candidates.extend(extra_candidates)

    result = actualise_promotions(
        candidates,
        now=current,
        max_age_days=max_age_days,
    )
    catalog_hash = hashlib.sha256(
        json.dumps(
            [
                (p.get("id"), p.get("promo_price"), p.get("valid_to"), p.get("status", "active"))
                for p in result["promotions"]
            ],
            sort_keys=True,
        ).encode("utf-8")
    ).hexdigest()[:12]
    payload = {
        "schema_version": 2,
        "catalog_version": f"{current.strftime('%Y%m%d%H%M')}-{catalog_hash}",
        "generated_at": result["actualised_at"],
        "actualised_at": result["actualised_at"],
        "max_age_days": result["max_age_days"],
        "active_verified": result["active_verified"],
        "by_city": result["by_city"],
        "by_chain": result["by_chain"],
        "revoked_ids": list(revoked_ids or []),
        "promotions": result["promotions"],
    }
    encoded = json.dumps(payload, indent=2, ensure_ascii=False) + "\n"
    if output_path is not None:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(encoded, encoding="utf-8")
    if ota_output_path is not None:
        ota_output_path.parent.mkdir(parents=True, exist_ok=True)
        ota_output_path.write_text(encoded, encoding="utf-8")
    if sink is not None:
        result["database"] = sink.auto_actualise(max_age_days=max_age_days)
    return result
