#!/bin/bash
# Builds the Rust core, links the Swift app against it, and assembles
# Thermal.app. No Xcode project and no `xcodebuild` — the Command Line Tools
# SDK already ships SwiftUI and AppKit, so SwiftPM is enough.
#
#   ./scripts/build.sh            build (ad-hoc signed)
#   ./scripts/build.sh --run      build, then launch
#   ./scripts/build.sh --install  build, then copy to /Applications
#
# To produce a Developer ID-signed build (needed for notarizing and for
# releases distributed outside /Applications drag-install), set
# CODESIGN_IDENTITY to the certificate's name or hash before invoking:
#
#   CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build.sh
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/Thermal.app"

# rustup installs here and does not touch the shell profile.
export PATH="$HOME/.cargo/bin:$PATH"

if ! command -v cargo >/dev/null 2>&1; then
    echo "error: cargo not found. Install Rust with:" >&2
    echo "  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh" >&2
    exit 1
fi

echo "==> Building Rust core"
cargo build --release -p thermal-core

echo "==> Building Swift app"
# SwiftPM does not treat a systemLibrary target's header as a dependency of the
# Swift sources, so editing thermal_core.h alone leaves the app compiled against
# the previous version of the ABI — exactly the drift the startup check exists to
# catch, made invisible. Touching a source when the header is newer forces the
# recompile that SwiftPM skips.
HEADER="Sources/CThermal/include/thermal_core.h"
STAMP=".build/release/Thermal"
if [ -f "$HEADER" ] && { [ ! -f "$STAMP" ] || [ "$HEADER" -nt "$STAMP" ]; }; then
    find Sources/Thermal -name '*.swift' -exec touch {} +
fi
swift build -c release --product Thermal

# SwiftPM resolves this per machine/architecture; found once and reused below
# instead of hardcoding a path that won't exist on a fresh checkout.
SPARKLE_FRAMEWORK="$(find "$ROOT/.build/artifacts/sparkle" -maxdepth 5 -iname 'Sparkle.framework' -print -quit)"
if [ -z "$SPARKLE_FRAMEWORK" ]; then
    echo "error: Sparkle.framework not found under .build/artifacts — run 'swift package resolve' first" >&2
    exit 1
fi

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$ROOT/.build/release/Thermal" "$APP/Contents/MacOS/Thermal"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$APP/Contents/Frameworks/Sparkle.framework"
cp -R "$SPARKLE_FRAMEWORK" "$APP/Contents/Frameworks/Sparkle.framework"

if [ -n "${CODESIGN_IDENTITY:-}" ]; then
    echo "==> Signing with Developer ID ($CODESIGN_IDENTITY)"
    SIGN_ARGS=(--force --options runtime --timestamp --sign "$CODESIGN_IDENTITY")
    FW="$APP/Contents/Frameworks/Sparkle.framework"
    # Sign inside-out: each nested executable/bundle before its container, per
    # Sparkle's documented signing order — a flat --deep sign works too, but this
    # matches what notarization actually re-validates and fails loudly on.
    codesign "${SIGN_ARGS[@]}" "$FW/Versions/B/Autoupdate"
    codesign "${SIGN_ARGS[@]}" "$FW/Versions/B/XPCServices/Downloader.xpc"
    codesign "${SIGN_ARGS[@]}" "$FW/Versions/B/XPCServices/Installer.xpc"
    codesign "${SIGN_ARGS[@]}" "$FW/Versions/B/Updater.app"
    codesign "${SIGN_ARGS[@]}" "$FW"
    codesign "${SIGN_ARGS[@]}" "$APP"
else
    # Apple Silicon refuses to run unsigned binaries. An ad-hoc signature needs
    # no developer account and is enough for a locally built app; --deep is fine
    # here since nothing downstream re-validates an ad-hoc signature.
    echo "==> Signing (ad-hoc)"
    codesign --force --deep --sign - --timestamp=none "$APP" >/dev/null 2>&1
fi

echo "==> Done: $APP"

for arg in "$@"; do
    case "$arg" in
        --install)
            echo "==> Installing to /Applications"
            rm -rf /Applications/Thermal.app
            cp -R "$APP" /Applications/Thermal.app
            ;;
        --run)
            echo "==> Launching"
            open "$APP"
            ;;
    esac
done
