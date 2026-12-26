# PromoRO growth: installs and Facebook traffic (design)

Status: DRAFT, builder check done, waiting for owner answers on two defaults and approval. Nothing below is built yet. The whole of Approach B is planned once approved; nothing starts before that.

## Intent and why

The owner wants two things: more people actually installing the PromoRO app, and more traffic and followers on the PromoRO Facebook Page (8 followers today). The owner has "a good bunch of hours" per week, prefers desk work, and is happy to make occasional store trips to photograph items and shelf prices. No paid-ads budget was mentioned, so this design is organic and time-based.

What we found that shapes the design:

- The site already has a live catalog (638 offers, 42 cities), a Quick Basket, and per-deal pages at `/p/<id>` (these are `noindex`).
- The download buttons send people to Google Drive links (`index.html`, `update.html`, `cont.html`, `support.html`). Drive shows a "can't scan this file for viruses" interstitial for a 59 MB file, then Android shows its own unknown-source warning. Two warnings before an install.
- The iPhone button offers a raw `.ipa`, which an ordinary iPhone user cannot install. Those visitors currently hit a dead end.
- The app has features a browser tab cannot match (Watchlist price-drop alerts, GPS distance, offline cache), but the site's download section does not mention them.
- Both `promoro.web.app` and `promomap-satumare-d7c1e.web.app` are served from the same deploy (`firebase.json` has both sites; `run_auto_update.sh` deploys to the project and checks `promoro.web.app`). The Facebook Page, og tags and posts currently use the longer `promomap-satumare-d7c1e` name.
- The daily catalog job (`scripts/auto_catalog/run_auto_update.sh`, 09:00 via LaunchAgent) scrapes, builds, deploys and verifies. It is the natural place to regenerate anything that must stay fresh.
- `robots.txt` has no sitemap, and there are no indexable per-city pages.

## Goals

1. More Android installs per visitor (fewer steps, no Drive interstitial).
2. iPhone visitors get a working path (add to home screen) instead of a dead end.
3. Every visitor who builds a basket or finds a deal can send it to someone else in one tap, which brings new people in without extra posting.
4. 42 indexable city pages so Google can send local searches ("reduceri Kaufland Lidl Satu Mare") to the site.
5. A weekly routine for the Page that fits desk work plus one store trip.
6. Measure it: download clicks by source, and Page followers per week.

## Non-goals

- Paid advertising.
- Rebuilding the app or changing its package name (`ro.promomap.app` stays, or Android upgrades break).
- Uploading shopper photos into the catalog or app.
- Native iOS distribution (TestFlight or App Store). Out of scope until the owner decides to pay for an Apple developer account.
- Web push notifications.

## Anti-goals (a failure even if it technically works)

- Spamming Facebook groups. Posts must follow each group's rules and say plainly that it is the owner's own app.
- Showing expired or unverified deals on city pages or shared baskets.
- Any claim that is not backed by catalog data or a real shelf photo.
- Breaking the existing daily update job.

## Constraints

- Site is static, hosted on Firebase Hosting from `web/site`, with a strict Content-Security-Policy (no inline scripts, `script-src 'self'` plus GTM).
- The workspace is not a git repository, so there is no commit history to fall back on. Back up `web/site` before changes.
- Catalog data lives in `web/site/catalog/cities/<slug>.json` and `promotions.json`, rebuilt daily.
- Firebase free-plan hosting transfer limit is, to my knowledge, 360 MB/day. A 59 MB APK would hit that after about six downloads in a day and take the whole site down with it. Needs checking against the owner's actual plan before any APK is hosted on Firebase.

## Approaches considered

A. Install funnel only. Fastest, but does nothing for Page traffic.
B. Install funnel + share loops + 42 city pages + weekly Page routine. Recommended. Compounds: each post, share and search result feeds the same funnel.
C. Single-city street and group blitz, minimal code. Builds local trust but leaves iPhone dead and 41 cities unused, and stops when the owner stops filming.

The owner's answers (desk-first, willing to photograph in store) fit B. Chosen: **B**, subject to approval. This is my call from what the owner said; they have not yet said "B".

## Design (Approach B)

### 1. Install funnel

- Canonical domain: `promoro.web.app`. Update og tags, Page website link and posts to it. (Earlier today I pointed og tags and update URLs at `promomap-satumare-d7c1e.web.app`; this reverses that, since both names serve the same site and the shorter one matches the brand.)
- Android: one tap goes to a hosted APK with no Drive interstitial. Hosting location is open (see open questions). Keep the "install over the old version" guidance on `update.html`.
- iPhone: detect iOS and replace the `.ipa` buttons with a short "Adaugă pe ecranul principal" sheet (Share, then Add to Home Screen), backed by a `manifest.webmanifest`. The `.ipa` link moves to an "advanced" line. Note `sw.js` is intentionally a self-removing worker; leave it that way.
- Move the native-only pitch up front: a short block near the download buttons and in the basket modal naming Watchlist price-drop alerts, distance filter and offline use.
- Prompt at intent: after 2+ items in the basket, show one non-blocking line "Primești alertă când scade prețul? Instalează aplicația."

### 2. Share loops

- Share buttons on each deal card and `/p/<id>` page: WhatsApp, Messenger, Facebook, copy link, plus the system share sheet where available.
- "Trimite lista" in the basket: produces `https://promoro.web.app/?basket=<ids>`. Opening it shows the list with current prices and total savings, drops items that have expired (with a note), and carries a soft install banner.
- All shared links carry `utm_source=share&utm_medium=<channel>`.

### 3. City pages

- `/orase/<slug>/index.html` for all 42 cities, generated by a script from `catalog/cities/<slug>.json`. Each has a title, meta description, a static top-10 deal list (so crawlers see content), then loads the live explorer filtered to that city.
- `sitemap.xml` with the 42 pages plus home, and a `Sitemap:` line in `robots.txt`.
- The generator runs inside `run_auto_update.sh` after the catalog build and before deploy, so pages never go stale. Failure of the generator must not block the catalog deploy (log it and continue).
- Per-deal `/p/` pages stay `noindex`.

### 4. Weekly routine for the Page (owner's work, not code)

Proposed rhythm, about 6 to 8 hours a week, adjustable:

- One store trip (about 1 hour): photograph 8 to 10 shelf tags and products in Kaufland, Lidl or Auchan. Product and price tag in frame, no people, ask staff if unsure about photography rules. Check each shelf price against the catalog and note any mismatch (fix the catalog or skip the item).
- Desk, 3 to 4 posts a week using the formats that already worked on the Page: plain founder-voice text with a link card, and short screen or shelf Reels. Real shelf photos replace AI posters. The `facebook_post_schedule.json` rotation and the PNG cards already made cover the rest.
- Desk, 20 to 30 minutes a day: join 5 to 10 local and frugal-shopping groups in the biggest cities, answer price questions with a link to the matching city page, follow each group's self-promotion rules.
- Every post links to the site with a `utm_campaign` so the weekly numbers show which format brings downloads.

### 5. Measurement

- No analytics tag exists on the site today (searched all HTML and `site.js`; the CSP merely allows Google Analytics). Add one privacy-friendly tag (Google Analytics 4 fits the existing CSP; it needs a cookie notice under GDPR, which the builder should check against `privacy.html`).
- Track download button clicks (Android, iPhone-add-to-home-screen) and share clicks as events, with source from `utm_source`.
- Weekly check, every Sunday: Page followers, post reach, download clicks by source, top 3 city pages by visits. The owner reads one short table; target for the first month is set after week 1 baseline, not guessed now.

## Left to the builder

- Exact markup, styling and wording within the existing design tokens and Romanian copy tone.
- URL format details for `?basket=` as long as it is short and robust to expired deals.
- Generator language (Python fits the existing scripts).
- Test approach for the generator and for the basket link.

## Open questions for the owner

1. Where should the APK live? Options: Firebase Hosting (only if you are on a paid plan, otherwise the daily transfer limit is a risk), a public GitHub release (free, needs a GitHub account), or keep Drive.
2. Are you fine with adding Google Analytics 4 plus a cookie notice, or do you prefer a cookieless counter?
3. Is photographing in the stores you plan to visit allowed? Some chains restrict it; shelf-only shots without people are normally fine but staff can say no.

## Facts checked in the code and data (after the builder check)

- **Offer IDs.** `build_and_verify_catalog.py` makes each ID from a hash of store, chain, title and promo price. IDs are unique (638 of 638) and stay the same day to day while the price is unchanged. If a price changes, the ID changes, so an old shared link simply loses that item. The basket page must say "oferta nu mai este valabilă" for missing or expired items, never fail.
- **Cities in a basket.** Every ID belongs to one store, and a store belongs to one city, so a basket can mix cities. Basket links therefore look IDs up in the full `promotions.json`, not a city file.
- **Expiry and "verified".** Each offer has `valid_to` and `last_verified_at`. The builder only writes offers that passed its checks (it stops if fewer than 250 pass, and it asserts none are expired). So "verified" means "in the current catalog and `valid_to` is today or later"; no separate flag exists.
- **City deal counts.** Today every city has between 12 and 40 offers. City pages show the top 10 by discount. If a city ever drops below 5 offers, its page gets `noindex` and is left out of the sitemap.
- **Domains.** The app already uses `https://promoro.web.app` as its default for the catalog, config, update page and support page, and the Android manifest accepts `promoro.web.app`, `promomap-satumare-d7c1e.web.app` and the `firebaseapp.com` name for deep links. So the short name is the right canonical and nothing breaks for installed apps. Earlier today I pointed `catalog/config.json` and `publish_app_update.sh` update links at the long name; those go back to `promoro.web.app` as part of this work.
- **Google Tag Manager.** Not loaded anywhere (no GTM or GA tag found in any HTML or `site.js`). A new GA4 property would be needed.

## Calls made after the builder check (mine, correct them)

- **Canonical, not redirect.** Add `rel=canonical` to `promoro.web.app` on every page, including city pages. No redirect from the long name, so existing deep links and the app's accepted hosts keep working.
- **iPhone.** `manifest.webmanifest` with `start_url: "/"` (the full site), existing 192 and 512 icons plus a maskable variant, and `apple-touch-icon`. iOS "Add to Home Screen" works without a service worker. Android Chrome will not offer its own install prompt; that is fine because Android users get the APK.
- **Default APK host: public GitHub release**, with the download URL held in one constant (a single `DOWNLOAD_APK_URL` in `site.js` and one value in `catalog/config.json`) so changing host later is a one-line edit. The owner uploads: `publish_app_update.sh` replaces its `gdrive` step with `gh release create/upload`, so publishing a version stays one command. Keep Drive as a fallback link until the release URL is confirmed working. The owner has not yet agreed to this default.
- **Default analytics: GA4 with Consent Mode and a small cookie banner**, `privacy.html` updated. Events count only after consent, so absolute numbers will undercount; compare week to week, and use Facebook Page Insights link clicks (which do not depend on site consent) as a cross-check. The owner creates the GA4 property and gives the measurement ID; I will walk them through it. The owner has not yet agreed to this default.
- **Heads-up on store photos:** shelf-only shots with no people are normally fine, but staff can say no. This does not change what gets built.
