#!/bin/bash
# Cuts a release: bumps the version, builds + packages the DMG, signs it for
# Sparkle, updates appcast.xml, and publishes a GitHub release with both
# files attached.
#
#   ./scripts/release.sh 0.2.0 "What changed in this release"
#
# Respects the same env vars as build.sh / make-dmg.sh:
#   CODESIGN_IDENTITY  "Developer ID Application: ..." for a notarizable build
#   NOTARY_PROFILE     a `xcrun notarytool store-credentials` profile name
#
# Without CODESIGN_IDENTITY, this still works end-to-end (ad-hoc signed) —
# Sparkle's update signature is independent of code signing.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
REPO="victorzsh/Thermal"

VERSION="${1:?usage: release.sh <version> [\"release notes\"]}"
NOTES="${2:-Thermal $VERSION}"
TAG="v$VERSION"

if ! command -v gh >/dev/null 2>&1; then
    echo "error: gh (GitHub CLI) not found" >&2
    exit 1
fi

PLIST="$ROOT/Resources/Info.plist"
CURRENT_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
NEW_BUILD=$((CURRENT_BUILD + 1))

echo "==> Bumping version to $VERSION (build $NEW_BUILD)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEW_BUILD" "$PLIST"

echo "==> Building and packaging DMG"
"$ROOT/scripts/make-dmg.sh"
DMG="$ROOT/build/Thermal-$VERSION.dmg"
if [ ! -f "$DMG" ]; then
    echo "error: expected $DMG after make-dmg.sh" >&2
    exit 1
fi

echo "==> Signing DMG for Sparkle"
SIGN_UPDATE="$(find "$ROOT/.build/artifacts/sparkle" -maxdepth 3 -iname 'sign_update' -print -quit)"
SIG_OUTPUT="$("$SIGN_UPDATE" "$DMG")"
ED_SIGNATURE="$(echo "$SIG_OUTPUT" | grep -o 'sparkle:edSignature="[^"]*"' | cut -d'"' -f2)"
LENGTH="$(echo "$SIG_OUTPUT" | grep -o 'length="[^"]*"' | cut -d'"' -f2)"
if [ -z "$ED_SIGNATURE" ] || [ -z "$LENGTH" ]; then
    echo "error: could not extract signature from sign_update output:" >&2
    echo "$SIG_OUTPUT" >&2
    exit 1
fi

PUB_DATE="$(date -u '+%a, %d %b %Y %H:%M:%S +0000')"
DOWNLOAD_URL="https://github.com/$REPO/releases/download/$TAG/Thermal-$VERSION.dmg"
ITEM="    <item>
      <title>Version $VERSION</title>
      <pubDate>$PUB_DATE</pubDate>
      <sparkle:version>$NEW_BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[$NOTES]]></description>
      <enclosure url=\"$DOWNLOAD_URL\" length=\"$LENGTH\" type=\"application/octet-stream\" sparkle:edSignature=\"$ED_SIGNATURE\" />
    </item>"

echo "==> Updating appcast.xml"
APPCAST="$ROOT/appcast.xml"
python3 - "$APPCAST" "$ITEM" <<'PY'
import sys
path, item = sys.argv[1], sys.argv[2]
with open(path) as f:
    content = f.read()
marker = "<!-- scripts/release.sh prepends a new <item> here for every release. -->"
content = content.replace(marker, marker + "\n" + item)
with open(path, "w") as f:
    f.write(content)
PY

echo "==> Committing version bump"
git -C "$ROOT" add "$PLIST" "$APPCAST"
git -C "$ROOT" commit -m "Release $VERSION"
git -C "$ROOT" tag "$TAG"
git -C "$ROOT" push origin main "$TAG"

echo "==> Creating GitHub release $TAG"
# A second copy under a stable name. `releases/latest/download/Thermal.dmg`
# then keeps working across releases, which the website's download button
# relies on — a versioned filename under /latest/ 404s the moment the next
# release ships. The versioned copy stays because the appcast enclosure
# pins it per tag, and Sparkle must fetch exactly the file it signed.
STABLE_DMG="$ROOT/build/Thermal.dmg"
cp "$DMG" "$STABLE_DMG"

gh release create "$TAG" "$DMG" "$STABLE_DMG" "$APPCAST" \
    --repo "$REPO" \
    --title "Thermal $VERSION" \
    --notes "$NOTES"

echo "==> Done. Download page:"
echo "    https://github.com/$REPO/releases/tag/$TAG"
