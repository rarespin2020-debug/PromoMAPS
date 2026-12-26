#!/usr/bin/env python3
"""Generate 42 data-backed city SEO pages (/oras/<slug>.html), refresh the 5 chain
pages with live deals + high-intent Romanian catalog/pliant metadata, inject static
city links into index.html, and regenerate sitemap.xml with fresh lastmod dates.

Designed to be called standalone OR automatically at the end of
scripts/auto_catalog/build_and_verify_catalog.py.
"""

from __future__ import annotations

import html
import json
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
SITE_DIR = REPO_ROOT / "web" / "site"
CATALOG_DIR = SITE_DIR / "catalog"
ORAS_DIR = SITE_DIR / "oras"

SITE_ORIGIN = "https://promomaps.web.app"
CSS_VERSION = "26"
JS_VERSION = "18"

DISPLAY_NAME_OVERRIDES = {
    "Bucharest": "București",
}

CHAIN_PAGES = [
    {
        "chain": "Kaufland",
        "file": "kaufland.html",
        "title": "Catalog Kaufland azi · Oferte săptămâna aceasta | PromoMAPS",
        "h1": "Catalog Kaufland azi: oferte săptămâna aceasta și reduceri verificate.",
        "desc": "Vezi pliantul și catalogul Kaufland din săptămâna aceasta în 42 de orașe din România. Compară reduceri zilnice pe alimente, casă și curățenie, cu hartă și coș gratuit.",
        "lead": "Toate reducerile verificate din catalogul Kaufland al săptămânii curente în cele 42 de orașe reședință, cu adrese exacte pe hartă și coș rapid de cumpărături.",
        "faq": [
            ("Când se actualizează catalogul Kaufland pe PromoMAPS?",
             "Ofertele Kaufland sunt verificate automat în fiecare dimineață la 09:00, iar promoțiile expirate sunt eliminate imediat."),
            ("Sunt incluse și reducerile cu Kaufland Card?",
             "Da, acolo unde o reducere din pliant necesită Kaufland Card, acest lucru este menționat în titlul sau detaliile ofertei. Prețul de la raft prevalează întotdeauna."),
        ],
    },
    {
        "chain": "Lidl",
        "file": "lidl.html",
        "title": "Catalog Lidl azi · Oferte săptămâna aceasta | PromoMAPS",
        "h1": "Catalog Lidl azi: oferte săptămâna aceasta și reduceri verificate.",
        "desc": "Explorează catalogul Lidl din săptămâna aceasta în 42 de orașe din România. Vezi reduceri la alimente, produse proaspete și oferte de weekend, cu hartă și coș gratuit.",
        "lead": "Reducerile verificate din pliantul Lidl de luni, joi și weekend, actualizate zilnic pentru toate cele 42 de orașe din România, fără reclame și fără cont.",
        "faq": [
            ("Când apar ofertele noi din catalogul Lidl?",
             "Catalogul Lidl se reînnoiește săptămânal (oferte de luni, joi și Super Weekend), iar PromoMAPS sincronizează zilnic promoțiile active."),
            ("Pot vedea ce magazine Lidl sunt aproape de mine?",
             "Da, atât în aplicația gratuită PromoMAPS cât și pe paginile de oraș găsești magazinele Lidl cu adresă și program."),
        ],
    },
    {
        "chain": "Auchan",
        "file": "auchan.html",
        "title": "Catalog Auchan azi · Oferte săptămâna aceasta | PromoMAPS",
        "h1": "Catalog Auchan azi: oferte săptămâna aceasta și reduceri verificate.",
        "desc": "Descoperă reducerile și catalogul Auchan din săptămâna aceasta în România. Compară prețuri la alimente, produse pentru casă și electrocasnice gratuit în PromoMAPS.",
        "lead": "Oferte verificate zilnic din hipermarketurile și supermarketurile Auchan din România, comparate clar cu celelalte 4 mari lanțuri.",
        "faq": [
            ("Cât de des sunt actualizate reducerile Auchan?",
             "Prețurile și ofertele Auchan sunt re-verificate automat în fiecare dimineață. Stocul și prețul final de la raft prevalează."),
            ("Cum compar un produs Auchan cu Kaufland sau Lidl?",
             "Folosește căutarea din catalogul PromoMAPS și adaugă produsele în coșul rapid pentru a vedea economia totală."),
        ],
    },
    {
        "chain": "Carrefour",
        "file": "carrefour.html",
        "title": "Catalog Carrefour azi · Oferte săptămâna aceasta | PromoMAPS",
        "h1": "Catalog Carrefour azi: oferte săptămâna aceasta și reduceri verificate.",
        "desc": "Vezi ofertele și catalogul Carrefour din săptămâna aceasta în 42 de orașe din România. Compară reduceri la alimente, băuturi și casă gratuit pe PromoMAPS.",
        "lead": "Reducerile active din catalogul Carrefour România, actualizate zilnic și grupate clar pe orașe și categorii.",
        "faq": [
            ("Acoperă PromoMAPS toate orașele cu magazine Carrefour?",
             "Da, catalogul acoperă toate cele 42 de orașe reședință din România unde există magazine Carrefour active."),
            ("Este aplicația PromoMAPS gratuită?",
             "Da, 100% gratuită, fără reclame și fără cont obligatoriu."),
        ],
    },
    {
        "chain": "Penny",
        "file": "penny.html",
        "title": "Catalog Penny azi · Oferte săptămâna aceasta | PromoMAPS",
        "h1": "Catalog Penny azi: oferte săptămâna aceasta și reduceri verificate.",
        "desc": "Vezi pliantul și catalogul Penny din săptămâna aceasta în 42 de orașe din România, inclusiv reducerile cu PENNY Card, actualizate zilnic gratuit pe PromoMAPS.",
        "lead": "Toate reducerile verificate din pliantul Penny al săptămânii curente (inclusiv promoțiile cu PENNY Card), cu hartă a magazinelor și coș rapid.",
        "faq": [
            ("Sunt marcate ofertele care necesită PENNY Card?",
             "Da, promoțiile condiționate de PENNY Card sunt etichetate explicit ca să știi exact prețul de la casă."),
            ("Când expiră ofertele din catalogul Penny?",
             "Fiecare card afișează data de valabilitate verificată din pliant, iar ofertele expirate dispar automat."),
        ],
    },
]

MAJOR_CITY_LINKS = [
    ("București", "bucharest"),
    ("Cluj-Napoca", "cluj-napoca"),
    ("Timișoara", "timisoara"),
    ("Iași", "iasi"),
    ("Constanța", "constanta"),
    ("Brașov", "brasov"),
    ("Oradea", "oradea"),
    ("Satu Mare", "satu-mare"),
]


def display_city(name: str) -> str:
    return DISPLAY_NAME_OVERRIDES.get(name, name)


def fmt_lei(val: Any) -> str:
    try:
        return f"{float(val):.2f}".replace(".", ",") + " lei"
    except (TypeError, ValueError):
        return ""


def esc(val: Any) -> str:
    return html.escape(str(val or ""), quote=True)


def render_deal_cards_html(deals: list[dict[str, Any]], limit: int = 12) -> str:
    cards: list[str] = []
    seen: set[str] = set()
    for p in deals:
        title = str(p.get("title") or p.get("product") or "").strip()
        chain = str(p.get("chain_name") or "").strip()
        if not title:
            continue
        key = f"{chain.lower()}::{title.lower()}"
        if key in seen:
            continue
        seen.add(key)

        pct = round(float(p.get("discount_pct") or 0))
        now_s = fmt_lei(p.get("promo_price"))
        old_p = p.get("regular_price")
        old_s = fmt_lei(old_p) if old_p and float(old_p) > float(p.get("promo_price") or 0) else ""
        pid = esc(p.get("id", ""))
        store = esc(p.get("store_name") or chain)
        valid_to = str(p.get("valid_to") or "").strip()
        meta_line = f"{store} · Valabil până la {esc(valid_to)}" if valid_to else store
        old_html = f'<span class="price-old">{esc(old_s)}</span>' if old_s else ""
        badge = f"-{pct}% · {esc(chain)}" if pct > 0 else esc(chain)

        cards.append(
            f"""          <article class="deal-card">
            <span class="badge-ok">{badge}</span>
            <h3><a href="/p/{pid}">{esc(title)}</a></h3>
            <div class="price-row">
              <span class="price-now">{esc(now_s)}</span>
              {old_html}
            </div>
            <div class="deal-store">{meta_line}</div>
            <div class="deal-card-actions">
              <a class="deal-card-link" href="/p/{pid}">Vezi oferta →</a>
            </div>
          </article>"""
        )
        if len(cards) >= limit:
            break
    return "\n".join(cards)


def build_itemlist_json(deals: list[dict[str, Any]], limit: int = 8) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    seen: set[str] = set()
    for p in deals:
        title = str(p.get("title") or p.get("product") or "").strip()
        pid = str(p.get("id") or "").strip()
        if not title or not pid or title.lower() in seen:
            continue
        seen.add(title.lower())
        out.append(
            {
                "@type": "ListItem",
                "position": len(out) + 1,
                "name": title,
                "url": f"{SITE_ORIGIN}/p/{pid}",
            }
        )
        if len(out) >= limit:
            break
    return out


def shared_header_html(active_href: str = "") -> str:
    links = [
        ("/", "Acasă"),
        ("/kaufland.html", "Kaufland"),
        ("/lidl.html", "Lidl"),
        ("/auchan.html", "Auchan"),
        ("/carrefour.html", "Carrefour"),
        ("/penny.html", "Penny"),
        ("/update.html", "Actualizări"),
    ]
    nav_items = "\n          ".join(
        f'<a href="{href}"' + (' aria-current="page"' if href == active_href else "") + f">{label}</a>"
        for href, label in links
    )
    return f"""  <div class="top-strip">
    <div class="container top-strip__inner">
      <span class="top-strip__fact">Oferte verificate zilnic în 42 de orașe din România</span>
      <a class="top-strip__link" href="/#descarca">Descarcă aplicația PromoMAPS gratuit</a>
    </div>
  </div>

  <header class="site-header" id="site-header">
    <div class="container header-inner">
      <div class="header-left">
        <a class="brand" href="/" aria-label="PromoMAPS, acasă">
          <img class="brand-mark" src="/assets/promomap-logo-192.webp" alt="" width="28" height="28">
          <span>PromoMAPS</span>
        </a>
        <nav class="nav-links" aria-label="Meniu principal">
          {nav_items}
        </nav>
      </div>
      <div class="header-utils">
        <button type="button" class="theme-toggle-btn" id="theme-toggle-btn" aria-label="Comută modul luminos și întunecat" title="Mod luminos sau întunecat">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
            <circle cx="12" cy="12" r="4"/>
            <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M4.93 19.07l1.41-1.41M17.66 6.34l1.41-1.41"/>
          </svg>
        </button>
        <button type="button" class="icon-util-btn" id="header-basket-btn" aria-label="Deschide coșul tău rapid" title="Coș rapid">
          <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
            <circle cx="9" cy="20" r="1.4"/>
            <circle cx="17" cy="20" r="1.4"/>
            <path d="M3 4h2.5l2.2 11h10.8l2-8H6.5"/>
          </svg>
          <span id="header-basket-count" class="icon-util-badge" hidden>0</span>
        </button>
        <a class="dose-btn dose-btn--primary header-cta" href="/#descarca">Descarcă aplicația</a>
      </div>
    </div>
  </header>"""


def shared_footer_and_modals_html() -> str:
    return """  <footer class="site-footer">
    <div class="container">
      <div class="editorial-footer-bottom">
        <span>© 2026 PromoMAPS România, https://promomaps.web.app</span>
        <span><a href="/">Catalog complet</a> · <a href="/update.html">Actualizări</a> · <a href="/support.html">Ajutor</a> · <a href="/status.html">Stare</a> · <a href="/privacy.html">Confidențialitate</a> · <a href="/terms.html">Termeni</a></span>
      </div>
    </div>
  </footer>

  <div id="mobile-app-nudge" class="mobile-app-nudge" hidden role="region" aria-label="Descarcă aplicația PromoMAPS">
    <div class="mobile-app-nudge__icon" aria-hidden="true">
      <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
        <path d="M21 10c0 7-9 13-9 13s-9-6-9-13a9 9 0 0 1 18 0z"/>
        <circle cx="12" cy="10" r="3"/>
      </svg>
    </div>
    <div class="mobile-app-nudge__text">
      <strong>Hartă GPS + 323 magazine</strong>
      <span>Gratuit · 0 reclame · Android &amp; iOS</span>
    </div>
    <a href="/#descarca" class="mobile-app-nudge__cta" style="display:inline-flex;align-items:center;text-decoration:none;">Descarcă</a>
    <button type="button" id="mobile-nudge-dismiss" class="mobile-app-nudge__close" aria-label="Închide bara">✕</button>
  </div>

  <div id="web-basket-bar" class="web-basket-bar" hidden role="region" aria-label="Coșul tău rapid">
    <span id="web-basket-summary" class="web-basket-summary">Coș: 0 produse</span>
    <button type="button" id="web-basket-open" class="web-basket-open-btn">Vezi coșul</button>
  </div>

  <div id="basket-modal-backdrop" class="modal-backdrop" role="dialog" aria-modal="true" aria-labelledby="basket-modal-title">
    <div class="download-modal">
      <div class="modal-header">
        <h3 id="basket-modal-title">Coșul tău rapid PromoMAPS</h3>
        <button type="button" id="basket-modal-close" class="modal-close-btn" aria-label="Închide coșul">✕</button>
      </div>
      <div class="modal-body">
        <p id="basket-modal-totals" class="basket-totals-note"></p>
        <ul id="basket-modal-list" class="basket-list-items"></ul>
        <button type="button" id="basket-whatsapp-btn" class="dose-btn dose-btn--whatsapp" hidden>
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
            <path d="M21 11.5a8.38 8.38 0 0 1-.9 3.8 8.5 8.5 0 0 1-7.6 4.7 8.38 8.38 0 0 1-3.8-.9L3 21l1.9-5.7a8.38 8.38 0 0 1-.9-3.8 8.5 8.5 0 0 1 4.7-7.6 8.38 8.38 0 0 1 3.8-.9h.5a8.48 8.48 0 0 1 8 8v.5z"/>
          </svg>
          <span>Trimite lista pe WhatsApp</span>
        </button>
        <div class="modal-action-bar">
          <button type="button" id="basket-clear-btn" class="dose-btn dose-btn--quiet dose-btn--sm">Golește coșul</button>
          <a class="dose-btn dose-btn--primary dose-btn--sm" href="/#descarca" id="basket-download-cta">Descarcă aplicația</a>
        </div>
      </div>
    </div>
  </div>"""


def generate_city_pages(index_data: dict[str, Any]) -> list[dict[str, Any]]:
    ORAS_DIR.mkdir(parents=True, exist_ok=True)
    cities = sorted(index_data.get("cities", []), key=lambda c: display_city(c["name"]).lower())
    generated_cities: list[dict[str, Any]] = []

    for idx, city in enumerate(cities):
        raw_name = city["name"]
        ro_name = display_city(raw_name)
        slug = city["slug"]
        shard_path = CATALOG_DIR / "cities" / f"{slug}.json"
        if not shard_path.exists():
            continue

        shard = json.loads(shard_path.read_text(encoding="utf-8"))
        promos = shard.get("promotions", [])
        promos_sorted = sorted(promos, key=lambda p: float(p.get("discount_pct") or 0), reverse=True)

        # Extract unique local stores & chains in this city
        stores_by_id: dict[str, dict[str, Any]] = {}
        chains_present: list[str] = []
        for p in promos:
            ch = str(p.get("chain_name") or "").strip()
            if ch and ch not in chains_present:
                chains_present.append(ch)
            sid = str(p.get("store_id") or p.get("store_name") or "")
            if sid and sid not in stores_by_id:
                stores_by_id[sid] = {
                    "chain": ch,
                    "name": str(p.get("store_name") or ch),
                    "address": str(p.get("store_address") or ro_name),
                    "hours": p.get("opening_hours") or {},
                }

        chains_present.sort()
        chains_text = ", ".join(chains_present) if chains_present else "Kaufland, Lidl, Auchan, Carrefour și Penny"
        deals_count = len(promos)
        stores_count = max(len(stores_by_id), int(city.get("stores") or 0))
        canonical = f"{SITE_ORIGIN}/oras/{slug}.html"

        page_title = f"Reduceri supermarket {ro_name} azi ({deals_count} oferte) | PromoMAPS"
        if len(page_title) > 64:
            page_title = f"Reduceri {ro_name} azi ({deals_count} oferte) | PromoMAPS"

        meta_desc = (
            f"Vezi {deals_count} reduceri verificate azi în {ro_name} din {stores_count} magazine "
            f"({chains_text}). Compară oferte din cataloagele săptămânii și salvează coșul gratuit."
        )

        # Neighboring city links (next 8 cities cyclically so every city has strong internal links)
        related_links_html = []
        for offset in range(1, 9):
            other = cities[(idx + offset) % len(cities)]
            other_ro = display_city(other["name"])
            related_links_html.append(
                f'<a class="service-pill-link" href="/oras/{esc(other["slug"])}.html">Reduceri {esc(other_ro)}</a>'
            )

        # Store directory list items
        store_items_html = []
        for st in sorted(stores_by_id.values(), key=lambda x: (x["chain"], x["name"])):
            hours = st.get("hours") or {}
            hours_str = ""
            if isinstance(hours, dict) and hours:
                parts = [f"{k}: {v}" for k, v in hours.items()]
                hours_str = " · " + ", ".join(parts)
            store_items_html.append(
                f'          <li class="city-store-item"><strong>{esc(st["name"])}</strong><span>{esc(st["address"])}{esc(hours_str)}</span></li>'
            )
        stores_section_html = ""
        if store_items_html:
            stores_section_html = f"""    <section class="section section-subtle" aria-label="Magazine verificate în {esc(ro_name)}">
      <div class="container">
        <div class="section-head">
          <h2>Magazine verificate în {esc(ro_name)} ({stores_count})</h2>
          <p>Locații mapate prin OpenStreetMap cu oferte active în {esc(ro_name)}. În aplicația PromoMAPS deschizi direct ruta GPS către magazin.</p>
        </div>
        <ul class="city-stores-grid">
{chr(10).join(store_items_html)}
        </ul>
      </div>
    </section>"""

        city_compare_html = render_city_comparison_table(ro_name, promos_sorted, stores_by_id)

        ld_json = json.dumps(
            {
                "@context": "https://schema.org",
                "@graph": [
                    {
                        "@type": "Organization",
                        "@id": f"{SITE_ORIGIN}/#organization",
                        "name": "PromoMAPS",
                        "url": f"{SITE_ORIGIN}/",
                        "logo": f"{SITE_ORIGIN}/assets/promomap-logo-512.png",
                    },
                    {
                        "@type": "BreadcrumbList",
                        "itemListElement": [
                            {"@type": "ListItem", "position": 1, "name": "Acasă", "item": f"{SITE_ORIGIN}/"},
                            {"@type": "ListItem", "position": 2, "name": f"Reduceri {ro_name}", "item": canonical},
                        ],
                    },
                    {
                        "@type": "CollectionPage",
                        "name": f"Reduceri supermarket {ro_name} azi",
                        "description": meta_desc,
                        "url": canonical,
                        "inLanguage": "ro-RO",
                        "isPartOf": {"@id": f"{SITE_ORIGIN}/#website"},
                        "mainEntity": {
                            "@type": "ItemList",
                            "name": f"Oferte active azi în {ro_name}",
                            "itemListElement": build_itemlist_json(promos_sorted, limit=8),
                        },
                    },
                ],
            },
            ensure_ascii=False,
            indent=2,
        )

        deal_cards = render_deal_cards_html(promos_sorted, limit=12)

        html_doc = f"""<!DOCTYPE html>
<html lang="ro" data-text-size="large">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{esc(page_title)}</title>
  <meta name="description" content="{esc(meta_desc)}">
  <link rel="canonical" href="{canonical}">
  <meta property="og:title" content="{esc(page_title)}">
  <meta property="og:description" content="{esc(meta_desc)}">
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="PromoMAPS">
  <meta property="og:url" content="{canonical}">
  <meta property="og:image" content="{SITE_ORIGIN}/assets/promomap-logo-512.png">
  <link rel="icon" type="image/png" href="/assets/favicon-64.png">
  <link rel="apple-touch-icon" href="/assets/promomap-logo-192.png">
  <script type="application/ld+json">
{ld_json}
  </script>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,600;12..96,700;12..96,800&family=Plus+Jakarta+Sans:wght@400;500;600;700;800&family=DM+Mono:wght@400;500&display=swap" rel="stylesheet">
  <script src="/theme-init.js?v=1"></script>
  <link rel="stylesheet" href="/styles.css?v={CSS_VERSION}">
  <script defer src="/site.js?v={JS_VERSION}"></script>
</head>
<body data-default-city="{esc(raw_name)}">
  <a class="skip-link" href="#main-content">Mergi direct la conținut</a>

{shared_header_html()}

  <main id="main-content">
    <section class="service-hero">
      <div class="container">
        <nav class="breadcrumb-nav" aria-label="Breadcrumb">
          <a href="/">Acasă</a>
          <span aria-hidden="true">/</span>
          <span>Reduceri {esc(ro_name)}</span>
        </nav>
        <h1>Reduceri supermarket {esc(ro_name)} azi: {deals_count} oferte din {stores_count} magazine.</h1>
        <p class="service-hero__lead">Catalog live actualizat zilnic pentru <strong>{esc(ro_name)}</strong> ({esc(chains_text)}). Filtrează rapid după magazin, compară prețurile din pliant și trimite lista pe WhatsApp sau deschide harta GPS în aplicația gratuită.</p>
        <div class="action-row service-hero__actions">
          <a class="dose-btn dose-btn--primary" href="/#descarca">Descarcă aplicația gratuit</a>
          <a class="dose-btn dose-btn--quiet" href="#oferte-azi">Vezi cele {deals_count} oferte din {esc(ro_name)}</a>
        </div>
        <div class="service-pills-bar" aria-label="Cataloage pe supermarketuri">
          <a class="service-pill-link" href="/kaufland.html">Catalog Kaufland</a>
          <a class="service-pill-link" href="/lidl.html">Catalog Lidl</a>
          <a class="service-pill-link" href="/auchan.html">Catalog Auchan</a>
          <a class="service-pill-link" href="/carrefour.html">Catalog Carrefour</a>
          <a class="service-pill-link" href="/penny.html">Catalog Penny</a>
        </div>
      </div>
    </section>

    <section id="oferte-azi" class="section">
      <div class="container">
        <div class="section-head">
          <h2>Oferte verificate azi în {esc(ro_name)}</h2>
          <p id="live-catalog-stats">{deals_count} reduceri active în {esc(ro_name)} · Prețul și stocul de la raft prevalează.</p>
        </div>

        <div class="explorer-toolbar" role="search" aria-label="Filtrare oferte {esc(ro_name)}">
          <div class="explorer-top-row">
            <input type="search" id="explorer-search" class="explorer-input" placeholder="Caută produs în {esc(ro_name)}…" autocomplete="off" aria-label="Caută produs">
            <select id="explorer-city" class="explorer-select" aria-label="Alege orașul">
              <option value="{esc(raw_name)}">{esc(ro_name)} ({deals_count} oferte)</option>
            </select>
            <select id="explorer-sort" class="explorer-select" aria-label="Sortează ofertele">
              <option value="discount">Reducere maximă (%)</option>
              <option value="price_asc">Cel mai mic preț (lei)</option>
              <option value="savings">Economie maximă (lei)</option>
              <option value="expiry">Expiră cel mai curând</option>
            </select>
          </div>
          <div class="explorer-filters-row">
            <div class="pill-group" id="chain-pills" role="group" aria-label="Filtrează după magazin">
              <button type="button" class="filter-pill active" data-chain="all">Toate magazinele</button>
              <button type="button" class="filter-pill" data-chain="Kaufland">Kaufland</button>
              <button type="button" class="filter-pill" data-chain="Lidl">Lidl</button>
              <button type="button" class="filter-pill" data-chain="Auchan">Auchan</button>
              <button type="button" class="filter-pill" data-chain="Carrefour">Carrefour</button>
              <button type="button" class="filter-pill" data-chain="Penny">Penny</button>
            </div>
          </div>
          <div class="explorer-results-meta">
            <span id="explorer-count" aria-live="polite">Se afișează ofertele active din {esc(ro_name)}…</span>
            <button type="button" id="explorer-reset" class="dose-btn dose-btn--quiet dose-btn--sm" hidden>Resetează filtrele</button>
          </div>
        </div>

        <div id="live-deals-grid" class="deals-grid">
{deal_cards}
        </div>
        <div class="load-more-wrap">
          <button type="button" id="explorer-load-more" class="dose-btn dose-btn--quiet" hidden>Încarcă mai multe oferte</button>
        </div>
      </div>
    </section>

{city_compare_html}

{stores_section_html}

    <section class="section" aria-label="Alte orașe acoperite de PromoMAPS">
      <div class="container">
        <div class="section-head">
          <h2>Alte orașe cu oferte live</h2>
          <p>PromoMAPS verifică zilnic ofertele în toate cele 42 de orașe reședință ale României.</p>
        </div>
        <div class="service-pills-bar">
          {" ".join(related_links_html)}
          <a class="service-pill-link" href="/#orase">Toate cele 42 de orașe →</a>
        </div>
      </div>
    </section>
  </main>

{shared_footer_and_modals_html()}
</body>
</html>
"""
        (ORAS_DIR / f"{slug}.html").write_text(html_doc, encoding="utf-8")
        generated_cities.append({"name": raw_name, "ro_name": ro_name, "slug": slug, "deals": deals_count})

    return generated_cities


def upgrade_chain_pages(full_promos: list[dict[str, Any]]) -> None:
    major_links_html = " ".join(
        f'<a class="service-pill-link" href="/oras/{slug}.html">Oferte {esc(label)}</a>'
        for label, slug in MAJOR_CITY_LINKS
    )

    for cfg in CHAIN_PAGES:
        chain = cfg["chain"]
        filename = cfg["file"]
        canonical = f"{SITE_ORIGIN}/{filename}"
        chain_promos = [p for p in full_promos if str(p.get("chain_name") or "") == chain]
        chain_promos.sort(key=lambda p: float(p.get("discount_pct") or 0), reverse=True)

        deal_cards = render_deal_cards_html(chain_promos, limit=12)
        ld_json = json.dumps(
            {
                "@context": "https://schema.org",
                "@graph": [
                    {
                        "@type": "Organization",
                        "@id": f"{SITE_ORIGIN}/#organization",
                        "name": "PromoMAPS",
                        "url": f"{SITE_ORIGIN}/",
                        "logo": f"{SITE_ORIGIN}/assets/promomap-logo-512.png",
                    },
                    {
                        "@type": "BreadcrumbList",
                        "itemListElement": [
                            {"@type": "ListItem", "position": 1, "name": "Acasă", "item": f"{SITE_ORIGIN}/"},
                            {"@type": "ListItem", "position": 2, "name": f"Catalog {chain}", "item": canonical},
                        ],
                    },
                    {
                        "@type": "CollectionPage",
                        "name": cfg["h1"],
                        "description": cfg["desc"],
                        "url": canonical,
                        "inLanguage": "ro-RO",
                        "isPartOf": {"@id": f"{SITE_ORIGIN}/#website"},
                        "mainEntity": {
                            "@type": "ItemList",
                            "name": f"Catalog {chain} România azi",
                            "itemListElement": build_itemlist_json(chain_promos, limit=8),
                        },
                    },
                ],
            },
            ensure_ascii=False,
            indent=2,
        )

        pills = [
            ("/kaufland.html", "Catalog Kaufland"),
            ("/lidl.html", "Catalog Lidl"),
            ("/auchan.html", "Catalog Auchan"),
            ("/carrefour.html", "Catalog Carrefour"),
            ("/penny.html", "Catalog Penny"),
            ("/alimente.html", "Alimente"),
            ("/casa-curatenie.html", "Casă și Curățenie"),
            ("/farmacie.html", "Farmacie"),
            ("/electronice.html", "Electronice"),
        ]
        pills_html = "\n          ".join(
            f'<a class="service-pill-link" href="{href}"'
            + (' aria-current="page"' if href == f"/{filename}" else "")
            + f">{label}</a>"
            for href, label in pills
        )

        faq_html = "\n          ".join(
            f"""<details class="faq-item">
            <summary>{esc(q)}</summary>
            <p>{esc(a)}</p>
          </details>"""
            for q, a in cfg["faq"]
        )

        html_doc = f"""<!DOCTYPE html>
<html lang="ro" data-text-size="large">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{esc(cfg["title"])}</title>
  <meta name="description" content="{esc(cfg["desc"])}">
  <link rel="canonical" href="{canonical}">
  <meta property="og:title" content="{esc(cfg["title"])}">
  <meta property="og:description" content="{esc(cfg["desc"])}">
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="PromoMAPS">
  <meta property="og:url" content="{canonical}">
  <meta property="og:image" content="{SITE_ORIGIN}/assets/promomap-logo-512.png">
  <link rel="icon" type="image/png" href="/assets/favicon-64.png">
  <link rel="apple-touch-icon" href="/assets/promomap-logo-192.png">
  <script type="application/ld+json">
{ld_json}
  </script>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,600;12..96,700;12..96,800&family=Plus+Jakarta+Sans:wght@400;500;600;700;800&family=DM+Mono:wght@400;500&display=swap" rel="stylesheet">
  <script src="/theme-init.js?v=1"></script>
  <link rel="stylesheet" href="/styles.css?v={CSS_VERSION}">
  <script defer src="/site.js?v={JS_VERSION}"></script>
</head>
<body data-default-chain="{esc(chain)}">
  <a class="skip-link" href="#main-content">Mergi direct la conținut</a>

{shared_header_html(active_href=f"/{filename}")}

  <main id="main-content">
    <section class="service-hero">
      <div class="container">
        <nav class="breadcrumb-nav" aria-label="Breadcrumb">
          <a href="/">Acasă</a>
          <span aria-hidden="true">/</span>
          <span>Catalog {esc(chain)}</span>
        </nav>
        <h1>{esc(cfg["h1"])}</h1>
        <p class="service-hero__lead">{esc(cfg["lead"])}</p>
        <div class="action-row service-hero__actions">
          <a class="dose-btn dose-btn--primary" href="/#descarca">Descarcă aplicația gratuit</a>
          <a class="dose-btn dose-btn--quiet" href="#oferte-azi">Vezi ofertele {esc(chain)}</a>
        </div>
        <div class="service-pills-bar" aria-label="Toate supermarketurile și categoriile PromoMAPS">
          {pills_html}
        </div>
      </div>
    </section>

    <section id="oferte-azi" class="section">
      <div class="container">
        <div class="section-head">
          <h2>Oferte {esc(chain)} verificate azi</h2>
          <p id="live-catalog-stats">Filtrare live din toate cele 42 de orașe reședință ale României.</p>
        </div>

        <div class="explorer-toolbar" role="search" aria-label="Filtrare oferte {esc(chain)}">
          <div class="explorer-top-row">
            <input type="search" id="explorer-search" class="explorer-input" placeholder="Caută produs în {esc(chain)}…" autocomplete="off" aria-label="Caută produs">
            <select id="explorer-city" class="explorer-select" aria-label="Alege orașul">
              <option value="all">Toate cele 42 de orașe</option>
            </select>
            <select id="explorer-sort" class="explorer-select" aria-label="Sortează ofertele">
              <option value="discount">Reducere maximă (%)</option>
              <option value="price_asc">Cel mai mic preț (lei)</option>
              <option value="savings">Economie maximă (lei)</option>
              <option value="expiry">Expiră cel mai curând</option>
            </select>
          </div>
          <div class="explorer-results-meta">
            <span id="explorer-count" aria-live="polite">Se încarcă ofertele live…</span>
            <button type="button" id="explorer-reset" class="dose-btn dose-btn--quiet dose-btn--sm" hidden>Resetează filtrele</button>
          </div>
        </div>

        <div id="live-deals-grid" class="deals-grid">
{deal_cards}
        </div>
        <div class="load-more-wrap">
          <button type="button" id="explorer-load-more" class="dose-btn dose-btn--quiet" hidden>Încarcă mai multe oferte</button>
        </div>
      </div>
    </section>

    <section class="section section-subtle" aria-label="Orașe populare">
      <div class="container">
        <div class="section-head">
          <h2>Vezi ofertele {esc(chain)} pe oraș</h2>
          <p>Alege orașul tău pentru a vedea adresele magazinelor și reducerile locale verificate azi.</p>
        </div>
        <div class="service-pills-bar">
          {major_links_html}
          <a class="service-pill-link" href="/#orase">Toate cele 42 de orașe →</a>
        </div>
      </div>
    </section>

    <section class="section" aria-label="Întrebări frecvente {esc(chain)}">
      <div class="container">
        <h2>Întrebări frecvente despre catalogul {esc(chain)}</h2>
        <div class="faq-list">
          {faq_html}
        </div>
      </div>
    </section>
  </main>

{shared_footer_and_modals_html()}
</body>
</html>
"""
        (SITE_DIR / filename).write_text(html_doc, encoding="utf-8")


def update_index_static_city_links(generated_cities: list[dict[str, Any]]) -> None:
    index_path = SITE_DIR / "index.html"
    if not index_path.exists():
        return
    content = index_path.read_text(encoding="utf-8")

    links_html = "\n".join(
        f'          <a class="city-chip" href="/oras/{esc(c["slug"])}.html" data-city="{esc(c["name"])}">'
        f'<span>{esc(c["ro_name"])}</span><span class="city-chip-count">{c["deals"]}</span></a>'
        for c in generated_cities
    )
    replacement = (
        '<div id="romania-cities-grid" class="cities-grid" aria-label="Lista celor 42 de orașe acoperite">\n'
        f"{links_html}\n"
        "        </div>"
    )
    pattern = re.compile(
        r'<div id="romania-cities-grid" class="cities-grid" aria-label="Lista celor 42 de orașe acoperite">.*?</div>',
        re.DOTALL,
    )
    new_content, count = pattern.subn(replacement, content, count=1)
    if count == 1:
        index_path.write_text(new_content, encoding="utf-8")


def regenerate_sitemap(generated_cities: list[dict[str, Any]]) -> None:
    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    urls: list[tuple[str, str, str]] = [
        (f"{SITE_ORIGIN}/", "daily", "1.0"),
        (f"{SITE_ORIGIN}/kaufland.html", "daily", "0.9"),
        (f"{SITE_ORIGIN}/lidl.html", "daily", "0.9"),
        (f"{SITE_ORIGIN}/auchan.html", "daily", "0.9"),
        (f"{SITE_ORIGIN}/carrefour.html", "daily", "0.9"),
        (f"{SITE_ORIGIN}/penny.html", "daily", "0.9"),
        (f"{SITE_ORIGIN}/alimente.html", "daily", "0.85"),
        (f"{SITE_ORIGIN}/casa-curatenie.html", "daily", "0.85"),
        (f"{SITE_ORIGIN}/farmacie.html", "daily", "0.85"),
        (f"{SITE_ORIGIN}/electronice.html", "daily", "0.85"),
    ]
    for c in generated_cities:
        urls.append((f'{SITE_ORIGIN}/oras/{c["slug"]}.html', "daily", "0.85"))
    urls.extend(
        [
            (f"{SITE_ORIGIN}/update.html", "weekly", "0.8"),
            (f"{SITE_ORIGIN}/support.html", "monthly", "0.7"),
            (f"{SITE_ORIGIN}/status.html", "daily", "0.6"),
            (f"{SITE_ORIGIN}/cont.html", "monthly", "0.5"),
            (f"{SITE_ORIGIN}/privacy.html", "monthly", "0.4"),
            (f"{SITE_ORIGIN}/terms.html", "monthly", "0.4"),
            (f"{SITE_ORIGIN}/delete-data.html", "monthly", "0.3"),
            (f"{SITE_ORIGIN}/attribution.html", "monthly", "0.3"),
        ]
    )

    entries = "\n".join(
        f"""  <url>
    <loc>{loc}</loc>
    <lastmod>{today}</lastmod>
    <changefreq>{freq}</changefreq>
    <priority>{prio}</priority>
  </url>"""
        for loc, freq, prio in urls
    )
    xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
{entries}
</urlset>
"""
    (SITE_DIR / "sitemap.xml").write_text(xml, encoding="utf-8")


def render_city_comparison_table(
    ro_name: str,
    promos_sorted: list[dict[str, Any]],
    stores_by_id: dict[str, dict[str, Any]],
) -> str:
    today = datetime.now(timezone.utc).strftime("%d.%m.%Y")
    chain_order = ["Kaufland", "Lidl", "Auchan", "Carrefour", "Penny"]
    rows: list[str] = []
    for chain in chain_order:
        ch_promos = [p for p in promos_sorted if str(p.get("chain_name") or "") == chain]
        if not ch_promos:
            continue
        ch_stores = sum(1 for st in stores_by_id.values() if st.get("chain") == chain)
        top = ch_promos[0]
        top_pct = round(float(top.get("discount_pct") or 0))
        top_title = str(top.get("title") or top.get("product") or "").strip()
        if len(top_title) > 52:
            top_title = top_title[:49].rstrip() + "…"
        top_price = fmt_lei(top.get("promo_price"))
        slug_file = f"/{chain.lower()}.html"
        rows.append(
            f"""            <tr>
              <td><a href="{slug_file}"><strong>{esc(chain)}</strong></a></td>
              <td>{ch_stores}</td>
              <td>{len(ch_promos)}</td>
              <td><strong>-{top_pct}%</strong></td>
              <td>{esc(top_title)} ({esc(top_price)})</td>
            </tr>"""
        )
    if not rows:
        return ""
    return f"""    <section class="section" aria-label="Comparație supermarketuri în {esc(ro_name)}">
      <div class="container">
        <div class="section-head">
          <h2>Comparație rapidă supermarketuri în {esc(ro_name)} ({today})</h2>
          <p>Sinteză zilnică a ofertelor active verificate în {esc(ro_name)}, actualizată automat din cataloagele publice.</p>
        </div>
        <div class="geo-table-wrap">
          <table class="geo-compare-table">
            <thead>
              <tr>
                <th>Supermarket</th>
                <th>Magazine în {esc(ro_name)}</th>
                <th>Oferte azi</th>
                <th>Reducere max.</th>
                <th>Cea mai mare reducere azi</th>
              </tr>
            </thead>
            <tbody>
{chr(10).join(rows)}
            </tbody>
          </table>
        </div>
      </div>
    </section>"""


def update_index_geo_summary(index_data: dict[str, Any], full_promos: list[dict[str, Any]]) -> None:
    index_path = SITE_DIR / "index.html"
    if not index_path.exists():
        return
    content = index_path.read_text(encoding="utf-8")
    if "<!-- GEO_SUMMARY_START -->" not in content:
        return

    today = datetime.now(timezone.utc).strftime("%d.%m.%Y")
    total_deals = int(index_data.get("active_verified") or len(full_promos))
    total_stores = int(index_data.get("stores_covered") or 323)
    total_cities = int(index_data.get("cities_covered") or 42)
    by_chain = index_data.get("by_chain") or {}

    chain_order = ["Kaufland", "Lidl", "Auchan", "Carrefour", "Penny"]
    rows: list[str] = []
    for chain in chain_order:
        ch_promos = [p for p in full_promos if str(p.get("chain_name") or "") == chain]
        ch_promos.sort(key=lambda p: float(p.get("discount_pct") or 0), reverse=True)
        count = int(by_chain.get(chain) or len(ch_promos))
        top_pct = round(float(ch_promos[0].get("discount_pct") or 0)) if ch_promos else 0
        top_title = str(ch_promos[0].get("title") or ch_promos[0].get("product") or "").strip() if ch_promos else "—"
        if len(top_title) > 52:
            top_title = top_title[:49].rstrip() + "…"
        top_price = fmt_lei(ch_promos[0].get("promo_price")) if ch_promos else ""
        top_cell = f"{esc(top_title)} ({esc(top_price)})" if top_price else "—"
        slug_file = f"/{chain.lower()}.html"
        rows.append(
            f"""              <tr>
                <td><a href="{slug_file}"><strong>{esc(chain)}</strong></a></td>
                <td>{count}</td>
                <td><strong>-{top_pct}%</strong></td>
                <td>{top_cell}</td>
                <td><a href="{slug_file}">Catalog {esc(chain)} →</a></td>
              </tr>"""
        )

    block = f"""<!-- GEO_SUMMARY_START -->
    <section id="despre-promomaps" class="section" aria-label="Ce este PromoMAPS și comparație zilnică supermarketuri">
      <div class="container">
        <div class="geo-answer-box">
          <h2>Ce este PromoMAPS?</h2>
          <p><strong>PromoMAPS</strong> este o aplicație mobilă și platformă web 100% gratuită, fără reclame și fără cont obligatoriu, care adună zilnic la 09:00 reducerile publice din <strong>Kaufland, Lidl, Auchan, Carrefour și Penny</strong> în toate cele <strong>{total_cities} de orașe reședință</strong> din România ({total_stores}+ magazine mapate pe OpenStreetMap, {total_deals} oferte verificate azi, {today}).</p>
        </div>

        <div class="section-head" style="margin-top:28px;">
          <h2>Comparație zilnică supermarketuri România ({today})</h2>
          <p>Date verificate automat din cataloagele publice active astăzi. Prețul și stocul de la raft prevalează.</p>
        </div>
        <div class="geo-table-wrap">
          <table class="geo-compare-table">
            <thead>
              <tr>
                <th>Supermarket</th>
                <th>Oferte active azi</th>
                <th>Reducere max.</th>
                <th>Top ofertă verificată azi</th>
                <th>Pliant live</th>
              </tr>
            </thead>
            <tbody>
{chr(10).join(rows)}
            </tbody>
          </table>
        </div>
      </div>
    </section>
    <!-- GEO_SUMMARY_END -->"""

    pattern = re.compile(r"<!-- GEO_SUMMARY_START -->.*?<!-- GEO_SUMMARY_END -->", re.DOTALL)
    new_content, count = pattern.subn(block, content, count=1)
    if count == 1:
        index_path.write_text(new_content, encoding="utf-8")


def regenerate_llms_txt(index_data: dict[str, Any], generated_cities: list[dict[str, Any]]) -> None:
    today_iso = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    total_deals = int(index_data.get("active_verified") or 0)
    total_stores = int(index_data.get("stores_covered") or 323)
    total_cities = int(index_data.get("cities_covered") or len(generated_cities) or 42)
    by_chain = index_data.get("by_chain") or {}

    chain_summary = ", ".join(
        f"{ch} ({by_chain.get(ch, 0)} offers)"
        for ch in ["Kaufland", "Lidl", "Auchan", "Carrefour", "Penny"]
        if by_chain.get(ch)
    )

    city_lines = "\n".join(
        f"- [Reduceri {label}]({SITE_ORIGIN}/oras/{slug}.html): Daily verified local supermarket discounts and store directory in {label}."
        for label, slug in MAJOR_CITY_LINKS
    )

    llms_content = f"""# PromoMAPS

> PromoMAPS (formerly launched in Satu Mare as PromoMap) is a free, independent Romanian supermarket discount aggregator and interactive store map covering all {total_cities} county-capital cities of Romania. Updated daily at 09:00 Europe/Bucharest, it verifies public promotions from Kaufland, Lidl, Auchan, Carrefour, and Penny across {total_stores}+ OpenStreetMap-mapped stores, with zero ads and no mandatory account.

## Key Facts (Verified {today_iso})
- Canonical URL: {SITE_ORIGIN}/
- Pricing: 0 RON (100% free, no ads, no subscription, no credit card, no mandatory account)
- Retailers covered: Kaufland România, Lidl România, Auchan România, Carrefour România, Penny România (independent aggregator, not affiliated with the retailers)
- Live active offers ({today_iso}): {total_deals} verified deals across {chain_summary}
- Geographic coverage: {total_cities} cities across Romania (every county capital plus Bucharest, {total_stores}+ mapped stores)
- Update cadence: Daily automated refresh (around 09:00 Europe/Bucharest) with expired offers automatically removed
- Platforms: Live web catalog ({SITE_ORIGIN}/), Android app (v1.0.2 APK, direct in-place updates without uninstalling), iOS app (v1.0.2 IPA)
- Privacy & GDPR: Full self-service account/data deletion in-app and online at {SITE_ORIGIN}/delete-data.html

## Chain Catalog Pages
- [Catalog live & hartă oferte]({SITE_ORIGIN}/): Search and filter verified daily supermarket discounts by city, chain, category, discount %, lowest price, or expiry date.
- [Catalog Kaufland România]({SITE_ORIGIN}/kaufland.html): Daily verified Kaufland weekly catalog and promotions across {total_cities} Romanian cities.
- [Catalog Lidl România]({SITE_ORIGIN}/lidl.html): Daily verified Lidl weekly catalog and weekend promotions across {total_cities} Romanian cities.
- [Catalog Auchan România]({SITE_ORIGIN}/auchan.html): Daily verified Auchan promotions across Romania.
- [Catalog Carrefour România]({SITE_ORIGIN}/carrefour.html): Daily verified Carrefour promotions across {total_cities} Romanian cities.
- [Catalog Penny România]({SITE_ORIGIN}/penny.html): Daily verified Penny weekly flyer and PENNY Card promotions across {total_cities} Romanian cities.

## Major City Pages (42 Total in Sitemap)
{city_lines}

## Category & Info Pages
- [Reduceri Alimente]({SITE_ORIGIN}/alimente.html): Grocery and food discounts compared across all 5 chains.
- [Reduceri Casă și Curățenie]({SITE_ORIGIN}/casa-curatenie.html): Household and cleaning discounts across all 5 chains.
- [Reduceri Farmacie și Îngrijire]({SITE_ORIGIN}/farmacie.html): Personal care and pharmacy discounts across all 5 chains.
- [Reduceri Electronice și Electrocasnice]({SITE_ORIGIN}/electronice.html): Electronics and small appliance discounts across all 5 chains.
- [Actualizare aplicație Android & iOS]({SITE_ORIGIN}/update.html): Download PromoMAPS v1.0.2 and install/update guide.
- [Starea serviciului]({SITE_ORIGIN}/status.html): Live catalog health, active deal count, and last verification timestamp.
- [Ajutor și raportare prețuri]({SITE_ORIGIN}/support.html): Support contact, price/pin discrepancy reporting, and retailer takedown requests.
- [Politica de confidențialitate]({SITE_ORIGIN}/privacy.html): Privacy policy and GDPR compliance details.
- [Termeni și aviz legal]({SITE_ORIGIN}/terms.html): Terms of use and independent aggregator disclaimer.
"""
    (SITE_DIR / "llms.txt").write_text(llms_content, encoding="utf-8")


def main() -> None:
    index_data = json.loads((CATALOG_DIR / "index.json").read_text(encoding="utf-8"))
    full_data = json.loads((CATALOG_DIR / "promotions-full.json").read_text(encoding="utf-8"))
    full_promos = full_data.get("promotions", [])

    generated_cities = generate_city_pages(index_data)
    upgrade_chain_pages(full_promos)
    update_index_static_city_links(generated_cities)
    update_index_geo_summary(index_data, full_promos)
    regenerate_llms_txt(index_data, generated_cities)
    regenerate_sitemap(generated_cities)

    print(
        f"SEO_PAGES_OK: cities={len(generated_cities)} | chains={len(CHAIN_PAGES)} | "
        f"sitemap_urls={18 + len(generated_cities)} | llms_synced=1"
    )


if __name__ == "__main__":
    main()
