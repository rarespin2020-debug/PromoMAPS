#!/usr/bin/env bash
set -euo pipefail

# Builds an obfuscated ARM64 iOS release bundle in a space-free staging path
# (avoiding the upstream firebase_core SwiftPM URL-encoding bug on paths
# containing spaces) and packages PromoMap-ios.ipa into the repo root and
# web/site/downloads/.

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STAGE_DIR="$(mktemp -d /tmp/promomap-ios-build-XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

WEB_BASE_URL="${WEB_BASE_URL:-https://promomaps.web.app}"
PUBSPEC_VERSION="$(grep -E '^version:' "$REPO_ROOT/mobile/pubspec.yaml" | head -n1 | awk '{print $2}' | cut -d'+' -f1)"
APP_VERSION="${APP_VERSION:-${PUBSPEC_VERSION:-1.0.1}}"
SYMBOLS_DIR="$REPO_ROOT/mobile/build/symbols/ios"
FIREBASE_WEB_API_KEY="${FIREBASE_WEB_API_KEY:-AIzaSyAgIFLCyxFgvFcGzpMHC0gcH-elbh7Wijk}"

DART_DEFINES=(
  "--dart-define=APP_VERSION=$APP_VERSION"
  "--dart-define=WEB_BASE_URL=$WEB_BASE_URL"
  "--dart-define=LIVE_CATALOG_URL=$WEB_BASE_URL/catalog/promotions.json"
  "--dart-define=LIVE_CONFIG_URL=$WEB_BASE_URL/catalog/config.json"
  "--dart-define=ANDROID_STORE_URL=$WEB_BASE_URL/update.html"
  "--dart-define=IOS_STORE_URL=$WEB_BASE_URL/update.html"
  "--dart-define=FIREBASE_WEB_API_KEY=$FIREBASE_WEB_API_KEY"
)

if [[ -n "${SUPABASE_URL:-}" && -n "${SUPABASE_ANON_KEY:-}" ]]; then
  DART_DEFINES+=(
    "--dart-define=SUPABASE_URL=$SUPABASE_URL"
    "--dart-define=SUPABASE_ANON_KEY=$SUPABASE_ANON_KEY"
  )
fi
if [[ -n "${MAP_STYLE_URL:-}" ]]; then
  DART_DEFINES+=("--dart-define=MAP_STYLE_URL=$MAP_STYLE_URL")
fi

mkdir -p "$STAGE_DIR/mobile" "$STAGE_DIR/ipa/Payload" "$REPO_ROOT/web/site/downloads" "$SYMBOLS_DIR"
rsync -a --exclude build --exclude .dart_tool --exclude ios/Flutter/ephemeral \
  "$REPO_ROOT/mobile/" "$STAGE_DIR/mobile/"

(
  cd "$STAGE_DIR/mobile"
  flutter pub get --offline
  flutter build ios \
    --release \
    --no-codesign \
    --obfuscate \
    --split-debug-info="$STAGE_DIR/symbols" \
    "${DART_DEFINES[@]}" \
    "$@"
)

cp -R "$STAGE_DIR/symbols/." "$SYMBOLS_DIR/"
cp -R "$STAGE_DIR/mobile/build/ios/iphoneos/Runner.app" "$STAGE_DIR/ipa/Payload/Runner.app"
if [[ -f "$REPO_ROOT/mobile/ios/Runner/PrivacyInfo.xcprivacy" ]]; then
  cp "$REPO_ROOT/mobile/ios/Runner/PrivacyInfo.xcprivacy" \
    "$STAGE_DIR/ipa/Payload/Runner.app/PrivacyInfo.xcprivacy"
fi
rm -f "$REPO_ROOT/PromoMap-ios.ipa"
(
  cd "$STAGE_DIR/ipa"
  zip -qry "$REPO_ROOT/PromoMap-ios.ipa" Payload
)
cp "$REPO_ROOT/PromoMap-ios.ipa" "$REPO_ROOT/web/site/downloads/PromoMap-ios.ipa"
echo "Built $REPO_ROOT/PromoMap-ios.ipa ($(du -h "$REPO_ROOT/PromoMap-ios.ipa" | cut -f1))"
