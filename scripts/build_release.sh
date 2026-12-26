#!/usr/bin/env bash
set -euo pipefail

# Builds signed, AOT-compiled, R8-minified, obfuscated v1.0.0 public release
# artifacts for Android (ARM64 + ARMv7 APK + Google Play AAB) and optionally iOS.
#
# Optional environment overrides for future cloud upgrades:
#   SUPABASE_URL, SUPABASE_ANON_KEY, MAP_STYLE_URL, WEB_BASE_URL, APP_VERSION

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MOBILE_DIR="$REPO_ROOT/mobile"
SYMBOLS_DIR="$MOBILE_DIR/build/symbols"
WEB_BASE_URL="${WEB_BASE_URL:-https://promomaps.web.app}"
PUBSPEC_VERSION="$(grep -E '^version:' "$MOBILE_DIR/pubspec.yaml" | head -n1 | awk '{print $2}' | cut -d'+' -f1)"
APP_VERSION="${APP_VERSION:-${PUBSPEC_VERSION:-1.0.1}}"
APP_ID="${APP_ID:-ro.promomap.app}"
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

mkdir -p "$SYMBOLS_DIR/android" "$REPO_ROOT/web/site/downloads"

if [[ -z "${JAVA_HOME:-}" ]]; then
  for candidate in \
    /opt/homebrew/Cellar/openjdk@17/*/libexec/openjdk.jdk/Contents/Home \
    /opt/homebrew/Cellar/openjdk@21/*/libexec/openjdk.jdk/Contents/Home; do
    if [[ -d "$candidate" ]]; then
      export JAVA_HOME="$candidate"
      export PATH="$JAVA_HOME/bin:$PATH"
      break
    fi
  done
fi

echo "==> Building signed Android release APK (arm64-v8a + armeabi-v7a, R8 minified & obfuscated)..."
(
  cd "$MOBILE_DIR"
  flutter build apk \
    --release \
    --target-platform android-arm,android-arm64 \
    --obfuscate \
    --split-debug-info="$SYMBOLS_DIR/android" \
    --android-project-arg="localPromotionsApplicationId=$APP_ID" \
    "${DART_DEFINES[@]}"
)

cp "$MOBILE_DIR/build/app/outputs/flutter-apk/app-release.apk" "$REPO_ROOT/PromoMap-android.apk"
cp "$REPO_ROOT/PromoMap-android.apk" "$REPO_ROOT/web/site/downloads/PromoMap-android.apk"

echo "==> Building signed Android App Bundle (.aab for Google Play)..."
(
  cd "$MOBILE_DIR"
  flutter build appbundle \
    --release \
    --target-platform android-arm,android-arm64 \
    --obfuscate \
    --split-debug-info="$SYMBOLS_DIR/android" \
    --android-project-arg="localPromotionsApplicationId=$APP_ID" \
    "${DART_DEFINES[@]}"
)

cp "$MOBILE_DIR/build/app/outputs/bundle/release/app-release.aab" "$REPO_ROOT/PromoMap-android.aab"

echo "Built $REPO_ROOT/PromoMap-android.apk ($(du -h "$REPO_ROOT/PromoMap-android.apk" | cut -f1))"
echo "Built $REPO_ROOT/PromoMap-android.aab ($(du -h "$REPO_ROOT/PromoMap-android.aab" | cut -f1))"
