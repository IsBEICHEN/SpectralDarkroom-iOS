#!/bin/bash
set -euo pipefail

root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
build="$root/ios/.preview-build"
app="$root/ios/.build/Payload/SpectralDarkroom.app"
references="$root/ios/Tools/reference-images"
output="$root/ios/SpectralDarkroom/StockPreviews"
sdk=$(xcrun --sdk macosx --show-sdk-path)

mkdir -p "$build/objects" "$output"
"$root/ios/Tools/build-engine.sh" macosx arm64-apple-macos15.0 "$build"
xcrun --sdk macosx swiftc -target arm64-apple-macos15.0 -sdk "$sdk" \
    -module-cache-path "$build/ModuleCache" \
    -I"$root/engine/include" -import-objc-header "$root/ios/SpectralDarkroom/Bridge.h" \
    "$root/ios/Tools/render-stock-previews.swift" "$build/libspektrafilm.a" -lc++ \
    -framework Metal -framework Foundation -framework QuartzCore \
    -framework CoreText -framework CoreGraphics -framework Accelerate \
    -framework CoreImage -framework ImageIO \
    -o "$build/render-stock-previews"
"$build/render-stock-previews" "$app" "$references" "$output"
