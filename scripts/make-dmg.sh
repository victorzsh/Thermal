#!/bin/bash
# Packages build/Thermal.app into a drag-to-install DMG: the .app next to an
# /Applications symlink, so the Finder window that opens on mount is the
# familiar "drag this onto that" install screen.
#
#   ./scripts/make-dmg.sh            builds (ad-hoc) then packages
#   ./scripts/make-dmg.sh --skip-build   packages whatever is already in build/
#
# Respects CODESIGN_IDENTITY the same way build.sh does — export it before
# calling this script for a Developer ID-signed, notarizable DMG.
#
# If NOTARY_PROFILE is also set, the DMG is submitted to Apple notarization
# and stapled. Create the profile once with:
#   xcrun notarytool store-credentials thermal-notary \
#       --apple-id you@example.com --team-id TEAMID --password app-specific-password
# then export NOTARY_PROFILE=thermal-notary before calling this script.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/Thermal.app"
STAGING="$ROOT/build/dmg-staging"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
DMG="$ROOT/build/Thermal-$VERSION.dmg"

if [[ "${1:-}" != "--skip-build" ]]; then
    "$ROOT/scripts/build.sh"
fi

if [ ! -d "$APP" ]; then
    echo "error: $APP not found" >&2
    exit 1
fi

echo "==> Staging DMG contents"
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/Thermal.app"
ln -s /Applications "$STAGING/Applications"

echo "==> Building $DMG"
hdiutil create -volname "Thermal" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null

rm -rf "$STAGING"

if [ -n "${CODESIGN_IDENTITY:-}" ]; then
    echo "==> Signing DMG with Developer ID ($CODESIGN_IDENTITY)"
    codesign --force --sign "$CODESIGN_IDENTITY" --timestamp "$DMG"
fi

if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "==> Submitting for notarization (this can take a few minutes)"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    echo "==> Stapling ticket"
    xcrun stapler staple "$DMG"
fi

echo "==> Done: $DMG"
