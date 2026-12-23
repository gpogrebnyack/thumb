#!/usr/bin/env bash
# Builds a Release Thumb.app and packages it into build/Thumb.dmg.
#
# Signs with a stable identity (not notarized): $SIGN_IDENTITY if set, otherwise
# the first "Developer ID Application" or "Apple Development" certificate in the
# keychain, otherwise ad-hoc.
#
# Usage: scripts/build-dmg.sh

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
DERIVED_DATA="$BUILD_DIR/DerivedData"
APP="$DERIVED_DATA/Build/Products/Release/Thumb.app"
STAGING="$BUILD_DIR/dmg-staging"
DMG="$BUILD_DIR/Thumb.dmg"
LOG="$BUILD_DIR/build.log"

if ! xcodebuild -version >/dev/null 2>&1; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

mkdir -p "$BUILD_DIR"
rm -rf "$APP"

echo "==> Building Thumb (Release)"
if ! xcodebuild \
    -project "$PROJECT_DIR/Thumb.xcodeproj" \
    -scheme Thumb \
    -configuration Release \
    -derivedDataPath "$DERIVED_DATA" \
    -destination "generic/platform=macOS" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="-" \
    DEVELOPMENT_TEAM="" \
    build >"$LOG" 2>&1
then
    echo "ERROR: build failed, see $LOG" >&2
    grep "error:" "$LOG" | tail -20 >&2 || true
    exit 1
fi

IDENTITY="${SIGN_IDENTITY:-}"
for kind in "Developer ID Application" "Apple Development"; do
    [ -n "$IDENTITY" ] && break
    IDENTITY=$(security find-identity -v -p codesigning | grep "\"$kind" | head -1 | sed -E 's/.*"(.*)".*/\1/') || true
done
if [ -z "$IDENTITY" ]; then
    echo "WARNING: no signing certificate found, signing ad-hoc." >&2
    IDENTITY="-"
fi
echo "==> Signing"
# --deep also re-signs Sparkle's helpers, so the whole bundle has one signature.
codesign --force --deep --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"

echo "==> Packaging"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "Thumb $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGING"

echo "==> Done: $DMG ($VERSION, $(du -h "$DMG" | cut -f1 | tr -d ' '))"
