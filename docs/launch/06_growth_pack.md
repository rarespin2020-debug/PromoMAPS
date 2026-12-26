# Deliverable 6 — Growth Pack (`App Stores, 6-Week Satu Mare Launch, Retention & Press`)

---

## 1. App Store & Google Play Listing Copy

### Metadata & Limits (Target Locale: `ro-RO` primary, `en-US` secondary)
- **App Name (`<= 30 chars`):** `PromoMap: Reduceri pe Hartă` *(27 chars)*  
  *(EN fallback: `PromoMap: Local Store Deals` — 27 chars)*
- **Apple Subtitle / Google Short Desc (`<= 30 chars Apple` / `<= 80 chars Play`):**  
  - Apple (`29 chars`): `Oferte reale lângă tine, acum`  
  - Google Play (`78 chars`): `Vezi reducerile active pe hartă din Lidl, Kaufland, Carrefour, Penny și Auchan.`

### Full Store Description (Paste-Ready — Romanian)
> **Vezi ce e la reducere lângă tine, acum.**
> Nu mai răsfoi zeci de pagini PDF doar ca să afli dacă cafeaua sau untul sunt la ofertă în cartierul tău. **PromoMap** îți arată pe o singură hartă promoțiile active și verificate din supermarketurile de lângă tine.
>
> **Cum te ajută PromoMap la cumpărături:**
> • **Hartă cu rază exactă (500 m – 50 km):** Vezi imediat ce magazine au promoții active în apropierea ta — Lidl, Kaufland, Carrefour, Penny, Profi, Auchan sau Mega Image (disponibilitatea variază după oraș; lansat acum în Satu Mare).
> • **Prețuri verificate sub 7 zile:** Fără oferte fantomă sau cataloage expirate. Fiecare reducere afișează prețul vechi tăiat, procentul real de reducere, data expirării și sursa oficială.
> • **Coș Inteligent în 1 sau 2 opriri:** Adaugi produsele de bază (lapte, unt, cafea, ouă, pui) și vezi rapid unde iese coșul total cel mai ieftin pe preț/kg sau preț/litru.
> • **Alerte Watchlist fără spam:** Primești notificare doar când produsul urmărit de tine intră la reducere în zona aleasă.
> • **Respect pentru confidențialitate:** Începi fără cont. Căutările folosesc o zonă aproximativă (~500 m), nu salvăm istoricul deplasărilor GPS, iar contul opțional se șterge complet oricând din aplicație.
>
> *Notă: Prețurile sunt raportate conform cataloagelor și surselor oficiale ale magazinelor și verificate periodic; verifică întotdeauna prețul afișat la raft înainte de achiziție.*

### 30 Keywords (Romania ASO Seed — Max 100 chars per Apple Field; Curated Across Both Stores)
`reduceri, oferte, promotii, supermarket, catalog, lidl, kaufland, carrefour, penny, auchan, profi, mega image, satu mare, preturi, ieftin, cumparaturi, cos, lista, alimente, harta, magazine, economii, unt, cafea, lapte, discount, comparator, pliant, flyer, local`

### 5-Screen Screenshot Caption Plan (iPhone 6.7" + Android Phone)
1. **Map Home (`Satu Mare · 3 km`):** *"Toate reducerile lângă tine, pe o singură hartă."*
2. **Range Meter (`500 m – 50 km`):** *"Alegi raza exactă — de la 500 m până la tot orașul."*
3. **Smart Basket (`1 oprire vs 2 opriri`):** *"Afli instant unde iese coșul cel mai ieftin."*
4. **Verified Deal Detail (`< 7 zile`):** *"Preț vechi tăiat, expirare clară și navigare directă."*
5. **Privacy & Watchlist:** *"Fără cont obligatoriu. Alerte doar pentru ce urmărești."*

---

## 2. Six-Week Satu Mare Launch Plan (`Pilot -> Public`)

| Launch Week | Objective | Concrete Actions in Satu Mare |
|---|---|---|
| **Launch W1 (Closed Beta)** | Ship to 40 waitlist sign-ups (`TestFlight + Play Closed Track`) | Invite highest-intent interviewees + waitlist; collect 10+ bug/inaccuracy reports via `Settings -> Send feedback`; hit 0 crashers. |
| **Launch W2 (Public Release + Basket Challenge)** | Open Android & iOS public stores | Post live **Satu Mare 5-item Basket Comparison** (`Unt + Cafea + Lapte + Ouă + Piept pui`) across Satu Mare Facebook buyer groups & community pages. |
| **Launch W3 (Neighborhood Push)** | Hyper-local density (`Micro 14 / Careiului / Centru`) | Leave A6 QR mini-cards at friendly independent cafés, barber shops, and coworking noticeboards (`?ref=micro14`, `?ref=centru`). |
| **Launch W4 (Small Referral Loop)** | Zero-budget word-of-mouth | **„Trimite coșul familiei”:** Share-a-Deal / Share-Basket link creates clean summary card (*"Economie ~30 RON la Kaufland + Lidl azi în Satu Mare via PromoMap"*). Goal: 15% of weekly actives share once/month. |
| **Launch W5 (Merchant Co-Marketing)** | 1–2 local Satu Mare partners | Offer 1 free "Featured Local Store" week to 2 independent markets/butchers who share PromoMap QR on their door/Facebook page. |
| **Launch W6 (Local Press & Review)** | Local press pickup + Baia Mare readiness check | Send 5-line press pitch to Satu Mare local portals (`PresaSM`, `PortalSM`, `Sătmăreanul` `[VERIFY active contacts]`); audit 100 promos for `>= 95%` accuracy. |

### Launch-Day Checklist (Morning of Public Release)
- [ ] Switch mobile config from staging to production `SUPABASE_URL`, production `MAP_STYLE_URL`, and `min_app_version: "1.0.0"`.
- [ ] Verify `promotion_repository` auto-actualise shows **0 expired**, **0 stale > 7d**, **>= 35 verified Satu Mare offers**.
- [ ] Run real-device smoke test on production APK/IPA: fresh install -> Deny GPS -> Manual Area Picker `Satu Mare` -> adjust Range Meter `1 km / 3 km` -> open Deal -> tap `Navigate` -> open `Basket`.
- [ ] Update `web/waitlist/index.html` CTA buttons to live Google Play & App Store links; email all 200+ waitlist subscribers in 2 batches.
- [ ] Keep ops calendar clear for 4 hours to watch Sentry, `freshness_dashboard()`, and `support@[DOMAIN].ro`.

### 10 Ready-to-Post Social Posts (Romanian — Mix Value, Comparison, Transparency, Local Humor)
1. **Pain hook:** „De ce am numărat 42 de pagini PDF doar ca să vedem unde e untul mai ieftin în Satu Mare? Le-am pus pe toate pe o hartă cu filtru de la 500 m. Testează gratuit: `[link]`”
2. **Concrete basket comparison:** „Test de marți în Satu Mare: lapte + unt + cafea + ouă + piept pui = **69,45 RON** combinând Lidl + Kaufland (economie ~30 RON față de preț întreg). Vezi harta live: `[link]`”
3. **Anti-fake promise:** „Cel mai enervant lucru la promoții? Când ajungi la raft și reducerea a expirat acum 3 zile. În PromoMap orice ofertă mai veche de 7 zile sau raportată de 3 ori dispare automat.”
4. **Micro-radius spotlight:** „Cauți doar pe jos în jurul străzii Careiului / Micro 14? Setezi raza pe **500 m** sau **1 km** și nu mai conduci prin tot orașul pentru 3 lei economisiți.”
5. **Privacy differentiation:** „Fără cont obligatoriu, fără istoric GPS salvat, fără reclame agresive. Deschizi harta, vezi reducerile din Satu Mare, mergi la cumpărături. Simplu.”
6. **Student / young couple post:** „Buget de început de săptămână: sortează toate ofertele din oraș după **% reducere** sau **preț/kg** în 10 secunde, nu în 4 aplicații diferite.”
7. **Transparency post (honest beta):** „Suntem în primele săptămâni în Satu Mare! Dacă vezi un preț schimbat la raft, apasă *Raportează o problemă* — actualizăm în aceeași zi.”
8. **Weekend BBQ / restock hook:** „Grătar sau aprovizionare de weekend în Satu Mare? Verifică în 15 secunde ce e redus între Carrefour Shopping City, Kaufland și Auchan.”
9. **Community milestone:** „Primele `[N]` familii din Satu Mare folosesc deja PromoMap săptămânal. Ce magazin local sau farmacie ai vrea să adăugăm luna asta?”
10. **Local merchant shoutout:** „Proprietar de băcănie, măcelărie sau magazin de cartier în Satu Mare? Poți pune ofertele tale săptămânale pe hartă gratuit în pilotul de 90 de zile -> `[link]`”

---

## 3. Retention Mechanics & Anti-Annoyance Frequency Rule

1. **Watchlist Keyword + Distance Alerts (`WatchlistScreen` + `dispatch-push`):**
   - Only notify when a newly ingested `< 7d` promotion matches the user's explicit watchlist keyword (e.g. `"cafea"`, `"unt"`, `"scutece"`) inside their saved `radius_km` **AND** discount `>= 20%` (or beats previous week's min unit price).
2. **Weekly Top-Deals Digest (`Wednesday 17:00 EET`):**
   - Timed right after Kaufland/Carrefour/Penny/Profi Wednesday flyers refresh and Lidl Monday overlaps: 1 clean digest showing top 3 nearby drops (`<= 2 km`) matching saved favorites.
3. **Strict Notification Frequency Cap (Anti-Churn Rule):**
   - **Hard cap:** Maximum **`2` push notifications per user per 7 days** (never between `21:00–08:30` local time; **0 promotional spam** unless explicitly opted into watchlist or weekly digest). If notification opt-out/unsubscribe exceeds `5%` in a week, immediately cut digest cadence to bi-weekly.

---

## 4. Local Press Note & 5-Line Story (`Satu Mare`)

### 5-Line Pitch Email to Local Journalists (`PresaSM`, `PortalSM`, etc.)
> **Subiect:** O nouă aplicație gratuită arată sătmărenilor pe hartă toate reducerile din supermarketuri  
> Bună ziua `[Nume]`,  
> Am lansat în **Satu Mare** **PromoMap**, o aplicație gratuită (Android & iOS) care adună pe o singură hartă ofertele active de la Lidl, Kaufland, Carrefour, Penny, Auchan și magazinele locale, cu filtrare pe rază de la 500 m.  
> Spre deosebire de site-urile cu cataloage PDF, aplicația calculează automat prețul cel mai mic per kilogram/litru pentru coșul de cumpărături și elimină automat ofertele expirate (> 7 zile).  
> Este gratuită, nu cere cont obligatoriu și are deja `[200+]` sătmăreni pe lista de lansare.  
> Dacă vi se pare utilă pentru cititorii dumneavoastră, vă pot trimite cifre concrete din coșul săptămânii în Satu Mare sau putem face un scurt material.

### Short Press Release (`~180 words`)
> **PromoMap se lansează în Satu Mare: toate reducerile din supermarketuri pe o singură hartă, verificate sub 7 zile**  
> **Satu Mare, `[Data]`** — Sătmărenii își pot planifica de acum cumpărăturile zilnice fără să răsfoiască zeci de cataloage PDF. Aplicația **PromoMap**, disponibilă gratuit pe Android și iOS, reunește pe o hartă interactivă promoțiile active din marile lanțuri (`Lidl, Kaufland, Carrefour, Penny, Auchan`) și din magazinele locale de proximitate.  
> Principala inovație a aplicației este **sistemul de auto-actualizare și verificare**: ofertele expirate sau neconforme sunt eliminate automat, fiecare produs afișează data ultimei verificări și sursa oficială, iar modulul **Coș Inteligent** compară prețurile per kilogram sau litru pentru a arăta dacă e mai avantajos să cumperi dintr-un singur magazin ori din două magazine apropiate.  
> Aplicația funcționează fără cont obligatoriu și protejează confidențialitatea utilizatorilor (locația este anonimizată la o zonă de ~500 m, fără stocarea istoricului de deplasare). După pilotul din Satu Mare, PromoMap plănuiește extinderea în Baia Mare, Oradea și Cluj-Napoca.  
> *Contact presă:* `[Your Name]` · `support@[DOMAIN].ro` · `[Website]`

---

## 3 Decisions You Must Make Before Week 7 (Growth Pack)
1. **Approve final Romanian App Store & Play Store title (`PromoMap: Reduceri pe Hartă` vs your finalized OSIM-checked brand name)?**  
   *Blocks:* Store listing screenshots, icon wordmark, and metadata upload.
2. **Confirm pushing the `Wed 17:00` weekly digest for opt-in users only, enforcing max 2 pushes/week?**  
   *Blocks:* Cron schedule configuration on `dispatch-push` Edge Function.
3. **Commit 200 RON for local QR print cards vs pure Facebook/Reddit organic during Launch Weeks 2–4?**  
   *Blocks:* Print vendor order in Week 7.
