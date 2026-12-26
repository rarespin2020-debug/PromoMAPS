#!/usr/bin/env python3
"""Prepare context for the next scheduled PromoMAPS Facebook post from live catalog & schedule."""
from __future__ import annotations

import datetime as dt
import json
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path("/Users/dumitrut/Documents/test claudiu")
CATALOG_PATH = ROOT / "web/site/catalog/promotions.json"
SCHEDULE_PATH = ROOT / "logs/facebook_post_schedule.json"


def main() -> None:
    tz = ZoneInfo("Europe/Bucharest")
    now = dt.datetime.now(tz)
    today_str = now.strftime("%Y-%m-%d")

    schedule = json.loads(SCHEDULE_PATH.read_text(encoding="utf-8"))
    catalog = json.loads(CATALOG_PATH.read_text(encoding="utf-8"))

    promotions = catalog.get("promotions", [])
    active = [p for p in promotions if (p.get("valid_to") or "9999-12-31") >= today_str]

    history = schedule.get("history", [])
    posted_themes_recent = [h.get("theme_id") for h in history[-3:]]
    posted_today = [h for h in history if h.get("date") == today_str]

    # 1. Pick theme: match holiday calendar for today first (if not already posted),
    # otherwise pick next unposted holiday entry <= today or rotate evergreen themes.
    selected_theme = None
    for entry in schedule.get("holiday_calendar", []):
        if entry["date"] == today_str and entry["theme_id"] not in [h.get("theme_id") for h in history]:
            selected_theme = entry
            break

    if selected_theme is None:
        rotation = schedule.get("recurring_rotation", [])
        last_rot_idx = -1
        rot_ids = [r["theme_id"] for r in rotation]
        for h in reversed(history):
            if h.get("theme_id") in rot_ids:
                last_rot_idx = rot_ids.index(h["theme_id"])
                break
        next_idx = (last_rot_idx + 1) % len(rotation) if rotation else 0
        selected_theme = rotation[next_idx] if rotation else {"theme_id": "top_3_deals", "title": "Top 3 Reduceri", "focus": ""}

    # 2. Extract top unique deals per chain + deals expiring today/tomorrow
    tomorrow_str = (now + dt.timedelta(days=1)).strftime("%Y-%m-%d")
    by_chain: dict[str, list[dict]] = {}
    expiring_soon: list[dict] = []

    seen_titles: set[tuple[str, str]] = set()
    for p in sorted(active, key=lambda x: x.get("discount_pct") or 0, reverse=True):
        chain = p.get("chain_name") or "Magazin"
        title = p.get("title") or p.get("product") or ""
        key = (chain, title)
        if key in seen_titles or not title:
            continue
        seen_titles.add(key)

        item = {
            "id": p.get("id"),
            "chain": chain,
            "title": title,
            "promo_price": p.get("promo_price"),
            "regular_price": p.get("regular_price"),
            "discount_pct": round(p.get("discount_pct") or 0),
            "category": p.get("category"),
            "valid_to": p.get("valid_to"),
            "image_url": p.get("image_url"),
        }
        by_chain.setdefault(chain, [])
        if len(by_chain[chain]) < 6:
            by_chain[chain].append(item)
        if p.get("valid_to") in (today_str, tomorrow_str) and len(expiring_soon) < 8:
            expiring_soon.append(item)

    output = {
        "today": today_str,
        "now_iso": now.isoformat(),
        "already_posted_today": posted_today,
        "recent_theme_ids": posted_themes_recent,
        "selected_theme": selected_theme,
        "catalog_summary": {
            "catalog_version": catalog.get("catalog_version"),
            "generated_at": catalog.get("generated_at"),
            "cities_covered": catalog.get("cities_covered"),
            "active_count": len(active),
            "by_chain": catalog.get("by_chain"),
        },
        "expiring_today_or_tomorrow": expiring_soon,
        "top_deals_by_chain": by_chain,
    }
    print(json.dumps(output, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
