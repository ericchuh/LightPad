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

swift test \
    --sdk "$SDK_PATH" \
    --scratch-path "$ROOT/.build" \
    --cache-path "$ROOT/.swiftpm-cache/cache" \
    --config-path "$ROOT/.swiftpm-cache/config" \
    --security-path "$ROOT/.swiftpm-cache/security" \
    --disable-sandbox \
    "$@"
