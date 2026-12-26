# Deliverable 7 — Master Schedule (`12-Week Plan: Validation to Public Launch`)

> **Baseline pace:** `15–20 hours / week` `[ESTIMATE]` starting Monday **`2026-11-23`** -> Target Store Release **`2027-02-15`** (including mandatory 1-week App Store / Google Play review buffer).  
> **Critical Path (`[CP]`):** Validation Interviews + Waitlist (`W1–W3`) -> Gate 1 Go/No-Go (`W3`) -> Brand/SRL/Legal + Apple/Play Console KYC (`W4–W6`) -> Live Prod Infra + 100-Promo 95% Quality Gate (`W7–W8`) -> Closed Beta (`W9–W10`, incl. Play 14-day closed test rule if personal account) -> Pilot Gate & Store Submission (`W11`) -> 1-Week Review Buffer & Public Launch (`W12`).

---

## 1. 12-Week Master Table

| Week | Task | Owner | Dependency | Hours `[ESTIMATE]` | Status |
|---|---|---|---|---|---|
| **W1** | **`[CP]` Host `web/waitlist/index.html` + configure waitlist endpoint & tracking** | Founder / Eng | None (ready in repo) | `3 h` | Planned |
| **W1** | **`[CP]` Conduct 7 shopper interviews in Satu Mare (Careiului / Centru / Micro 14)** | Founder | Interview Guide (`Pack 1`) | `6 h` | Planned |
| **W1** | Run OSIM / EUIPO / ROTLD / ONRC availability search for top 5 brand names | Founder | Name shortlist (`Pack 2`) | `3 h` | Planned |
| **W1** | Send Email #1 (`Pack 4`) to Profi (unblock `robots.txt`) + top 5 chains + 5 local markets | Founder | Outreach templates (`Pack 4`) | `4 h` | Planned |
| **W2** | **`[CP]` Complete interviews #8–#15 + synthesize pain tally sheet** | Founder | W1 interviews | `7 h` | Planned |
| **W2** | **`[CP]` Distribute waitlist across Satu Mare groups + 150 A6 QR cards (`target 120 signups`)** | Founder | W1 hosted waitlist page | `6 h` | Planned |
| **W2** | Send Outreach Email #2 follow-up + meet with Romanian *Contabil* (`PFA vs SRL` questions) | Founder + Contabil | W1 outreach + `Pack 2` Qs | `3 h` | Planned |
| **W3** | **`[CP]` Run 150 RON Satu Mare Meta ad test -> reach `>= 200` waitlist sign-ups** | Founder | W2 waitlist progress | `5 h` | Planned |
| **W3** | Live website & flyer spot-audit of 6 `allowed` `.ro` chains (test JSON-LD/PDF paths) | Eng / Ops | `sources.romania.json` | `5 h` | Planned |
| **W3** | **`[CP][GATE 1]` VALIDATION GO / NO-GO (`2026-12-11`):** Check `>= 12` interviews, `>= 40%` weekly intent, `>= 200` waitlist | Founder | W1–W3 interviews + waitlist | `2 h` | **GATE 1** |
| **W4** | **`[CP]` Reserve ONRC name, file SRL / PFA + sign Romanian *Avocat* review (Privacy, Terms, DB rights)** | Founder + Avocat + Contabil | **Gate 1 GO** + W1 brand check | `8 h` | Planned |
| **W4** | **`[CP]` Open Apple Developer (`$99/yr`) & Google Play Console (`$25`) + complete KYC / D-U-N-S** | Founder | Final legal name (`W4`) | `4 h` | Planned |
| **W4** | Provision **Production Supabase (`eu-central-1` Pro)** + Sign DPAs (`Supabase, FCM, Resend, Tiles`) | Eng / Founder | **Gate 1 GO** | `4 h` | Planned |
| **W5** | **`[CP]` Configure production `MAP_STYLE_URL` (MapTiler / R2 PMTiles) + domain email `support@`** | Eng | W4 domain + Supabase | `6 h` | Planned |
| **W5** | Run `supabase db push` + `run-schema-tests.mjs` + manual Security & RLS Pentest Checklist | Eng | W4 Prod Supabase | `6 h` | Planned |
| **W5** | Configure Sentry EU (`opt-in`), Resend DKIM, billing alerts, and staging backup restore drill | Eng | W4 Prod Supabase | `4 h` | Planned |
| **W6** | **`[CP]` Ingest live Satu Mare offers across all active chains (`> 85%` OSM stores verified)** | Data Ops | W4 Legal chain review | `8 h` | Planned |
| **W6** | Publish public HTTPS `Privacy Policy`, `Terms of Use`, `Takedown`, & `Legal Notice` (`ANPC/SAL/SOL`) URLs | Founder + Avocat | W4 lawyer markup | `4 h` | Planned |
| **W6** | Prepare Romanian Store listings, App Privacy Labels, Play Data Safety, & 5 Store screenshots | Founder / Design | Final brand (`W4`) + `Pack 6` | `6 h` | Planned |
| **W7** | **`[CP][GATE 2]` DATA QUALITY GATE (`2027-01-08`):** Manual audit of **`100` live Satu Mare promotions** (`>= 95%` accuracy, `0` expired) | Catalog Ops | W6 live ingest + audit rules | `6 h` | **GATE 2** |
| **W7** | Real-device QA pass on `>= 3` Android phones (incl. 3 GB RAM) & `>= 2` iPhones + TalkBack/VoiceOver | QA / Eng | W5 prod config + W6 data | `7 h` | Planned |
| **W7** | Onboard first `1–3` Satu Mare independent / partner shops via Partner Checklist (`Pack 4`) | Founder | W1–W4 outreach | `4 h` | Planned |
| **W8** | **`[CP]` Upload Closed Beta builds to TestFlight & Google Play Closed Testing (`>= 12–20` testers)** | Release Mgr | **Gate 2** + W6 legal URLs | `5 h` | Planned |
| **W8** | Recruit first `30–50` waitlist shoppers into Closed Beta + monitor W8 daily ops calendar | Founder / Ops | W3 waitlist + W8 store tracks | `6 h` | Planned |
| **W9** | **`[CP]` Closed Beta Week 1–2 (`Google Play 14-day closed test window`): triage bugs, verify `< 5` reports/1k views** | Founder / Eng | W8 beta live | `10 h` | Planned |
| **W9** | Execute Wednesday/Thursday auto-actualisation + `runbook` drill (`takedown --dry-run` + layout fix test) | Ops | W8 beta live | `4 h` | Planned |
| **W10** | **`[CP]` Patch beta UX blockers + re-audit 100 promos + confirm D7 beta retention & crash-free `> 99.5%`** | Eng / Ops | W9 beta feedback | `9 h` | Planned |
| **W10** | Prepare launch-day social assets (10 posts), QR cards reprint (if needed), & local press note | Founder | `Pack 6` | `5 h` | Planned |
| **W11** | **`[CP][GATE 3]` PILOT READY GATE (`2027-02-05`):** Accuracy `>= 95%`, Play Data Safety & Apple Privacy complete, `0` P0/P1 bugs, `0` takedown blockers | Founder | W10 patch + Gate 2 maintained | `3 h` | **GATE 3** |
| **W11** | **`[CP]` STORE SUBMISSION (`+1 WEEK REVIEW BUFFER`):** Submit Release Candidate to Apple App Store & Google Play Production | Release Mgr | **Gate 3 READY** | `5 h` | Planned |
| **W11** | Resolve any App Store Review / Play Policy questions (`manual location picker`, attribution screenshots, account delete test) | Release Mgr | Store submission (`W11`) | `5 h` | Planned |
| **W12** | **1-Week Review Buffer + Public Launch (`2027-02-15`):** Waitlist email blast, local Satu Mare campaign, press emails, live ops watch | Founder | **Store Approvals (`W11–W12`)** | `14 h` | Planned |

---

## 2. Summary of Release Gates
1. **Gate 1 — Validation Go/No-Go (End of Week 3):** `>= 12` Satu Mare interviews, `>= 40%` weekly intent, `>= 200` waitlist signups -> **No-Go stops all legal/store spend!**
2. **Gate 2 — Data Quality Gate (Week 7):** Audited sample of **`100` active promotions** achieves **`>= 95%` accuracy** (`promo price`, `regular price`, `dates`, `unit`, `real store pin`) with **`0` expired** offers.
3. **Gate 3 — Pilot Ready Gate (Start of Week 11):** `>= 85%` of OSM Satu Mare supermarkets mapped, legal URLs live, Sentry crash-free `> 99.5%`, `< 5` wrong-price reports / 1,000 views during beta.
4. **Gate 4 — Store Submission Buffer (Week 11 -> Week 12):** Full **7-day review buffer** before sending waitlist emails or press releases so App Review / Google Play KYC delays never derail Launch Day.

---

## 3. First 3 Tasks to Do Tomorrow Morning
1. **Deploy `web/waitlist/index.html` on Cloudflare Pages / Netlify free tier** with a real form endpoint (Formspree or Supabase waitlist table) and test submitting your own email (`~90 min`).
2. **Book & conduct your first 3 non-leading shopper interviews** using the 12 questions in [01_validation_pack.md](01_validation_pack.md) (`~90 min`).
3. **Run OSIM, EUIPO, and ROTLD searches** on `PromoMap`, `HartaOferte`, `CoșLaPreț`, `RaftMap`, and `PretLoca` before picking the final brand name (`~60 min`).

---

## 3 Decisions You Must Make Tomorrow (Master Schedule)
1. **Select Monday Start Date (`2026-11-23` vs later) and locked `hours/week` commitment?**  
   *Blocks:* Concrete calendar dates for Gate 1 (`Week 3`) and Store Submission (`Week 11`).
2. **Personal Google Play account (`14-day / 12-tester closed test rule applies`) vs Company SRL Google Play Organization account (`faster production review once D-U-N-S verified`)?**  
   *Blocks:* Week 4–9 Beta track length (`+2 weeks` if individual Play account).
3. **Agree strict scope freeze on v1.0 mobile features during Weeks 1–8 (`no new big screens until Pilot Ready Gate`)?**  
   *Blocks:* Preventing build creep from delaying validation and data quality audits.
