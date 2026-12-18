import Foundation
import CoreGraphics
import Metal
import ImageIO

extension EngineTests {
    static func checkMasks(_ bundle: URL, source: URL) async throws {
        let size = CGSize(width: 953, height: 641)
        for turns in 0...3 {
            for ratio in CropRatio.allCases {
                let framing = Framing(turns: turns, ratio: ratio, zoom: 2.1, centerX: 0.28, centerY: 0.61)
                let space = MaskSpace(source: size, frame: framing)
                for scale in [0.7, 1, 5] {
                    let view = CGSize(width: space.displayed.width * scale, height: space.displayed.height * scale)
                    for point in [CGPoint.zero, CGPoint(x: view.width, y: view.height),
                                  CGPoint(x: view.width * 0.21, y: view.height * 0.83)] {
                        let stored = space.sourcePoint(point, in: view)
                        let mapped = space.displayPoint(stored, in: view)
                        try require(stored.valid && hypot(point.x-mapped.x, point.y-mapped.y) < 0.00001,
                                    "mask point failed round trip at rotation \(turns), \(ratio)")
                    }
                    let radius = space.brushRadius(0.12) * min(size.width, size.height)
                    try require(abs(radius - min(space.displayed.width, space.displayed.height) * 0.12) < 1e-6,
                                "brush radius changed with rotation")
                }
            }
        }
        print("PASS mask coordinates across all crop ratios, four orientations and zoom levels")

        let paint = MaskStroke(points: [.init(x: 0.15, y: 0.5), .init(x: 0.85, y: 0.5)], radius: 0.2, erase: false)
        let erase = MaskStroke(points: [.init(x: 0.5, y: 0.5)], radius: 0.08, erase: true)
        let w = 101, h = 81
        let raster = BrushRaster(strokes: [paint, erase], feather: 0.5, width: w, height: h)
        let alpha = try raster.make()
        try require(alpha[40*w+32] == 255 && alpha[40*w+50] == 0 && alpha[40*w+89] == 255 &&
                    (1...254).contains(alpha[52*w+32]) && alpha[60*w+32] == 0, "brush, edge falloff or eraser")
        let repainted = try BrushRaster(strokes: [paint, erase, paint], feather: 0, width: w, height: h).make()
        try require(repainted[40*w+50] == 255, "later stroke failed to repaint erasure")
        let outside = MaskStroke(points: [.init(x: -1, y: -1), .init(x: -0.7, y: -0.5)], radius: 0.1, erase: false)
        let offscreen = try BrushRaster(strokes: [outside], feather: 1, width: w, height: h).make()
        try require(offscreen.allSatisfy { $0 == 0 }, "out-of-crop stroke leaked into visible area")
        var progress: (key: BrushRaster, bytes: [UInt8])?
        let trace = (0..<180).map { i in
            MaskPoint(x: 0.05 + Double(i) / 200, y: 0.5 + sin(Double(i) / 10) * 0.28)
        }
        for n in stride(from: 1, through: trace.count, by: 1) {
            let path = MaskStroke(points: Array(trace.prefix(n)), radius: 0.09, erase: false)
            let step = BrushRaster(strokes: [paint, erase, path], feather: 0.62, width: 320, height: 220)
            let rendered = try step.make(reusing: progress)
            progress = (step, rendered)
            if n == trace.count {
                try require(try step.make() == rendered, "incremental brush did not match full raster")
                let undo = BrushRaster(strokes: [paint, erase], feather: 0.62, width: 320, height: 220)
                try require(try undo.make(reusing: progress) == undo.make(), "undo left stale paint")
            }
        }
        print("PASS continuous brush, 180-point incremental path, feather, erasing, repaint and offscreen clipping")

        let device = MTLCreateSystemDefaultDevice()!
        let pass = try FinishPass(device: device, bundle: bundle)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Unorm,
                                                                  width: w, height: h, mipmapped: false)
        descriptor.storageMode = .shared
        let texture = device.makeTexture(descriptor: descriptor)!
        let color = SIMD4<UInt16>(23500, 16800, 12300, 65535)
        let fixture = Array(repeating: color, count: w*h)
        fixture.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: w * 8)
        }
        var edit = RenderRecipe.initial
        func run(_ deep: Bool = true) throws -> RenderedFrame {
            try pass.process(texture, recipe: edit, highDepth: deep, curve: nil, cached: true)
        }
        func read(_ frame: RenderedFrame, _ x: Int, _ y: Int) -> SIMD4<UInt16> {
            frame.pixels.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: (y*w+x)*8, as: SIMD4<UInt16>.self) }
        }
        let a = MaskPoint(x: 0.25, y: 0.5), b = MaskPoint(x: 0.75, y: 0.5)
        let grad = LocalMask(start: a, end: b, feather: 1, exposure: 1)
        edit.masks[.linear] = grad
        let linear = try run()
        try require(read(linear,5,40).x > read(linear,50,40).x && read(linear,50,40).x > color.x &&
                    read(linear,95,40) == color, "linear gradient direction or endpoint")
        edit.masks[.linear]?.inverted = true
        let reversed = try run()
        try require(read(reversed,5,40) == color && read(reversed,95,40) == read(linear,5,40), "inverted linear")
        edit.masks[.linear]?.enabled = false
        let disabled = try run()
        try require(disabled.pixels == fixture.withUnsafeBytes { Data($0) }, "paused layer changed pixels")
        let radial = LocalMask(start: .init(x: 0.5,y: 0.5), end: b, exposure: 0, warmth: 1)
        edit.masks[.radial] = radial
        let warm = try run()
        let center = read(warm,50,40)
        try require(center.x > color.x && center.z < color.z && read(warm,50,7) == color &&
                    read(warm,64,40) == read(warm,50,54), "radial temperature, aspect or outside influence")
        edit.masks[.brush] = LocalMask(start: a, end: b, strokes: [paint, erase],
                                       feather: 0.5, exposure: 0, saturation: -1)
        let mixed = try run()
        let gray = read(mixed,32,40)
        try require(gray.x == gray.y && gray.y == gray.z && read(mixed,50,40) == center &&
                    read(mixed,5,5) == color, "stacked masks, eraser or desaturation")
        let low = try run(false)
        try require(low.pixels.indices.allSatisfy { low.pixels[$0] == mixed.pixels[$0*2+1] },
                    "8-bit and 16-bit local rendering diverged")
        edit.masks[.brush]?.strokes.append(paint)
        let filled = read(try run(),50,40)
        try require(filled.x == filled.z, "stale brush cache after repaint")
        print("PASS Metal gradient, radial, local EV, temperature, desaturation, inversion, bypass and 8/16-bit output")

        for turn in 0...3 {
            let frame = Framing(turns: turn, ratio: .square, zoom: 1.4, centerX: 0.51, centerY: 0.45)
            let area = MaskSpace(source: CGSize(width: w,height: h), frame: frame)
            let composed = try ExportOptions().compose(low.image(), framing: frame)
            let bytes = composed.dataProvider!.data! as Data
            for y in stride(from: 1, to: composed.height, by: 5) {
                for x in stride(from: 1, to: composed.width, by: 5) {
                    let p = area.sourcePoint(CGPoint(x: Double(x)+0.5, y: Double(y)+0.5), in: area.displayed)
                    let sourceIndex = 4 * (Int(p.y*Double(h))*w + Int(p.x*Double(w)))
                    for c in 0..<3 {
                        let delta = Int(bytes[y*composed.bytesPerRow+x*4+c]) - Int(low.pixels[sourceIndex+c])
                        try require(abs(delta) <= 1, "rotated/cropped mask export misaligned at \(turn)")
                    }
                }
            }
        }
        print("PASS masked pixel placement in the actual crop and export compositor for all four rotations")

        edit.framing = Framing(turns: 1, ratio: .square, zoom: 1.5)
        edit.masks[.linear]?.enabled = true
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DraftStore(folder: folder)
        try await store.save(source: source, recipe: edit)
        let restored = try await DraftStore(folder: folder).load()
        try require(restored?.recipe == edit, "draft lost masks or rotation")
        let doc = try RecipeFile(name: "No brush data", recipe: edit).encoded()
        let clean = try JSONDecoder().decode(RecipeFile.self, from: doc)
        try require(clean.recipe == edit.portable && clean.recipe.masks.count == 0 &&
                    !String(decoding: doc, as: UTF8.self).contains("strokes"), "shared local brush data")
        try require(edit.forBatch(includeFraming: true).masks.count == 0 &&
                    edit.forBatch(includeFraming: true).framing == edit.framing &&
                    edit.forBatch(includeFraming: false) == edit.portable, "batch inherited local masks")
        var history = EditHistory(.initial)
        history.commit(edit)
        var removed = edit
        removed.masks[.brush] = nil
        history.commit(removed)
        try require(history.undo() == edit && history.redo() == removed, "undo/redo lost a layer")
        print("PASS mask draft round trip, undo/redo, portable recipe and batch isolation")

        let engine = FilmEngine(bundle: bundle, maxEdge: 480, previewLongEdge: 800)
        var photo = RenderRecipe.initial
        photo.settings.grainActive = false
        photo.settings.glareActive = false
        let before = try await engine.render(url: source, recipe: photo)
        photo.masks[.linear] = grad
        let after = try await engine.render(url: source, recipe: photo)
        try require(after.negativeWasCached && before.pixels != after.pixels, "mask missed live preview/cache")
        let full = try await engine.render(url: source, recipe: photo, tier: .full, highDepth: true)
        photo.masks = LocalMasks()
        let plain = try await engine.render(url: source, recipe: photo, tier: .full, highDepth: true)
        try require(full.pixels != plain.pixels && full.depth == 16, "mask missing from full-size print")
        print("PASS real photo preview, negative reuse and full-resolution masked print")
    }
}
