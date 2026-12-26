# Deliverable 4 — Merchant & Partnership Pack (`Romania`)

> **Use cases:** (1) Asking national chains (`Lidl, Kaufland, Carrefour, Penny, Profi, Auchan, Mega Image` — especially **Profi** where `robots.txt` blocks `/oferte`) for official feeds/permission; (2) Onboarding local Satu Mare independent groceries, bakeries, pharmacies, and butcher shops.

---

## 1. One-Page Retailer Pitch (Romanian + English Ready-to-Send)

### Varianta în Română (Pentru manageri locali & echipe de marketing retail)
**Subiect:** Aducem cumpărătorii din Satu Mare direct la raft — parteneriat PromoMap (0 cost la pilot)

**Ce este PromoMap:**  
PromoMap este aplicația de hartă locală pentru Android și iOS unde locuitorii din **Satu Mare** văd într-o secundă ce produse sunt la reducere azi pe o rază de `500 m – 10 km` și apasă **Navighează** direct spre magazinul dumneavoastră.

**De ce câștigă magazinul dumneavoastră:**
1. **Intenție ridicată de cumpărare în magazin:** Nu suntem o aplicație de livrare care percepe comisioane pe coș. Direcționăm clienții fizic în magazin (`Google Maps / Waze / Apple Maps`).
2. **Prețuri corecte, zero oferte expirate:** Afișăm sursa oficială, termenul de valabilitate și eliminăm automat promoțiile expirate (`< 7 zile`), protejând încrederea în brandul dumneavoastră.
3. **Actualizare zero-efort:** Putem prelua automat un link structurat (`Schema.org JSON-LD`, `CSV/JSON` sau `PDF săptămânal`), iar fiecare ofertă trimite trafic verificat spre pagina sau magazinul dvs.
4. **Control total & SLA < 24h:** Ne scrieți un email la `support@[DOMAIN].ro` și orice ofertă sau modificare se actualizează/elimină în sub 24 de ore (țintă `< 15 minute`).

**Ce propunem pentru pilotul din Satu Mare (90 de zile gratuit):**
- Acceptați furnizarea feed-ului săptămânal (sau confirmarea scrisă pentru indexarea ofertelor publice cu atribuire);
- Primiți lunar raport anonimizat cu **vizualizările de oferte** și **apăsările pe „Navighează”** din Satu Mare.

---

### English Version (For Regional / Marketing Teams)
**Headline:** Turn weekly catalog offers into verified store visits in Satu Mare — 0% commission, attribution-first.  
- **Map-first intent:** Shoppers within `500 m – 10 km` filter active deals by unit price (`RON/kg`) and tap **Navigate** straight to your store entrance.
- **Anti-stale guarantee:** Deals auto-expire on `valid_to`, display your official source URL + `"Price reported by [Store] · verified [Date]"`, and auto-queue after 3 shopper flags.
- **90-day free Satu Mare pilot:** Send a weekly `CSV/JSON/Schema.org` feed (or written permission for public catalog indexing) and receive monthly `promotion_view` + `navigate_tap` insights.

---

## 2. Three-Email Outreach Sequence (For Official Promotion Feed / Permission)

### Email 1 — Initial Ask (Day 0)
> **Subject:** Parteneriat feed promoții Satu Mare — PromoMap × `[Nume Lanț / Magazin]`  
> Bună ziua `[Nume / Echipa Marketing]`,  
> Lansăm în **Satu Mare** aplicația **PromoMap** (Android & iOS), care arată cumpărătorilor pe hartă reducerile active la produsele de zi cu zi și îi trimite direct în magazin prin Google Maps / Waze, cu atribuire și link către `[site-ul oficial]`.  
> Ne dorim să colaborăm curat și transparent: ne puteți pune la dispoziție un feed oficial (`JSON / CSV / XML`) sau acordul scris de utilizare a cataloagelor publice de pe `[domain.ro]`, astfel încât să afișăm exclusiv informații verificate și actualizate pentru magazinele `[Nume Lanț]` din Satu Mare?  
> Răspundem în sub 24h la orice solicitare de ajustare. Vă stau la dispoziție pentru un apel de 10 minute săptămâna aceasta.  
> Cu respect,  
> `[Your Name]`, Fondator PromoMap · `[PHONE]` · `support@[DOMAIN].ro`

### Email 2 — Value Proof Follow-Up (Day 4 if No Reply)
> **Subject:** Re: Parteneriat feed promoții Satu Mare — exemplar `[Nume Lanț]`  
> Bună ziua `[Nume]`,  
> Revin pe scurt cu 2 detalii practice despre modul în care prezentăm ofertele `[Nume Lanț]` în pilotul din Satu Mare:  
> 1. Fiecare ofertă afișează clar mențiunea *„Preț raportat de [Magazin] · verificat [Data]”* și trimite utilizatorul către `[URL oficial]`.  
> 2. Avem reguli stricte anti-oferte-expirate (eliminare automată la expirare) și raportare instant dacă apare o neconcordanță la raft.  
> Dacă preferați un contact tehnic/comercial diferit pentru Satu Mare sau județele din Nord-Vest, îmi puteți recomanda persoana potrivită?  
> Mulțumesc, `[Your Name]`

### Email 3 — Polite Final Check-In + Takedown Option (Day 10)
> **Subject:** Închidere solicitare — feed / permisiune `[Nume Lanț]`  
> Bună ziua `[Nume]`,  
> Ultimul mesaj pe acest subiect ca să nu vă încarc inbox-ul. Păstrăm `[Nume Lanț]` marcat pentru acord explicit / feed oficial în configurația noastră (`[PENTRU PROFI: momentan fluxul automat este dezactivat, respectând robots.txt]`).  
> Oricând doriți să activăm feed-ul oficial sau să actualizăm datele pentru Satu Mare, ne găsiți pe `support@[DOMAIN].ro` (timp de reacție `< 24h`).  
> O săptămână excelentă, `[Your Name]`

---

## 3. Simple Partner Onboarding Checklist (Target: `< 30 min` per Partner)

1. **Confirm Legal Authority & Contact:** Record partner name, email, phone, and written email permission (`permission.basis = "partner-feed"` or `"written-permission"`, `reviewed_on`, `contact_log` updated in `sources.romania.json`).
2. **Verify Real Store Pins:** Confirm exact store coordinates (`Nominatim` / OSM ID / physical entrance check) and opening hours in Satu Mare (`stores` table).
3. **Select Feed Method (Easiest First):**
   - Level 1: Weekly email with structured spreadsheet (`CSV` template: `title, product, promo_price, regular_price, unit, valid_from, valid_to, category`) or in-app `Settings -> Submit store promotions`.
   - Level 2: Public HTTPS webpage with `Schema.org Product/Offer JSON-LD`.
   - Level 3: Automated scheduled `JSON / XML` URL feed.
4. **Test Import & QA Gate:** Run dry-run import -> verify currency `RON`, unit prices, and valid dates `< 7 days` -> approve 100% of first batch in `Settings -> Review merchant submissions`.
5. **Send Live Screenshot + Takedown Direct Line:** Email 2 screenshots showing partner's live pin & attribution card + confirm `< 24h` takedown SLA.

---

## 4. Phase 2 Plan: Self-Serve Merchant Portal (Months 5–8)

*(Already scaffolded in mobile via `/merchant` -> `merchant_applications`, `merchant_review_screen.dart`, and `import-merchant-offers` Edge Function; expand to responsive web after 5+ paying/active Satu Mare merchants.)*
- **Phase 2a (Month 5):** Lightweight web upload login (Supabase Magic Link) allowing approved store managers to submit a `CSV` / paste product deals directly into `review` queue without installing Flutter on desktop.
- **Phase 2b (Month 6):** Partner Analytics card per store showing 7d/30d `promotion_view`, `save_tap`, and `navigate_tap` funnel metrics (`privacy-safe aggregates only`).
- **Phase 2c (Month 7–8):** Self-serve **Featured Deal Slot (`150 RON/wk`)** checkout via **Stripe (Romania SRL)** + automatic `e-Factura` webhook handoff to accounting software (`SmartBill` / `Oblio` `[VERIFY WITH CONTABIL]`).

---

## 3 Decisions You Must Make Before Week 4 (Merchant Pack)
1. **Who is our first direct pilot target: Profi (needed to unblock `robots.txt`), local independent Satu Mare markets/butchers, or a regional chain marketing lead?**  
   *Blocks:* Week 4 outreach list and onboarding template priority.
2. **Will the 90-day pilot offer include free monthly analytics PDF reports manually exported from Supabase?**  
   *Blocks:* Enabling basic store-level `navigate_tap` aggregation query cleanly.
3. **Who handles in-person drop-in visits to 5 Satu Mare store managers (`Careiului / Centru`) if emails go unanswered?**  
   *Blocks:* Local partner acquisition timeline.
