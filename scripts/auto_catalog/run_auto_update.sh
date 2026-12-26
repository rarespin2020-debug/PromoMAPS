#!/usr/bin/env bash
set -euo pipefail

# Self-contained unattended PromoMAPS 5-chain catalog updater (scrape -> verify -> deploy -> verify live).
export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LOG_DIR="${REPO_ROOT}/logs"
LOG_FILE="${LOG_DIR}/auto_catalog.log"
mkdir -p "${LOG_DIR}"

cd "${REPO_ROOT}"

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$*" | tee -a "${LOG_FILE}"
}

log "=== Starting PromoMAPS automated 5-chain sales update ==="

log "1/6 Scraping live Kaufland & Auchan offers..."
python3 "${SCRIPT_DIR}/fetch_live_sales.py" 2>&1 | tee -a "${LOG_FILE}" || log "WARN: Kaufland/Auchan fetch had error (carry-forward active)"

log "2/6 Scanning live Lidl Romania campaigns..."
python3 "${SCRIPT_DIR}/fetch_lidl_campaigns.py" 2>&1 | tee -a "${LOG_FILE}" || log "WARN: Lidl fetch had error (carry-forward active)"

log "3/6 Scraping live Penny Romania __NUXT_DATA__ offers..."
python3 "${SCRIPT_DIR}/fetch_penny_offers.py" 2>&1 | tee -a "${LOG_FILE}" || log "WARN: Penny fetch had error (carry-forward active)"

log "4/6 Scraping live Carrefour Romania grocery offers..."
python3 "${SCRIPT_DIR}/fetch_carrefour_offers.py" 2>&1 | tee -a "${LOG_FILE}" || log "WARN: Carrefour fetch had error (carry-forward active)"

log "5/6 Building & verifying 42-city two-tier catalog (0 expired, <=1.80 MB legacy OTA, 100% live images)..."
python3 "${SCRIPT_DIR}/build_and_verify_catalog.py" 2>&1 | tee -a "${LOG_FILE}"

log "6/6 Deploying updated catalog to Firebase Hosting..."
npx -y firebase-tools@latest deploy --only hosting --project promomap-satumare-d7c1e --non-interactive 2>&1 | tee -a "${LOG_FILE}"

log "Verifying live endpoints https://promomaps.web.app/catalog/promotions.json & index.json ..."
curl -sS https://promomaps.web.app/catalog/promotions.json | python3 -c '
import json, sys
from datetime import datetime, timezone
raw = sys.stdin.buffer.read()
today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
d = json.loads(raw.decode("utf-8"))
promos = d.get("promotions", [])
cities = len({p["city"] for p in promos})
chains = len({p["chain_name"] for p in promos})
exp = sum(1 for p in promos if p["valid_to"] < today)
ver = d.get("catalog_version")
print(f"LIVE OTA OK: version={ver} deals={len(promos)} bytes={len(raw)} cities={cities} chains={chains} expired={exp}")
assert len(promos) >= 250 and len(raw) <= 1_887_436 and cities == 42 and chains >= 3 and exp == 0
' 2>&1 | tee -a "${LOG_FILE}"

log "=== PromoMAPS automated 5-chain sales update complete ==="
