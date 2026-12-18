#!/usr/bin/env bash
# Builds the signed release APK for Turns Calling.
#
#   ./build_release.sh
#
# 1. ./gradlew :app:assembleRelease (signs with my-upload-key.jks via keystore.properties)
# 2. zipalign
# 3. apksigner re-signs with v1 + v2 + v3 enabled. AGP skips the v1 (JAR) signature when
#    minSdk >= 24 even if enableV1Signing=true, and the product requirement is that all three
#    schemes are present, so the v1 signature is added here with the same key.
# 4. Verifies and prints the certificate SHA-256.
#
# Credentials are read from keystore.properties (gitignored). Nothing is hardcoded.
set -euo pipefail
cd "$(dirname "$0")"

: "${ANDROID_HOME:=${ANDROID_SDK_ROOT:-/opt/android-sdk}}"
export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME"

if [ ! -f keystore.properties ]; then
  echo "keystore.properties not found. Copy keystore.properties.example and fill it in." >&2
  exit 1
fi

prop() { grep -E "^$1=" keystore.properties | head -1 | cut -d= -f2- | tr -d '\r'; }
STORE_FILE="$(prop storeFile)"
STORE_PASSWORD="$(prop storePassword)"
KEY_ALIAS="$(prop keyAlias)"
KEY_PASSWORD="$(prop keyPassword)"
if [ -z "$STORE_FILE" ] || [ -z "$STORE_PASSWORD" ] || [ -z "$KEY_ALIAS" ] || [ -z "$KEY_PASSWORD" ]; then
  echo "keystore.properties is incomplete (storeFile/storePassword/keyAlias/keyPassword)." >&2
  exit 1
fi
KS_PATH="$STORE_FILE"
case "$KS_PATH" in /*) ;; *) KS_PATH="$(pwd)/$KS_PATH" ;; esac
if [ ! -f "$KS_PATH" ]; then
  echo "Keystore not found: $KS_PATH" >&2
  exit 1
fi

BUILD_TOOLS="$(ls "$ANDROID_HOME/build-tools" 2>/dev/null | sort -V | tail -1)"
ZIPALIGN="$ANDROID_HOME/build-tools/$BUILD_TOOLS/zipalign"
APKSIGNER="$ANDROID_HOME/build-tools/$BUILD_TOOLS/apksigner"
[ -x "$ZIPALIGN" ] || { echo "zipalign not found in build-tools/$BUILD_TOOLS" >&2; exit 1; }
[ -x "$APKSIGNER" ] || { echo "apksigner not found in build-tools/$BUILD_TOOLS" >&2; exit 1; }

VERSION_CODE="$(grep -E '^versionCode=' app/version.properties | cut -d= -f2 | tr -d '\r ')"
MAJOR="$(grep -E '^major=' app/version.properties | cut -d= -f2 | tr -d '\r ')"
MINOR="$(grep -E '^minor=' app/version.properties | cut -d= -f2 | tr -d '\r ')"
PATCH="$(grep -E '^patch=' app/version.properties | cut -d= -f2 | tr -d '\r ')"
VERSION_NAME="${MAJOR}.${MINOR}.${PATCH}"

echo "==> Building v${VERSION_NAME} (versionCode ${VERSION_CODE})"
if [ -x ./gradlew ]; then GRADLE=./gradlew; else GRADLE="sh ./gradlew"; fi
$GRADLE :app:assembleRelease --no-daemon --console=plain

SRC="app/build/outputs/apk/release/app-release.apk"
mkdir -p dist
ALIGNED="dist/.aligned-$(date +%s).apk"
FINAL="dist/TurnsCalling-${VERSION_NAME}-vc${VERSION_CODE}-release.apk"

echo "==> zipalign"
"$ZIPALIGN" -f -p 4 "$SRC" "$ALIGNED"

echo "==> apksigner (v1 + v2 + v3)"
APKSIGNER_ARGS=(
  sign
  --ks "$KS_PATH"
  --ks-key-alias "$KEY_ALIAS"
  --ks-pass "env:TURNS_STORE_PASSWORD"
  --key-pass "env:TURNS_KEY_PASSWORD"
  --min-sdk-version 23
  --v1-signing-enabled true
  --v2-signing-enabled true
  --v3-signing-enabled true
  --v4-signing-enabled false
  --out "$FINAL"
  "$ALIGNED"
)
TURNS_STORE_PASSWORD="$STORE_PASSWORD" TURNS_KEY_PASSWORD="$KEY_PASSWORD" "$APKSIGNER" "${APKSIGNER_ARGS[@]}"
rm -f "$ALIGNED"

echo "==> verify (as installed on the declared minSdk 24+ range)"
"$APKSIGNER" verify --verbose --print-certs "$FINAL"
# apksigner reports "v1: false" above only because the APK's minSdk is 24, where the JAR scheme is
# not required; the v1 signature is present and is verified when the scheme range is evaluated down
# to API 21 (Android 5) — this is the check that proves all three schemes are embedded.
echo "==> verify all schemes (v1 + v2 + v3 evaluated from API 21)"
"$APKSIGNER" verify --min-sdk-version 21 --verbose --print-certs "$FINAL"

echo
echo "APK:        $FINAL"
echo "SHA-256:    $(sha256sum "$FINAL" | awk '{print $1}')"
"$APKSIGNER" verify --print-certs "$FINAL" | grep -i 'certificate SHA-256' || true
