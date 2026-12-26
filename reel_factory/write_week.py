#!/usr/bin/env python3
"""PromoMAPS ReelFactory — Stage 1 (`write`):
Reads reel_factory/brief.json, reel_factory/results.json, and live
web/site/catalog/promotions-full.json, then generates a 7-day Reel plan
(`reel_factory/plan_week.json`) with 3 opening hooks (A/B/C) per Reel.
"""

from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
FACTORY_DIR = REPO_ROOT / "reel_factory"
CATALOG_FULL = REPO_ROOT / "web" / "site" / "catalog" / "promotions-full.json"
CATALOG_INDEX = REPO_ROOT / "web" / "site" / "catalog" / "index.json"

DAYS_RO = ["Luni", "Marți", "Miercuri", "Joi", "Vineri", "Sâmbătă", "Duminică"]


def fmt_lei(val: Any) -> str:
    try:
        return f"{float(val):.2f}".replace(".", ",") + " lei"
    except (TypeError, ValueError):
        return ""


def clean_title(raw: str, max_len: int = 38) -> str:
    s = re.sub(r"^\*+", "", raw or "").strip()
    # Remove noisy retailer card suffixes & scraper abbreviations for clean on-screen reading
    s = re.sub(r"\s*\(cu\s+PENNY\s+Card\)", "", s, flags=re.IGNORECASE)
    s = re.sub(r"\bDet\.\s*Aut\.\s*", "Detergent ", s, flags=re.IGNORECASE)
    s = re.sub(r"\bDet\.\s*", "Detergent ", s, flags=re.IGNORECASE)
    s = re.sub(r"\bUniv\.\s*", "Universal ", s, flags=re.IGNORECASE)
    s = re.sub(r"\s+", " ", s).strip()
    if s and s[0].islower():
        s = s[0].upper() + s[1:]
    if len(s) > max_len:
        cut = s[: max_len - 1].rsplit(" ", 1)[0]
        s = (cut if len(cut) >= 16 else s[: max_len - 1]).rstrip(" ,.-") + "…"
    return s


def pick_diverse_deals(promos: list[dict[str, Any]], count: int = 21) -> list[dict[str, Any]]:
    """Select clean, high-discount, visually understandable deals across all 5 chains."""
    filtered: list[dict[str, Any]] = []
    seen_titles: set[str] = set()
    for p in promos:
        title = str(p.get("title") or p.get("product") or "").strip()
        chain = str(p.get("chain_name") or "").strip()
        pct = float(p.get("discount_pct") or 0)
        now_p = float(p.get("promo_price") or 0)
        old_p = float(p.get("regular_price") or 0)
        if not title or not chain or pct < 20 or pct > 75:
            continue
        if now_p <= 1.5 or old_p <= now_p:
            continue
        key = title.lower()[:28]
        if key in seen_titles:
            continue
        seen_titles.add(key)
        filtered.append(
            {
                "id": p.get("id", ""),
                "chain": chain,
                "title": clean_title(title, 42),
                "promo_price": fmt_lei(now_p),
                "regular_price": fmt_lei(old_p),
                "discount_pct": round(pct),
                "savings_val": round(old_p - now_p, 2),
                "savings": fmt_lei(old_p - now_p),
                "valid_to": str(p.get("valid_to") or ""),
            }
        )

    # Round-robin by chain sorted by discount so every day mixes multiple supermarkets
    by_chain: dict[str, list[dict[str, Any]]] = {}
    for item in filtered:
        by_chain.setdefault(item["chain"], []).append(item)
    for ch in by_chain:
        by_chain[ch].sort(key=lambda x: (x["discount_pct"], x["savings_val"]), reverse=True)

    order = ["Kaufland", "Lidl", "Penny", "Carrefour", "Auchan"]
    picked: list[dict[str, Any]] = []
    while len(picked) < count:
        progressed = False
        for ch in order:
            bucket = by_chain.get(ch) or []
            if bucket:
                picked.append(bucket.pop(0))
                progressed = True
                if len(picked) >= count:
                    break
        if not progressed:
            break
    return picked


def build_three_hooks(
    day_idx: int,
    deals: list[dict[str, Any]],
    weights: dict[str, int],
) -> dict[str, dict[str, Any]]:
    top = deals[0]
    total_save = sum(d["savings_val"] for d in deals)
    total_save_str = fmt_lei(total_save)
    max_pct = max(d["discount_pct"] for d in deals)
    chains_str = " · ".join(dict.fromkeys(d["chain"] for d in deals))

    pool = [
        (
            "pain_point",
            f"Tot mai răsfoiești 5 pliante înainte de cumpărături?",
            f"Uite {len(deals)} reduceri reale de azi din {chains_str}.",
        ),
        (
            "shock_number",
            f"-{max_pct}% azi la supermarket. Uite unde!",
            f"Doar din 3 produse economisești {total_save_str}.",
        ),
        (
            "direct_question",
            f"De ce să plătești {top['regular_price']} când azi e {top['promo_price']}?",
            f"Verificat azi în {top['chain']} + încă 2 oferte tari.",
        ),
        (
            "local_curiosity",
            f"3 reduceri de azi pe care 90% le ratează la raft.",
            f"Găsite automat pe hartă în 42 de orașe.",
        ),
        (
            "myth_bust",
            f"Același coș, cu {total_save_str} mai ieftin azi.",
            f"Fără pliante, fără reclame, direct pe telefon.",
        ),
    ]

    # Sort archetypes by learned performance weight (descending), rotated by day_idx for variety
    pool.sort(key=lambda item: weights.get(item[0], 1), reverse=True)
    rotated = pool[day_idx % len(pool) :] + pool[: day_idx % len(pool)]
    chosen = rotated[:3]

    hooks: dict[str, dict[str, Any]] = {}
    for label, (archetype, headline, subline) in zip(["A", "B", "C"], chosen):
        hooks[label] = {
            "archetype": archetype,
            "headline": headline,
            "subline": subline,
            "caption_words": headline.split(),
        }
    return hooks


def main() -> None:
    brief = json.loads((FACTORY_DIR / "brief.json").read_text(encoding="utf-8"))
    results = json.loads((FACTORY_DIR / "results.json").read_text(encoding="utf-8"))
    index_data = json.loads(CATALOG_INDEX.read_text(encoding="utf-8"))
    full_data = json.loads(CATALOG_FULL.read_text(encoding="utf-8"))

    weights = results.get("winning_archetypes") or {}
    deals_pool = pick_diverse_deals(full_data.get("promotions", []), count=21)
    stores_count = int(index_data.get("stores_covered") or 323)
    cities_count = int(index_data.get("cities_covered") or 42)
    today_iso = datetime.now(timezone.utc).strftime("%Y-%m-%d")

    reels: list[dict[str, Any]] = []
    for day_idx, day_name in enumerate(DAYS_RO):
        day_deals = deals_pool[day_idx * 3 : day_idx * 3 + 3]
        if len(day_deals) < 3:
            day_deals = deals_pool[:3]
        hooks = build_three_hooks(day_idx, day_deals, weights)
        total_save = fmt_lei(sum(d["savings_val"] for d in day_deals))
        deal_lines = "\n".join(
            f"• {d['chain']}: {d['title']} — {d['promo_price']} (de la {d['regular_price']}, -{d['discount_pct']}%)"
            for d in day_deals
        )
        caption_ro = (
            f"3 reduceri verificate azi ({today_iso}) — economisești {total_save} doar din astea:\n"
            f"{deal_lines}\n\n"
            f"Toate ofertele din Kaufland, Lidl, Auchan, Carrefour și Penny pe o singură hartă, gratuit și fără reclame ({cities_count} orașe, {stores_count}+ magazine).\n"
            f"📲 Descarcă aplicația gratuită PromoMAPS: {brief['cta_url']}\n\n"
            f"#PromoMAPS #reduceri #oferte #supermarket #romania #cumparaturi"
        )
        reels.append(
            {
                "day_index": day_idx,
                "day_name": day_name,
                "date": today_iso,
                "hooks": hooks,
                "story": day_deals,
                "offer": {
                    "headline": brief["primary_offer_cta"],
                    "subline": f"5 supermarketuri · {stores_count}+ magazine · {cities_count} orașe · 0 reclame",
                    "url_display": "promomaps.web.app/#descarca",
                },
                "caption_ro": caption_ro,
            }
        )

    plan = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "brand": brief["brand_name"],
        "reels": reels,
    }
    out_path = FACTORY_DIR / "plan_week.json"
    out_path.write_text(json.dumps(plan, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"PLAN_OK: generated {len(reels)} reels (21 hook variants A/B/C) -> {out_path}")


if __name__ == "__main__":
    main()
