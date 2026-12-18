#!/bin/bash
set -euo pipefail
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
cd "$root"
build="$root/ios/.build/tests"
app="$root/ios/.build/Payload/SpectralDarkroom.app"
sdk=macosx
target=arm64-apple-macos15.0
if [[ "${1:-}" == "--simulator" ]]; then
    sdk=iphonesimulator
    target=arm64-apple-ios18.0-simulator
    build="$root/ios/.build/simulator"
    app="$build/Payload/SpectralDarkroom.app"
    ./ios/build-iphone.sh --simulator
else
    if [[ ! -f "$app/stock-catalog.json" ]] || ! cmp -s ios/SpectralDarkroom/Finish.metal "$app/Finish.metal"; then
        ./ios/build-iphone.sh
    fi
    ./ios/Tools/build-engine.sh "$sdk" "$target" "$build"
fi
xcrun --sdk "$sdk" swiftc -O -parse-as-library -DENGINE_TESTS \
    -target "$target" -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" \
    -module-cache-path "$build/ModuleCache" \
    -Iengine/include -import-objc-header ios/SpectralDarkroom/Bridge.h \
    ios/SpectralDarkroom/{FilmEngine,RenderSettings,EditHistory,RecipeLibrary,BatchProgress,PhotoEdits,PrintDesign,FinishPass,ColorLUT,RecipeFile,LocalMasks,DraftStore,Histogram}.swift \
    ios/Tests/{EngineTests,LUTTests,MaskTests,PrintTests}.swift "$build/libspektrafilm.a" -lc++ \
    -framework Metal -framework Foundation -framework QuartzCore \
    -framework CoreText -framework CoreGraphics -framework Accelerate \
    -framework CoreImage -framework ImageIO -o "$build/engine-tests"
if [[ "$sdk" == iphonesimulator ]]; then
    xcrun simctl spawn "${2:-booted}" "$build/engine-tests" "$app" "$root/ios/Tools/reference-images"
else
    "$build/engine-tests" "$app" "$root/ios/Tools/reference-images"
fi
