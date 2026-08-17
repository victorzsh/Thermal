#!/bin/bash
# Regenerates Resources/AppIcon.icns from Design/AppIcon/Thermal.icon.
#
# Run this after changing the icon; scripts/build.sh only copies the .icns that
# this produces.
#
# The Icon Composer document is the source, and `ictool` rasterizes it with the
# same Liquid Glass pass the app itself uses — the specular, translucency, and
# shadow live in icon.json, not in the layer artwork. No GUI needed, though the
# document opens in Icon Composer for editing by hand.
#
#   ./scripts/make-icon.sh
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
ICON="$ROOT/Design/AppIcon/Thermal.icon"
ICNS="$ROOT/Resources/AppIcon.icns"
ICTOOL="/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"

if [ ! -x "$ICTOOL" ]; then
    echo "error: ictool not found at:" >&2
    echo "  $ICTOOL" >&2
    echo "It ships inside Xcode, alongside Icon Composer." >&2
    exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"

echo "==> Generating $ICON"
python3 "$ROOT/scripts/build-icon.py" "$ICON"

echo "==> Building the inset tool"
swiftc -O "$ROOT/scripts/inset-icon.swift" -o "$WORK/inset-icon"

# The plate is 824 of a 1024 canvas. ictool renders edge to edge, so the margin
# has to be added here — see scripts/inset-icon.swift for why it matters.
RATIO=0.8046875

echo "==> Rendering with Liquid Glass"
for spec in 16:1 16:2 32:1 32:2 128:1 128:2 256:1 256:2 512:1 512:2; do
    IFS=: read -r size scale <<< "$spec"
    name="icon_${size}x${size}"
    [ "$scale" = 2 ] && name="${name}@2x"
    px=$((size * scale))

    # Rendered at twice the final size, so downscaling into the content rect
    # resolves cleanly at 16 and 32 px.
    "$ICTOOL" "$ICON" --export-image --output-file "$WORK/full-$name.png" \
        --platform macOS --rendition Default \
        --width "$size" --height "$size" --scale $((scale * 2)) >/dev/null
    "$WORK/inset-icon" "$WORK/full-$name.png" "$SET/$name.png" "$px" "$RATIO"
done

echo "==> Packing $ICNS"
iconutil --convert icns --output "$ICNS" "$SET"

echo "==> Done: $ICNS ($(du -h "$ICNS" | cut -f1))"
