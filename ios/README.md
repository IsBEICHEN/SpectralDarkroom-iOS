# Spectral Darkroom for iPhone

**0.10.0 · Build 16** · [Project overview](../README.md) · [Changes](../CHANGELOG.md) · [Roadmap](../docs/ROADMAP.md)

## Architecture and resources

This experimental iOS 18+ port uses the SpektraLab C++20 and Metal engine.
PhotosUI supplies the source file. Core Image applies its orientation and decodes
the image to linear sRGB before the film pass. The SwiftUI editor calls the engine
through a C bridge. Print-only edits can reuse the negative for the same image.
After export, the engine releases its full-resolution cache while preserving the preview.

The app bundles all 28 base profiles plus six product profiles, for a total of
25 films and nine print stocks. The build generates the catalog from these files.
The black-and-white paper's neutral filter packs and grades 00–5 are also bundled.
The editor saves Display P3 JPEG or 16-bit PNG images to Photos and keeps local
history copies for review and sharing.

Each stock picker supports a persistent custom order edited by dragging rows,
and a most recently used order that updates when a stock is selected.
Before import, material cards show bundled reference photographs rendered through
the engine. After import, compatible cards show the current photo with the proposed
film or paper and current adjustments. Reference image credits and licenses are in
`Tools/reference-images/NOTICE.md`.
Switching between film and paper returns the horizontal picker to the selected
stock. The search list groups stocks by type and marks the recommended paper
and calibrated alternatives. Compatible papers are listed first; papers
without a neutral filter pack for the selected negative are dimmed and disabled.
Positive slide stocks use direct film scanning
and do not expose paper choices. CineStill 800T's strong halation is identified in the
picker and can be reduced with the halation adjustment.
The base bundle name is ASCII `Darkroom` for sideloading tools; the Simplified
Chinese localized Home Screen name is 光谱暗房. The bundle identifier must be
an ASCII reverse-domain identifier from the signing profile, never the display
name. A signed IPA is tied to its team's profile and registered devices.
The advanced adjustment sheet exposes exposure, format, lens and scanner
blur, film curve, scene latitude, enlarger filter shifts and exposure, grain,
halation, couplers, paper glare, B&W paper grade and contrast mask. Desktop
features such as the full RAW editing workflow, overscan and date imprint remain outside this
phone interface.
Imported images are currently limited to a 4096-pixel long edge.
The app icon source is `SpectralDarkroom/Icon/AppIcon-1024.png`; its editable
Core Graphics drawing is `Tools/make-app-icon.swift`. The build compiles the
icon asset catalog with `actool`.

## Building the iPhone package

Run the following commands from the repository root on an Apple silicon Mac
with Xcode, the iOS SDK and Python 3. Build 16 was tested with Xcode 27.3.
The shell script invokes the compiler, asset catalog and packaging tools directly.

```sh
./ios/build-iphone.sh
./ios/Tools/verify-ipa.sh ios/out/SpectralDarkroom-unsigned.ipa
```

Pass an output directory as the first argument to `build-iphone.sh` to
override `ios/out`. The package has an ad-hoc signature,
which **does not permit direct installation on an iPhone**. Sign the app using
your own Apple development team and an appropriate provisioning profile before
installing. Do not share credentials or private signing keys. The build bundles MSL source files for runtime compilation. This runtime path must be checked on a real device.

The verifier checks the archive, local signature, device platform, arm64
architecture, version metadata, profiles, previews, runtime Metal sources and
license notices. It prints a SHA-256 digest. To check the published archive in
this checkout against its recorded digest, run the following command.

```sh
(cd downloads && shasum -a 256 -c SHA256SUMS)
```

The digest applies to the distributed file. Local rebuilds include a compile
timestamp and may have different Mach-O UUIDs and signatures.

The app and engine use GPL-3.0-or-later, the profiles and print LUTs use
CC BY-SA 4.0, and metal-cpp uses Apache-2.0. Keep the [notices](SpectralDarkroom/NOTICE.md)
when redistributing source or binaries.

## Frames and watermarks in 0.10.0

Open 边框与水印 from either export sheet. `PrintDesign` is part of the in-memory
`ExportOptions`. Neither recipes nor draft manifests store the design or caption.
The designer edits a temporary copy. Done applies the copy and Cancel discards it.
All decoration is off at launch.

`ExportOptions.compose` uses one Core Graphics context at the source bit depth
for rotation, scaling, paper, perforations and Core Text. An optional paper aspect
ratio changes the canvas shape. The long edge includes the frame and never exceeds
the cropped source's long edge or the user's limit. The whole crop fits inside the
frame. Captions and camera details use separate lines and shrink to fit the available
space. Without decoration the original crop-only fast path remains available.

The preview uses the same layout at up to 1280 pixels. After batch selection
a separate renderer previews the first item with the batch crop policy and no
local masks. Each import reads only the camera model, original capture date,
focal length, f-number, exposure time and ISO for the watermark. A missing
value leaves no placeholder. ImageIO encodes the rendered pixels with their
Display P3 profile without copying the source metadata dictionary.

## Local adjustments in 0.9.0

Open 局部 beside the crop control. The editor combines one linear gradient,
one radial gradient and a brush layer with any number of paint and erase
strokes. Each layer controls exposure, warmth, saturation, feather, inversion
and visibility. Drag with one finger to edit. Pan or zoom with two fingers
and double-tap with two fingers to reset the view.

`MaskSpace` stores points in normalized coordinates of the orientation-corrected
source. It maps each gesture through the current crop and quarter turns.
The overlay stays in the editor. The Metal finish pass evaluates both gradients
and a brush coverage plane after the curve and LUT, applying local adjustments
in linear Display P3 before 8-bit or 16-bit output. `BrushRaster` draws segments
in order and reuses earlier coverage when extending the same stroke history at
the same size and feather setting.

The draft manifest accepts an optional mask collection so older drafts still
load. Undo and redo keep the full edit. Applying a recipe preserves the current
photo's masks. Saved recipes, shared JSON, new photos and batch jobs omit masks,
including batches that copy the current crop.

## 3D LUTs and shared recipes in 0.8.0

The app reads UTF-8 `.cube` files up to 16 MiB with a single `LUT_3D_SIZE`
between 2 and 65. RGB values use red-fastest ordering. It accepts
`DOMAIN_MIN` and `DOMAIN_MAX` or a shared `LUT_3D_INPUT_RANGE`. A missing
domain defaults to 0–1. One-dimensional tables and combined shapers are unsupported.

Each library item stores its display name separately from the canonical float
table in Application Support. A SHA-256 digest of the domain and sample rows
identifies equivalent tables regardless of filename, comments or title.
The Metal finish pass interpolates the table in encoded Display P3 after the
tone curve. It blends the result at the selected strength before the final
8-bit or 16-bit output conversion. A renderer caches one table at a time.

The [example document](../examples/Amber.json) uses format
`org.spectraldarkroom.recipe` and version 1. The app validates the stock
combination, parameter ranges and LUT reference before offering to save a new
recipe. A missing table can be relinked by importing [the matching cube](../examples/Amber-Dusk.cube).
Shared JSON excludes images, local paths, LUT payloads, crop, local masks, undo and export settings.
Older local recipes decode without a LUT.

## Selective color and local drafts in 0.7.0

Open the color sheet to edit eight HSL ranges or adjust vignette and sharpening.
The Metal finish pass reads the engine’s RGBA16 texture, applies luma sharpening,
blends adjacent hue bands, adds a vignette centered on the crop and applies the
tone curve. Zero settings bypass the extra GPU pass. The final buffer is shared
with the display or encoder. Both 8-bit and 16-bit output paths use the same
adjustments. The histogram counts cropped preview pixels in 256 RGB or luma
bins, with square-root scaling to keep small peaks visible.

Autosave defaults to on. Application Support/EditorDraft holds one imported
image and an atomic JSON manifest with its recipe, framing and optional local masks. Only a successful
replacement retires the previous image. The folder is marked for exclusion
from backup. Undo history, export settings and batch queues stay out of the
manifest. The draft menu allows immediate saving or disabling and deleting
the local copy while keeping the open working image accessible.

## Color, composition and output in 0.6.0

White balance adapts input colors before film simulation. The default 6500 K
and zero tint bypass the filter. Changing white balance invalidates the cached
input. The five-point tone curve operates on Display P3 RGB values after the
film pass. A cubic Hermite interpolator supplies the editor graph and the 16-bit
lookup table. Both adjustments travel with recipes. Missing values from version
0.5 decode to neutral settings.

Crop position uses normalized coordinates in the rotated image. The editor,
comparison, stock cards and file encoder share the same source rectangle. Each
crop confirmation creates one undo entry. A new import resets composition.
Batch export can optionally reuse the current framing on the selected photos.

JPEG quality ranges from 70 to 100, defaulting to 95. PNG uses the engine's
16-bit result directly, without going through an 8-bit preview. Both formats
retain Display P3. Resize after cropping and rotation, with an optional 2560
or 1600 pixel long-edge limit. The input cap remains 4096 pixels. Smaller
images are never upscaled. Both formats are available from local history.

## Recipes and batch export in 0.5.0

Save a named recipe from the editing panel, then tap it to apply all settings in
one undo step. The menu on each recipe supports renaming and deletion. Star a
film on its card to filter the carousel or search by favorites. The library stores
settings and film IDs locally in a versioned UserDefaults entry. It contains no photos.

A separate renderer produces 320-pixel thumbnails for visible compatible cards.
Thumbnail generation pauses during editing and export. Thumbnails share the same
stock selection rules as the editor. Select a new negative to use its recommended
paper. Tapping the current film again preserves the selected paper.

Batch export snapshots the current recipe for an ordered selection of up to
30 images. It loads one input at a time and shares the single-photo encoding and
Photos write path. Keep the app in the foreground. Stopping preserves completed
writes. Continue in the same sheet to retry failed and unprocessed items.
Dismissal ends the batch. Each local history copy uses additional disk space.

## Editing in 0.4.0

The preview samples slider changes while you drag. Release to finish the edit.
Press and hold the preview to compare it with the original at the same location.
Pinch to zoom up to 5× and pan to inspect details. Double-tap to zoom in or reset.
These gestures affect the preview only. The advanced controls keep the image
visible, including in landscape.

Undo and redo store up to 60 recipe changes in memory. A slider drag or a change
of film and its matched paper counts as one edit. Importing a photo starts a new
history with the current recipe. Export history is independent of undo.

## Development and tests

Build the device package first to refresh the resources used by the macOS test.
Run the regression suite from the repository root on an Apple silicon Mac.

```sh
./ios/build-iphone.sh
./ios/Tools/test-engine.sh
```

To build a simulator app separately, run `./ios/build-iphone.sh --simulator`.
Its output is `ios/.build/simulator/Payload/SpectralDarkroom.app`.
The following command rebuilds that app and runs the same tests on an
already booted arm64 iPhone simulator. Substitute the simulator UDID for
`booted` if there is more than one.

```sh
./ios/Tools/test-engine.sh --simulator booted
```

Both tests use the app's Swift rendering code and its bundled catalog.
The print tests cover 160 layout combinations, Chinese captions at five positions,
safe margins, metadata selection and missing values, per-photo batch isolation,
and round trips through the JPEG and 16-bit PNG encoders.
The mask tests check seven crop ratios, four rotations, zoom, incremental paint
and erase, local adjustment values, inversion, draft recovery, undo and redo,
recipe and batch isolation, and actual output pixel placement after cropping
and rotation. A real photo exercises negative reuse and full-resolution export.
The LUT tests cover parser errors, canonical IDs, channel ordering, trilinear
interpolation, intensity, domain clipping, table deletion and relinking,
file version checks and export depth. Pixel-exact identity tests switch off
both grain and print glare because they introduce random noise.
They check local recipes, favorites, batch retry bookkeeping, edit history,
original preview dimensions, grade overrides, slider limits, cached and invalidated negatives,
switching photos, memory recovery, 0.5 and 0.6 recipe migration, curves, white balance,
HSL isolation, sharpening, crop-aware histograms and vignettes, draft replacement and discard,
rotation direction, crop geometry, JPEG and 16-bit PNG output, and all 25 default film
pairings at thumbnail, live and full resolution. They do not write to Photos. Check
the picker, permissions, full-size memory use and sustained rendering on a
physical phone before distributing a signed build.
