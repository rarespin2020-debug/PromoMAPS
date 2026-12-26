# Deliverable 1 — Validation Pack (`Satu Mare, Romania`)

> **Goal:** Validate real grocery-shopping pain and willingness to check deals before investing cash in legal entity setup, paid tiles, or App Store fees.

---

## 1. Shopper Interview Guide (10–15 Shoppers in Satu Mare)

**Target mix (12–15 interviews, 15 minutes each):**
- 5 household primary shoppers (Careiului / Micro 14 / Soarelui areas — near Kaufland, Lidl, Carrefour Shopping City, Auchan ATAC)
- 4 commuters / young professionals (`25–40`, shopping 2–4x/week on the way home)
- 3 budget-sensitive students / young couples (`Centru` / `Micro 16` / `Solidarității`)
- 3 multi-store bargain hunters (already opening 2+ flyers weekly)

**Warm-up rule:** Do **not** pitch PromoMap until after Question 10. Ask about the **last 7 days** of actual shopping behavior, not hypothetical future habits.

### 12 Open Questions (Ready to Ask — English & Romanian)
1. **Last grocery trip:** "Walk me through the last time you bought groceries in Satu Mare — which store did you go to, and how did you decide?" *(RO: „Povestește-mi ultima dată când ai făcut cumpărături în Satu Mare — la ce magazin ai mers și cum ai ales?”)*
2. **Weekly cadence & spend:** "Roughly how many times a week do you buy groceries, and across how many different stores?" *(RO: „De câte ori pe săptămână faci cumpărături și din câte magazine diferite?”)*
3. **Discovering sales today:** "Before that last trip, how did you check what was on sale, if at all?" *(RO: „Înainte de ultimul drum, cum ai verificat ce e la reducere, dacă ai verificat?”)*
4. **Tools & flyers used:** "Which websites, apps, or paper flyers (if any) do you actually open to check weekly supermarket offers?" *(RO: „Ce site-uri, aplicații sau cataloage pe hârtie deschizi efectiv ca să vezi ofertele?”)*
5. **Biggest annoyance:** "What happened the last time a deal you looked for didn't work out (wrong price, sold out, ended yesterday, hard to find)?" *(RO: „Ce s-a întâmplat ultima dată când o ofertă nu s-a potrivit — preț diferit la raft, stoc zero, expirată?”)*
6. **Switching stores:** "In the past month, have you gone to a different supermarket specifically because of a promotion? What made it worth the trip?" *(RO: „În ultima lună, ai ales un alt magazin special pentru o promoție? Ce te-a convins că merită drumul?”)*
7. **Basket vs single item:** "When you check offers, are you hunting one specific discounted product (e.g. coffee, butter, chicken) or planning your whole week's list?" *(RO: „Cauți un produs punctual la reducere sau îți faci lista pe toată săptămâna?”)*
8. **Comparison friction:** "How do you currently compare whether 500 g of coffee or milk is cheaper at Lidl vs Kaufland vs Carrefour?" *(RO: „Cum compari acum dacă e mai ieftin la Lidl față de Kaufland sau Carrefour?”)*
9. **Proximity tolerance:** "How far (in minutes or km) are you willing to go out of your way to save money on groceries?" *(RO: „Cât de departe ești dispus să te abați din drum pentru o reducere bună?”)*
10. **Loyalty cards & notifications:** "Which store apps do you keep notifications turned on for, and which ones do you mute immediately?" *(RO: „La ce aplicații de supermarket păstrezi notificările pornite și pe care le oprești imediat?”)*
11. **Deal-breaker check (show 1 screenshot / paper mockup only here):** "Looking at this map showing deals within 1–3 km from you with store address and expiry, what looks useful or confusing at first glance?" *(RO: „Uitându-te la această hartă cu reduceri pe rază de 1–3 km și data expirării, ce ți se pare util sau neclar?”)*
12. **Behavioral commitment:** "If we launch a free Satu Mare beta next month for your favorite stores, can I send you the link on email/WhatsApp, or who else in your household would actually use it?" *(RO: „Dacă lansăm luna viitoare varianta beta gratuită pentru Satu Mare, vrei să îți trimit linkul? Cine altcineva din familie ar folosi-o?”)*

### No-Leading-Questions Check (Run Before Interview #1)
- [ ] Zero questions ask *"Would you download an app that saves you money?"* (hypothetical `"would you"` = false positive).
- [ ] Every pain question asks *"When was the last time..."* or *"Show me how you did it last week"*.
- [ ] Mentioning `"fake/expired deals"` only happens if the shopper brings it up first in Q5.
- [ ] Note count of unprompted problems per interview (`Price accuracy`, `PDF fatigue`, `Multi-store comparison`, `Expiry surprise`).

---

## 2. Landing Page Copy & Waitlist Implementation (`web/waitlist/index.html`)

Implemented directly in the project at **[web/waitlist/index.html](../../web/waitlist/index.html)** (bilingual RO/EN, responsive mobile-first, ready to host on Cloudflare Pages / Netlify free tier).

- **Headline (RO):** *Vezi ce e la reducere lângă tine, acum.*  
  **Headline (EN):** *See what is on sale near you, right now.*
- **3 Benefits:**
  1. **Harta magazinelor de lângă tine:** Setezi raza exactă (`500 m – 50 km`) și vezi promoțiile active pe magazine reale din Satu Mare (`Lidl, Kaufland, Carrefour, Penny, Profi, Auchan, Mega Image`).
  2. **Verificare sub 7 zile:** Ofertele expirate sau fără dovadă de preț vechi sunt eliminate automat, cu sursa oficială afișată pe fiecare produs.
  3. **Coș Inteligent în 1 sau 2 magazine:** Compari rapid prețul coșului tău în `RON` pentru 1 oprire vs 2 opriri apropiate.
- **Waitlist Form Fields:** `Email` (required), `Primary store` (`Lidl..Mega Image`), `Neighborhood` (`Micro 14`, `Centru`, `Careiului`, `Solidarității`), `Phone OS` (`Android / iOS`), unchecked GDPR consent box.
- **Privacy Line:** *"Confidențialitate: nu colectăm istoric GPS și nu vindem adresa ta de email. Datele listei de așteptare sunt folosite exclusiv pentru invitația beta ([LEGAL ENTITY NAME] · [EMAIL])."*

### Plan to Get 200 Waitlist Sign-Ups in 3 Weeks (Budget: ~250 RON `[ESTIMATE]`)
| Week | Channel | Specific Action in Satu Mare | Target Sign-ups `[ESTIMATE]` | Cost `[ESTIMATE]` |
|---|---|---|---|---|
| **Week 1** | Personal network + 15 interviewees | Send `?ref=interview` link to every interviewee + family/work groups (ask each to forward to 2 local shoppers). | 35 | 0 RON |
| **Week 2** | Local Satu Mare Facebook groups & Reddit (`r/Romania` / `r/CasualRO` / SM groups — **only where group rules allow**) | Post concrete **weekly basket savings comparison** screenshot in Satu Mare (`"Unde iese coșul de unt + cafea + lapte cu 30 RON mai ieftin săptămâna asta în Satu Mare"`), linking waitlist in comment/profile per group rules. | 75 | 0 RON |
| **Week 2–3** | Micro-flyers / QR cards + university/dorm noticeboards (`Careiului` / `Centru` coffee shops, community boards — with permission) | Print 150 A6 QR cards (`?ref=qr-sm`) linking straight to waitlist page. | 40 | ~100 RON |
| **Week 3** | Targeted Meta / Facebook local ad (`Satu Mare + 10 km`, age `23–55`, grocery/family interests) | 50 RON/day × 3 days test driving directly to waitlist landing page (pause immediately if CPL > 3.50 RON). | 50 | ~150 RON |
| **Total** | | | **200** | **~250 RON `[ESTIMATE]`** |

---

## 3. Competitor Table (Romania Grocery & Flyer Apps)

> **Important:** Verify live feature sets, ad monetization, and Store ratings in Google Play / App Store for Romania directly (`[UNVERIFIED]` items are marked below; no pricing/user counts are invented).

| App / Site | What It Covers | How It Likely Gets Data | Price to Shopper | Weaknesses / PromoMap Wedge |
|---|---|---|---|---|
| **Kimbino** (`kimbino.ro`) | Supermarket, pharmacy, electronics PDF/image flyers across Romania (Lidl, Kaufland, Penny, Carrefour, Auchan, Mega Image, Profi — `per search_web`) | Retailer brochures / partner placements + public catalogs `[UNVERIFIED]` | Free (ad-supported `[UNVERIFIED]`) | Flyer-page image UX; slow to compare exact `RON/kg` unit price across two chains; no store-level radius map `[UNVERIFIED]` |
| **Ofertolino** (`ofertolino.ro`) | Local brochures & chain catalogs with store addresses/hours & shopping list (`per search_web`) | Public catalogs & retailer placements `[UNVERIFIED]` | Free (ad-supported `[UNVERIFIED]`) | Centered on flipping brochures rather than map-first multi-store product search or 1-stop vs 2-store basket math `[UNVERIFIED]` |
| **Catalog AZ** (`catalog-az.ro`) | Web portals of weekly Romanian hypermarket flyers (`per search_web`) | Web catalog aggregation `[UNVERIFIED]` | Free (display ads `[UNVERIFIED]`) | Web brochure viewer; clunky on mobile while walking aisles; no radius filter or watchlist price alerts `[UNVERIFIED]` |
| **Retailer own apps** (Lidl Plus, Kaufland Card, Penny, Carrefour Act for Good, Profi) | Deep coupons, personalized loyalty QR discounts (`[UNVERIFIED]`) | First-party retailer POS / CRM | Free | Siloed to 1 chain at a time; shopper must open 5 apps to plan a single weekend trip |
| **Bringo / Glovo / Wolt** | Live delivery inventory & promo banners (Carrefour, Penny, Auchan etc. `[UNVERIFIED]`) | Direct retailer POS / partner integrations | Delivery + service fees + potential markup `[UNVERIFIED]` | Delivery pricing often differs from in-store promotional shelf prices; optimized for delivery, not in-person pickup `[UNVERIFIED]` |

---

## 4. Validation Go / No-Go Criteria (End of Week 3 Gate)

| Metric | **GO Threshold** | **PIVOT / REWORK** | **NO-GO Trigger** |
|---|---|---|---|
| Structured shopper interviews completed | `>= 12` in Satu Mare | `8–11` | `< 8` (insufficient signal) |
| Active deal-checking habit (`checked offers in past 7d` OR `compares 2+ stores`) | `>= 50%` of interviewees | `30–49%` | `< 30%` (problem is not urgent) |
| Weekly use intent + email/WhatsApp opt-in after seeing mockup | `>= 40%` give contact for beta | `25–39%` | `< 25%` (nice-to-have, low pull) |
| Waitlist sign-ups by end of Week 3 | `>= 200` (with `>= 25%` choosing 2+ preferred chains or returning via referral) | `100–199` | `< 100` even with Satu Mare outreach & 150 RON ad test |

---

## 3 Decisions You Must Make Now (Validation Pack)
1. **Do we keep Satu Mare alone for Validation Week 1–3, or include Baia Mare in the 200-signup pool?**  
   *Blocks:* Interview travel schedule, Meta ad geo-targeting, and waitlist landing page copy (`Satu Mare` vs `Satu Mare & Baia Mare`).
2. **Which acquisition channel pays the ~250 RON validation test (organic-only at 0 RON vs QR cards + 150 RON local Meta test)?**  
   *Blocks:* Week 2–3 traffic speed toward the 200 waitlist gate.
3. **What minimum GO bar triggers spending on Apple Developer ($99/yr) and legal review (`40% weekly intent + 200 waitlist` vs stricter)?**  
   *Blocks:* All cash commitments in Week 4 ([02_business_legal_pack.md](02_business_legal_pack.md)).
