#!/usr/bin/env python3
"""Scan active Lidl Romania campaign pages and save unique discounted offers."""
import concurrent.futures
import json
import re
import subprocess
import sys
import urllib.robotparser
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
DATA_DIR = SCRIPT_DIR / "data"
DATA_DIR.mkdir(parents=True, exist_ok=True)

sys.path.insert(0, str(REPO_ROOT / "scripts"))
from promo_ingest.config import load_config
from promo_ingest.tv_ads import parse_lidl_featured_grid

UA = "PromoMAPSBot/1.0 (+https://promomaps.web.app/support.html)"


def fetch(url: str) -> str:
    p = subprocess.run(["curl", "-sS", "-L", "--max-time", "18", "-A", UA, url], capture_output=True)
    return p.stdout.decode("utf-8", "replace") if p.returncode == 0 else ""


def main():
    rp = urllib.robotparser.RobotFileParser()
    robots_txt = fetch("https://www.lidl.ro/robots.txt")
    if robots_txt:
        rp.parse(robots_txt.splitlines())
    if not (rp.can_fetch("PromoMAPSBot", "https://www.lidl.ro/") and rp.can_fetch("*", "https://www.lidl.ro/")):
        print("SKIPPED Lidl: disallowed by robots.txt")
        (DATA_DIR / "live_lidl_extra.json").write_text("[]", "utf-8")
        return

    home = fetch("https://www.lidl.ro/")
    links = sorted(
        set(re.findall(r"https://www\.lidl\.ro/c/[a-zA-Z0-9_-]+/a\d+|/c/[a-zA-Z0-9_-]+/a\d+", home))
    )
    full_links = []
    for link in links:
        u = link if link.startswith("http") else f"https://www.lidl.ro{link}"
        if u not in full_links and rp.can_fetch("PromoMAPSBot", u) and rp.can_fetch("*", u):
            full_links.append(u)
    priority_kw = (
        "super-weekend", "oferte-de-joi", "piata-lidl", "brutaria-lidl",
        "oferte-de-luni", "lidl-plus", "ieftin", "reduceri", "aliment", "carne", "lactate",
    )
    full_links.sort(key=lambda u: (0 if any(k in u.lower() for k in priority_kw) else 1, u))
    targets = ["https://www.lidl.ro/"] + full_links[:40]
    print(f"Found {len(full_links)} Lidl campaign links; scanning {len(targets)}")

    cfg = load_config(REPO_ROOT / "sources.romania.json")
    lidl_chain = next(c for c in cfg.chains if c.slug == "lidl-ro")
    all_lidl = {}

    def fetch_page(u):
        return u, (home if u == "https://www.lidl.ro/" else fetch(u))

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
        pages = list(ex.map(fetch_page, targets))

    for url, html in pages:
        _, promos = parse_lidl_featured_grid(html, chain=lidl_chain, source_url=url, source_key="lidl-ro-weekly")
        if promos:
            print(f"  {url} -> {len(promos)} discounted deals")
        for pr in promos:
            title = pr.title
            if "lidl-plus" in url.lower() and "lidl plus" not in title.lower():
                title = f"{title} (cu Lidl Plus)"
            if pr.image_url and title not in all_lidl:
                all_lidl[title] = {
                    "title": title,
                    "product": pr.product_name,
                    "promo_price": pr.promo_price,
                    "regular_price": pr.regular_price,
                    "valid_from": pr.valid_from.isoformat() if pr.valid_from else None,
                    "valid_to": pr.valid_to.isoformat() if pr.valid_to else None,
                    "image_url": pr.image_url,
                    "source_url": pr.source_url,
                    "category": pr.category,
                }

    out = DATA_DIR / "live_lidl_extra.json"
    out.write_text(json.dumps(list(all_lidl.values()), indent=2, ensure_ascii=False), "utf-8")
    print(f"Total unique live Lidl deals: {len(all_lidl)}")


if __name__ == "__main__":
    main()
