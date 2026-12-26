#!/usr/bin/env bash
set -euo pipefail

# One-command PromoMAPS app update publisher:
#   bash scripts/publish_app_update.sh 1.0.2 "Descrierea noutăților din v1.0.2"
#
# Automatically:
#   1. Increments versionCode in mobile/pubspec.yaml and sets versionName to <NEW_VERSION>
#   2. Builds signed Android APK/AAB (same release keystore -> Android upgrades in-place!)
#   3. Builds iOS IPA
#   4. Updates web/site/catalog/config.json so all older installed apps show the update banner
#   5. Updates PromoMAPS-android.apk & PromoMAPS-ios.ipa in-place on Google Drive (same download links)
#   6. Deploys web/site/ to Firebase Hosting

NEW_VERSION="${1:-}"
RELEASE_NOTES="${2:-}"

if [[ -z "$NEW_VERSION" ]]; then
  echo "Usage: bash scripts/publish_app_update.sh <new_semver> [update_message]"
  echo "Example: bash scripts/publish_app_update.sh 1.0.2 'Săptămâni tematice noi și îmbunătățiri de viteză.'"
  exit 1
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PUBSPEC="$REPO_ROOT/mobile/pubspec.yaml"
CONFIG_JSON="$REPO_ROOT/web/site/catalog/config.json"

ANDROID_DRIVE_ID="1Oqr1P0S4UBL3dinkKlyptsyOwfHNUvtf"
IOS_DRIVE_ID="1KA3xGIanRW0xrYL-HlQvbEur_52s5O0f"

CURRENT_LINE="$(grep -E '^version:' "$PUBSPEC" | head -n1)"
CURRENT_CODE="$(echo "$CURRENT_LINE" | awk -F'+' '{print $2}' | tr -d '[:space:]')"
NEXT_CODE=$(( ${CURRENT_CODE:-1} + 1 ))

echo "==> Bumping mobile/pubspec.yaml to version: ${NEW_VERSION}+${NEXT_CODE} (in-place upgrade safe)"
python3 - "$PUBSPEC" "$NEW_VERSION" "$NEXT_CODE" <<'PY'
import re, sys
from pathlib import Path
p = Path(sys.argv[1])
ver, code = sys.argv[2], sys.argv[3]
text = p.read_text("utf-8")
updated = re.sub(r"^version:\s*.*$", f"version: {ver}+{code}", text, count=1, flags=re.MULTILINE)
p.write_text(updated, encoding="utf-8")
PY

echo "==> Building signed Android APK & AAB for v${NEW_VERSION}+${NEXT_CODE}..."
APP_VERSION="$NEW_VERSION" bash "$REPO_ROOT/scripts/build_release.sh"

echo "==> Building iOS IPA for v${NEW_VERSION}+${NEXT_CODE}..."
APP_VERSION="$NEW_VERSION" bash "$REPO_ROOT/scripts/build_ios_ipa.sh"

echo "==> Updating web/site/catalog/config.json to latest_app_version=${NEW_VERSION}..."
python3 - "$CONFIG_JSON" "$NEW_VERSION" "$RELEASE_NOTES" <<'PY'
import json, sys
from datetime import datetime, timezone
from pathlib import Path
p = Path(sys.argv[1])
ver, notes = sys.argv[2], sys.argv[3].strip()
cfg = json.loads(p.read_text("utf-8"))
cfg["updated_at"] = datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
cfg["latest_app_version"] = ver
cfg["android_update_url"] = "https://promomap-satumare-d7c1e.web.app/update.html"
cfg["ios_update_url"] = "https://promomap-satumare-d7c1e.web.app/update.html"
if notes:
    cfg["update_message"] = notes
else:
    cfg["update_message"] = f"PromoMAPS v{ver} este disponibilă. Apasă Actualizează — se instalează direct peste aplicația actuală fără dezinstalare."
p.write_text(json.dumps(cfg, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
PY

echo "==> Updating Google Drive installers in-place..."
if command -v gdrive >/dev/null 2>&1; then
  gdrive mutate update "$ANDROID_DRIVE_ID" "$REPO_ROOT/PromoMap-android.apk"
  gdrive mutate update "$IOS_DRIVE_ID" "$REPO_ROOT/PromoMap-ios.ipa"
else
  echo "WARNING: gdrive CLI not in PATH — upload PromoMap-android.apk & PromoMap-ios.ipa to Drive manually."
fi

echo "==> Deploying updated config.json & update.html to Firebase Hosting..."
(
  cd "$REPO_ROOT"
  npx -y firebase-tools@latest deploy --only hosting --project promomap-satumare-d7c1e --non-interactive
)

echo "✓ Published PromoMAPS v${NEW_VERSION}+${NEXT_CODE}! All older installs will now show the in-app update banner."
