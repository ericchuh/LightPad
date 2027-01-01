#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SDK_PATH="${LIGHTPAD_SDK:-}"
if [ -z "$SDK_PATH" ]; then
    if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
        SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
    else
        SDK_PATH="$(xcrun --show-sdk-path)"
    fi
fi

mkdir -p .tmp .swiftpm-cache/cache .swiftpm-cache/config .swiftpm-cache/security .swift-module-cache
export TMPDIR="$ROOT/.tmp"
export CLANG_MODULE_CACHE_PATH="$ROOT/.swift-module-cache"
export SWIFT_MODULECACHE_PATH="$ROOT/.swift-module-cache"

swift build \
    -c release \
    --sdk "$SDK_PATH" \
    --scratch-path "$ROOT/.build" \
    --cache-path "$ROOT/.swiftpm-cache/cache" \
    --config-path "$ROOT/.swiftpm-cache/config" \
    --security-path "$ROOT/.swiftpm-cache/security" \
    --disable-sandbox

APP="$ROOT/dist/轻启.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/release/LightPad" "$APP/Contents/MacOS/LightPad"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
chmod 755 "$APP/Contents" "$APP/Contents/MacOS" "$APP/Contents/Resources"
chmod 755 "$APP/Contents/MacOS/LightPad"
chmod 644 "$APP/Contents/Info.plist"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    chmod 644 "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -f "$ROOT/Resources/Assets.car" ]; then
    cp "$ROOT/Resources/Assets.car" "$APP/Contents/Resources/Assets.car"
    chmod 644 "$APP/Contents/Resources/Assets.car"
fi

# Keep the designated requirement tied to the bundle identifier instead of the
# build's cdhash. macOS records Screen Recording permission against this
# requirement; a cdhash requirement changes on every rebuild and leaves a
# stale toggle in System Settings that no longer matches the current app.
codesign --force --deep --sign - \
    --requirements '=designated => identifier "com.inklight.lightpad"' \
    "$APP" >/dev/null
if ! codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
    echo "Error: built app failed codesign verification" >&2
    exit 1
fi
if ! codesign -d -r- "$APP" 2>&1 | grep -Fq 'identifier "com.inklight.lightpad"'; then
    echo "Error: built app does not carry the LightPad designated requirement" >&2
    exit 1
fi
touch "$APP"

echo "Built: $APP"
