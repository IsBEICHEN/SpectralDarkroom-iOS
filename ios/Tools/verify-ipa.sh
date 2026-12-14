#!/bin/bash
# Verify a locally built iPhone package against this checkout.
set -euo pipefail
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
ipa=${1:-"$root/ios/out/SpectralDarkroom-unsigned.ipa"}
temp=$(mktemp -d "${TMPDIR:-/tmp}/spectral-verify.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT

unzip -tq "$ipa"
ditto -x -k "$ipa" "$temp"
app="$temp/Payload/SpectralDarkroom.app"
codesign --verify --strict --deep "$app"
xcrun lipo -verify_arch arm64 "$app/SpectralDarkroom"
xcrun vtool -show-build "$app/SpectralDarkroom" | grep -E 'platform[[:space:]]+IOS$'
python3 - "$app" "$root" <<'PY'
import json
import plistlib
import sys
from pathlib import Path

app, root = map(Path, sys.argv[1:])
source = root / "ios/SpectralDarkroom"
expected = plistlib.loads((source / "Info.plist").read_bytes())
actual = plistlib.loads((app / "Info.plist").read_bytes())
for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
            "CFBundleExecutable", "MinimumOSVersion", "UIDeviceFamily"):
    if actual.get(key) != expected[key]:
        sys.exit(f"Unexpected {key}: {actual.get(key)!r}, expected {expected[key]!r}")

def require_file(path):
    if not path.is_file() or path.stat().st_size == 0:
        sys.exit(f"Missing or empty resource: {path.relative_to(app)}")

catalog = json.loads((app / "stock-catalog.json").read_text())
for kind, count in (("films", 25), ("papers", 9)):
    ids = {item["id"] for item in catalog[kind]}
    if len(ids) != count or len(catalog[kind]) != count:
        sys.exit(f"Expected {count} unique {kind}")
    for stock in ids:
        require_file(app / "StockPreviews" / kind / f"{stock}.jpg")
        require_file(app / "engine/profiles" / f"{stock}.json")

for name in ("paper_grades.json", "engine/spektrafilm_constants.bin",
             "engine/neutral_print_filters.json", "engine/print_luts.json",
             "Licenses/GPL-3.0.txt", "Licenses/Apache-2.0.txt", "Licenses/NOTICE.md",
             "Licenses/PRODUCT_PROFILES_NOTICE.md", "Licenses/StockPreviews-NOTICE.md"):
    require_file(app / name)
shaders = root / "engine/src/shaders"
for path in [source / "Finish.metal", shaders / "spk_common.h", *shaders.glob("*.metal")]:
    packaged = app / ("engine/shaders" if path.parent == shaders else "") / path.name
    if packaged.read_bytes() != path.read_bytes():
        sys.exit(f"Packaged shader differs from source: {path.name}")
print(f"PASS {actual['CFBundleShortVersionString']} ({actual['CFBundleVersion']}), "
      "arm64 iPhone, 25 films, 9 papers, previews, shaders and notices")
PY
shasum -a 256 "$ipa"
