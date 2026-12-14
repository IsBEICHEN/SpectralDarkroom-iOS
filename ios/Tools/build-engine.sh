#!/bin/bash
# Build the same engine for the app, stock thumbnails and macOS regression tests.
set -euo pipefail
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
platform=$1
target=$2
build=$3
sdk=$(xcrun --sdk "$platform" --show-sdk-path)
mkdir -p "$build/objects"
sources=()
objects=()
for source in "$root"/engine/src/{core,gpu,pipeline}/*.cpp; do
    [[ "$source" == */vulkan_gpu.cpp ]] && continue
    sources+=("$source")
    objects+=("$build/objects/$(basename "$source" .cpp).o")
done
export root build sdk target platform
printf '%s\0' "${sources[@]}" | xargs -0 -P 4 -n 1 /bin/bash -ec '
    xcrun --sdk "$platform" clang++ -target "$target" -isysroot "$sdk" \
        -std=c++20 -O2 -fPIC -I"$root/engine/include" -I"$root/engine/src" \
        -I"$root/engine/src/core" -I"$root/engine/third_party/metal-cpp" \
        -c "$1" -o "$build/objects/$(basename "$1" .cpp).o"
' compile
rm -f "$build/libspektrafilm.a"
xcrun ar rcs "$build/libspektrafilm.a" "${objects[@]}"
