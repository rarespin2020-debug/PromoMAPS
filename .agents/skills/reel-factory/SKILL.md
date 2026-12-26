---
name: reel-factory
description: Autonomous 4-stage closed-loop Reels engine for PromoMAPS (write -> build -> post -> read). Generates 7-day Romanian Reel scripts from live catalog deals with 3 opening hooks (A/B/C), renders 1080x1920 H.264 videos in code with word-synced captions, publishes Trial Reels, and learns from Views, 3s Skips, and Comments.
---

# PromoMAPS ReelFactory

Closed-loop short-form video engine modeled on the `write -> build -> post -> read` workflow.

## Files
- **One-time brief:** `reel_factory/brief.json`
- **Feedback telemetry:** `reel_factory/results.json`
- **Weekly script planner:** `reel_factory/write_week.py` -> outputs `reel_factory/plan_week.json`
- **Code-based 1080x1920 30fps renderer:** `reel_factory/render_reel.swift` -> outputs `reel_factory/out/day<N>_hook<A|B|C>.mp4` + preview PNGs

## Brand & Legal Guardrails (Non-Negotiable)
- **Zero third-party retailer photos:** Never embed scraped product photos from Kaufland/Lidl/Auchan/Carrefour/Penny. All frames are rendered in code.
- **Natural Romanian copy:** Short, punchy, everyday Romanian. Never use AI-slop buzzwords or mention `preț pe kg` (user preference).
- **Primary CTA:** Always direct viewers to download the free app at `https://promomaps.web.app/#descarca` (0 lei, 0 reclame, 5 chains, 42 cities, 323+ stores).

## The 4-Stage Loop

### 1. `write` — Generate a 7-Day Plan with 3 Hooks (A/B/C) per Reel
```bash
python3 reel_factory/write_week.py
```
Reads `reel_factory/brief.json`, `reel_factory/results.json` (weighting toward past winning hook archetypes), and live `web/site/catalog/promotions-full.json`. Outputs `reel_factory/plan_week.json` with `Mon`..`Sun` scripts, each containing `hooks.A`, `hooks.B`, `hooks.C`, `story` (3 live deals), `offer`, and `caption_ro`.

### 2. `build` — Render All 3 Hook Variants in Code
Compile inside the sandbox:
```bash
swiftc -O -module-cache-path /tmp/swift_modcache reel_factory/render_reel.swift -o /tmp/render_reel
```
Run (use `BypassSandbox: true` if AVFoundation VideoToolbox requires hardware H.264 encoder access):
```bash
/tmp/render_reel reel_factory/plan_week.json 0 ALL reel_factory/out
```
Outputs `day1_hookA.mp4`, `day1_hookB.mp4`, `day1_hookC.mp4` plus `day1_hookA_preview.png` (inspect with `read_file` before posting to verify zero text clipping).

### 3. `post` — Publish as Instagram Trial Reels (or Spaced Tests)
1. Stage the `.mp4` into `<Artifact Directory>/browser_sandbox/uploads/` immediately before invoking the `browser` subagent.
2. Upload Hook A, Hook B, and Hook C as **Trial Reels** on Instagram (if the Trial toggle is unlocked on the Creator/Business account) so flops only reach non-followers. If Trial Reels aren't unlocked yet, post Hook A on Instagram Reels, Hook B on Facebook Reels / TikTok / YouTube Shorts, or space them 24h apart.
3. Paste `caption_ro` and add a first comment with `https://promomaps.web.app/#descarca`.

### 4. `read` — Capture Metrics & Feed Winners Back Into `results.json`
24–48 hours after posting, use the `browser` subagent to check Instagram/Facebook Insights for each variant (`views`, `skip_rate_3s`, `comments`), append the entry to `reel_factory/results.json`, mark `winner_hook` (`A`, `B`, or `C`), and increment `winning_archetypes` so the next `python3 reel_factory/write_week.py` run automatically generates more hooks in the winning style.
