#!/usr/bin/env bash
# Publishes a release that installed copies of Thumb pick up through Sparkle.
#
# Usage: scripts/release.sh <version> [notes.md] [--dry-run]
#
#   <version>   e.g. 1.1
#   notes.md    release notes, one "- item" per line; shown in the update window
#   --dry-run   build, sign and write the appcast, but publish nothing
#
# Without --dry-run it commits the version bump, pushes it and creates a GitHub
# release with the DMG and appcast.xml. The repository comes from SUFeedURL in
# Info.plist and has to be public: Sparkle downloads without signing in.

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PBXPROJ="$PROJECT_DIR/Thumb.xcodeproj/project.pbxproj"
BUILD_DIR="$PROJECT_DIR/build"
UPDATES="$BUILD_DIR/updates"
SPARKLE_BIN="$BUILD_DIR/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
REPO=$(plutil -extract SUFeedURL raw "$PROJECT_DIR/Thumb/Info.plist" | sed -E 's|https://github.com/([^/]+/[^/]+)/.*|\1|')

VERSION=""
NOTES=""
DRY_RUN=0
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        *) if [ -z "$VERSION" ]; then VERSION="$arg"; else NOTES="$arg"; fi ;;
    esac
done
if ! [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
    echo "Usage: scripts/release.sh <version> [notes.md] [--dry-run]" >&2
    exit 1
fi
if [ -n "$NOTES" ] && [ ! -f "$NOTES" ]; then
    echo "ERROR: no such file: $NOTES" >&2
    exit 1
fi
TAG="v$VERSION"

if [ "$DRY_RUN" -eq 0 ]; then
    if [ "$(gh repo view "$REPO" --json visibility --jq .visibility)" != "PUBLIC" ]; then
        echo "ERROR: $REPO is private, so installed copies can't download updates from it." >&2
        exit 1
    fi
    if [ -n "$(git -C "$PROJECT_DIR" status --porcelain)" ]; then
        echo "ERROR: commit your changes first, the release tag points at HEAD." >&2
        exit 1
    fi
    if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
        echo "ERROR: release $TAG already exists." >&2
        exit 1
    fi
fi

# Sparkle compares build numbers, so this one has to grow with every release.
# Until the bump is committed, any exit (a dry run, a failed build) undoes it.
mkdir -p "$BUILD_DIR"
cp "$PBXPROJ" "$BUILD_DIR/project.pbxproj.orig"
trap 'cp "$BUILD_DIR/project.pbxproj.orig" "$PBXPROJ"' EXIT
BUILD=$(($(grep -m1 "CURRENT_PROJECT_VERSION" "$PBXPROJ" | sed 's/[^0-9]//g') + 1))
sed -i '' -E "s/MARKETING_VERSION = [0-9.]+;/MARKETING_VERSION = $VERSION;/; s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = $BUILD;/" "$PBXPROJ"
echo "==> Thumb $VERSION (build $BUILD)"

"$PROJECT_DIR/scripts/build-dmg.sh"

rm -rf "$UPDATES"
mkdir -p "$UPDATES"
cp "$BUILD_DIR/Thumb.dmg" "$UPDATES/Thumb-$VERSION.dmg"

# The current appcast keeps the entries of earlier releases.
if gh release download -R "$REPO" --pattern appcast.xml --dir "$UPDATES" >/dev/null 2>&1; then
    echo "==> Extending the published appcast"
else
    echo "==> No published appcast yet, starting a new one"
fi

# "- item" lines become the HTML list shown in Sparkle's update window.
if [ -n "$NOTES" ]; then cp "$NOTES" "$UPDATES/notes.md"; else echo "- Bug fixes and improvements." >"$UPDATES/notes.md"; fi
{
    echo "<ul>"
    sed -nE 's/^[-*] +(.*)$/  <li>\1<\/li>/p' "$UPDATES/notes.md"
    echo "</ul>"
} >"$UPDATES/Thumb-$VERSION.html"

# Signs the DMG with the Sparkle key from the login keychain.
"$SPARKLE_BIN/generate_appcast" \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --embed-release-notes \
    --maximum-deltas 0 \
    --link "https://github.com/$REPO" \
    "$UPDATES"
if ! grep -q "sparkle:edSignature" "$UPDATES/appcast.xml"; then
    echo "ERROR: the appcast isn't signed. Is the Sparkle key in the keychain?" >&2
    exit 1
fi

if [ "$DRY_RUN" -eq 1 ]; then
    echo "==> Dry run: nothing published, the version in the project is unchanged."
    echo "    $UPDATES/Thumb-$VERSION.dmg"
    echo "    $UPDATES/appcast.xml"
    exit 0
fi

echo "==> Publishing $TAG"
git -C "$PROJECT_DIR" commit -q -m "Release $VERSION" -- "$PBXPROJ"
trap - EXIT
git -C "$PROJECT_DIR" push -q
gh release create "$TAG" -R "$REPO" \
    --target "$(git -C "$PROJECT_DIR" rev-parse HEAD)" \
    --title "$TAG" \
    --notes-file "$UPDATES/notes.md" \
    "$UPDATES/Thumb-$VERSION.dmg" \
    "$BUILD_DIR/Thumb.dmg" \
    "$UPDATES/appcast.xml"
echo "==> Done: https://github.com/$REPO/releases/tag/$TAG"
