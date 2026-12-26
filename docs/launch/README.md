# PromoMap — Launch & Operations Playbook (`Satu Mare, Romania`)

> **Date created:** 2026-11-19 · **Launch area:** Satu Mare, Romania (expandable to Baia Mare & Cluj-Napoca)  
> **Chains in scope:** Lidl, Kaufland, Carrefour, Penny, Profi, Auchan, Mega Image (configured in `mobile/assets/promo_map_config.json` & `sources.romania.json`)

## Working Assumptions (5 Lines)
1. **City & Chains:** Launch market is **Satu Mare, Romania**, starting with the 7 chains already configured in the repo (`Lidl, Kaufland, Carrefour, Penny, Profi, Auchan, Mega Image`) and currency `RON`.
2. **Team & Time:** Assumed **1 solo operator/founder** (or 1–2 co-builders) dedicating **`15–20 hours/week` `[ESTIMATE]`** across validation, store/chain outreach, QA, and launch ops.
3. **Budget:** Assumed lean bootstrap budget of **5,000 RON (~1,000 EUR) `[ESTIMATE]`** over Months 1–3 before any paid marketing or full external IP filing.
4. **Target Launch Date:** **12 weeks from start (`~2027-02-11` assuming start `2026-11-23`)**, contingent on passing the Week 3 Validation Gate before scaling build/store work.
5. **Working Brand:** Using working name **`PromoMap`** until trademark/domain availability checks complete (5 alternatives included in Pack 2).

## Upfront Blocking Decisions (Max 3)
If any of these differ from your actual situation, update them before executing Week 1:
1. **Available hours/week & solo vs co-founder split** (`[ME ALONE / N PEOPLE]`, `[HOURS PER WEEK]`): blocks owner assignments and pace in [07_master_schedule.md](07_master_schedule.md).
2. **Cash budget cap (`[AMOUNT AND CURRENCY]`)**: blocks legal incorporation choice (`PFA` vs `SRL`), lawyer scope, and Apple Developer fee timing in [02_business_legal_pack.md](02_business_legal_pack.md).
3. **Target public launch date (`[DATE]`)**: blocks Google Play 14-day closed-test start date and App Store review submission deadline in [07_master_schedule.md](07_master_schedule.md).

---

## Playbook Deliverables Index

1. [01_validation_pack.md](01_validation_pack.md) — Shopper interviews (EN/RO), waitlist landing copy + `web/waitlist/index.html`, Romania competitor table, Go/No-Go criteria
2. [02_business_legal_pack.md](02_business_legal_pack.md) — PFA vs SRL setup, name/OSIM/EUIPO checks, 12-month budget & burn, 3 revenue models, lawyer-review drafts, live `2026-11-19` per-chain `robots.txt` audit
3. [03_technical_decisions_memo.md](03_technical_decisions_memo.md) — 2-page infrastructure comparison (`1k / 10k / 100k` users, OSMF tile policy), remote config / forced update / feature flags, security checklist
4. [04_merchant_partnership_pack.md](04_merchant_partnership_pack.md) — 1-page RO/EN pitch, 3-email outreach sequence, partner onboarding checklist, Phase 2 portal roadmap
5. [05_operations_pack.md](05_operations_pack.md) — Weekly ops calendar, 6 incident runbooks, 5 support email templates, report moderation policy, metrics & weekly review template
6. [06_growth_pack.md](06_growth_pack.md) — Play Store & App Store metadata (keywords, screenshot plan), 6-week Satu Mare launch plan, 10 social posts, retention rules, press note
7. [07_master_schedule.md](07_master_schedule.md) — 12-week critical-path schedule with owners, dependencies, hours, gates, and tomorrow's first 3 tasks
8. [08_risk_register.md](08_risk_register.md) — Top 12 risks with probability, impact, early warnings, and mitigations
9. [09_localization_and_expansion.md](09_localization_and_expansion.md) — RO/HU/EN localization, RON/EUR/HUF formatting, second-city expansion criteria (`Baia Mare`, `Cluj-Napoca`, `Oradea`)
10. [10_next_14_days.md](10_next_14_days.md) — Single-page Top 10 Actions for the next 14 days (starting with validation, not building)
