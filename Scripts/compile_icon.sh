#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# The app itself can be built with the Command Line Tools only. Regenerating
# the adaptive icon needs Xcode 26 or newer, because the Command Line Tools
# do not ship actool.
if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi

if ! xcrun --find actool >/dev/null 2>&1; then
    echo "actool is unavailable. Install Xcode 26 or newer, or run this script on a Mac that already has the compiled Resources/Assets.car and Resources/AppIcon.icns." >&2
    exit 1
fi

OUT="$ROOT/.tmp/icon-build"
rm -rf "$OUT"
mkdir -p "$OUT"

xcrun actool "$ROOT/Resources/AppIcon.icon" \
    --compile "$OUT" \
    --app-icon AppIcon \
    --output-partial-info-plist "$OUT/partial.plist" \
    --platform macosx \
    --target-device mac \
    --minimum-deployment-target 15.0 \
    --errors --warnings

cp "$OUT/Assets.car" "$ROOT/Resources/Assets.car"
cp "$OUT/AppIcon.icns" "$ROOT/Resources/AppIcon.icns"
chmod 644 "$ROOT/Resources/Assets.car" "$ROOT/Resources/AppIcon.icns"

ICTOOL="/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
if [ -x "$ICTOOL" ]; then
    "$ICTOOL" "$ROOT/Resources/AppIcon.icon" \
        --export-image \
        --output-file "$ROOT/Resources/AppIcon.png" \
        --platform macOS \
        --rendition Default \
        --width 1024 --height 1024 --scale 1 \
        --design-generation 27 >/dev/null
    chmod 644 "$ROOT/Resources/AppIcon.png"
fi

# actool's legacy .icns is optimized for the icon document, but it only
# contains a small subset of sizes. Build a complete iconset from the
# 1024px render so macOS 15–25 also get the full-resolution artwork.
if [ -f "$ROOT/Resources/AppIcon.png" ]; then
    ICONSET="$OUT/AppIcon.iconset"
    mkdir -p "$ICONSET"
    while IFS=: read -r size name; do
        sips -z "$size" "$size" "$ROOT/Resources/AppIcon.png" --out "$ICONSET/$name" >/dev/null
    done <<'SIZES'
16:icon_16x16.png
32:icon_16x16@2x.png
32:icon_32x32.png
64:icon_32x32@2x.png
128:icon_128x128.png
256:icon_128x128@2x.png
256:icon_256x256.png
512:icon_256x256@2x.png
512:icon_512x512.png
1024:icon_512x512@2x.png
SIZES
    iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
    chmod 644 "$ROOT/Resources/AppIcon.icns"
fi

rm -rf "$OUT"
echo "Updated Resources/Assets.car, Resources/AppIcon.icns and Resources/AppIcon.png"
