import Foundation
import Metal
import ImageIO

extension EngineTests {
    static func checkLUTs(_ bundle: URL, catalog: StockCatalog, source: URL) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LUTStore(folder: root.appendingPathComponent("library"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let header = "TITLE \"Test\"\r\nLUT_3D_SIZE 2 # test\r\n"
        let values = "0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n"
        let swap = "0 0 0\n0 0 1\n0 1 0\n0 1 1\n1 0 0\n1 0 1\n1 1 0\n1 1 1\n"
        func install(_ name: String, _ text: String) throws -> LUTItem {
            let url = root.appendingPathComponent(name).appendingPathExtension("cube")
            try Data(text.utf8).write(to: url)
            return try store.install(from: url)
        }
        let identity = try install("Identity", "\u{feff}" + header + values)
        let alias = try install("Same", "LUT_3D_SIZE 2\nLUT_3D_INPUT_RANGE 0 1\n" + values)
        let shifted = try install("Swap", header + swap)
        let limited = try install("Domain", header + "DOMAIN_MIN 0.25 0.25 0.25\nDOMAIN_MAX 0.75 0.75 0.75\n" + values)
        try require(identity == alias && store.list().count == 3 && shifted != identity, "LUT content identity")
        for invalid in ["", header, "LUT_1D_SIZE 2\n" + values, "LUT_3D_SIZE 66\n", header + values + "0 0 0",
                        header + "DOMAIN_MAX 0 0 0\n" + values, header + header + values,
                        header + values.replacingOccurrences(of: "1 0 0", with: "1 nan 0"),
                        header + values.replacingOccurrences(of: "1 0 0", with: "1 0 0 0")] {
            try require((try? ColorCube(data: Data(invalid.utf8))) == nil, "invalid LUT accepted")
        }
        print("PASS .cube parser, domains, content-based deduplication and invalid file rejection")

        let device = MTLCreateSystemDefaultDevice()!
        let pass = try FinishPass(device: device, bundle: bundle, store: store)
        let pixels: [SIMD4<UInt16>] = [SIMD4(65535,0,0,65535), SIMD4(0,65535,65535,65535),
                                     SIMD4(12345,32768,59999,65535), SIMD4(0,0,0,65535)]
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Unorm,
                                                                  width: pixels.count, height: 1, mipmapped: false)
        descriptor.storageMode = .shared
        let texture = device.makeTexture(descriptor: descriptor)!
        pixels.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0,0,pixels.count,1), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: pixels.count * 8)
        }
        var recipe = RenderRecipe.initial
        func output(_ curve: [UInt16]? = nil) throws -> [UInt16] {
            try pass.process(texture, recipe: recipe, highDepth: true, curve: curve, cached: true)
                .pixels.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        }
        let before = try output()
        recipe.lut = identity.selection
        try require(try output() == before, "identity LUT changed a 16-bit value")
        recipe.lut = shifted.selection
        let swapped = try output()
        try require(swapped[0] == 0 && swapped[2] == 65535 && swapped[8] == 59999 &&
                    swapped[9] == 32768 && swapped[10] == 12345, "red-fastest trilinear sample")
        recipe.lut?.intensity = 0.5
        let half = try output()
        try require(half[0] == 32768 && half[2] == 32768 && half[8] == 36172, "half strength LUT")
        recipe.lut?.intensity = 0
        try require(try output() == before, "zero intensity changed output")
        recipe.lut?.intensity = 1
        recipe.lut?.enabled = false
        try require(try output() == before, "disabled LUT changed output")
        recipe.lut = limited.selection
        let clipped = try output()
        try require(clipped[8] == 0 && clipped[10] == 65535 && abs(Int(clipped[9]) - 32769) <= 1,
                    "LUT domain and endpoint clamp")
        let afterCurve = try output([UInt16](repeating: 5000, count: 65536))
        try require(afterCurve[0] == 0 && afterCurve[9] == 0, "cube must follow curve")
        print("PASS GPU identity, channel order, full/half/zero intensity, bypass and post-curve input range")

        recipe.lut = shifted.selection
        recipe.lut?.intensity = 0.62
        recipe.framing = Framing(turns: 1, ratio: .portrait, zoom: 1.5)
        recipe.finish[.orange].hue = 12
        recipe.curve = .fade
        let file = RecipeFile(name: "Amber", recipe: recipe)
        let data = try file.encoded()
        let decoded = try RecipeFile.decode(data, catalog: catalog)
        let json = String(decoding: data, as: UTF8.self)
        try require(decoded.recipe == recipe.unframed && decoded.name == "Amber" &&
                    !json.contains("framing") && !json.contains("table.bin") && !json.contains(root.path)
                    && !json.contains("unavailable") && data.count < 8192, "portable recipe payload")
        var bad = recipe
        bad.lut?.intensity = 10
        var wrong = recipe
        wrong.settings.exposure = -999
        var missing = recipe
        missing.film = "unknown"
        for invalid in [bad, wrong, missing] {
            let content = try RecipeFile(name: "Invalid", recipe: invalid).encoded()
            try require((try? RecipeFile.decode(content, catalog: catalog)) == nil, "invalid recipe accepted")
        }
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        obj["version"] = 2
        let future = try JSONSerialization.data(withJSONObject: obj)
        try require((try? RecipeFile.decode(future, catalog: catalog)) == nil, "future version misread")
        let draft = DraftStore(folder: root.appendingPathComponent("draft"))
        try await draft.save(source: source, recipe: recipe)
        let saved = try await draft.load()
        try require(saved?.recipe == recipe, "draft lost LUT reference")
        try store.remove(shifted)
        let unavailable = try output()
        try require(!store.contains(shifted.id) && unavailable == before, "deleted LUT still applied from cache")
        let linked = try install("Renamed", header + swap)
        let relinked = try output()
        try require(linked.id == decoded.recipe.lut?.id && relinked != before, "LUT relinking")
        var history = EditHistory(recipe)
        history.commit(.initial)
        guard var undone = history.undo() else { throw RenderError.message("missing LUT undo step") }
        undone.lut?.unavailable = true
        history.commit(undone)
        try require(history.canRedo && history.redo() == .initial, "missing LUT erased redo")
        print("PASS versioned recipe round trip, range checks, draft, missing LUT fallback and relinking")

        let engine = FilmEngine(bundle: bundle, maxEdge: 320, previewLongEdge: 800, lutStore: store)
        var plain = RenderRecipe.initial
        // Grain and paper glare use fresh noise per render. Disable both for
        // a bit-exact comparison of the same photo with an identity table.
        plain.settings.grainActive = false
        plain.settings.glareActive = false
        let base = try await engine.render(url: source, recipe: plain)
        let repeatBase = try await engine.render(url: source, recipe: plain)
        plain.lut = identity.selection
        let same = try await engine.render(url: source, recipe: plain)
        try require(base.pixels == repeatBase.pixels, "control render changed without a LUT")
        try require(base.pixels == same.pixels, "identity changed actual live preview")
        plain.lut = linked.selection
        let preview = try await engine.render(url: source, recipe: plain)
        try require(preview.negativeWasCached && preview.pixels != base.pixels, "LUT preview or negative cache")
        let full = try await engine.render(url: source, recipe: plain, tier: .full, highDepth: true)
        plain.lut = nil
        let original = try await engine.render(url: source, recipe: plain, tier: .full, highDepth: true)
        try require(full.pixels != original.pixels && full.depth == 16, "full-size LUT path")
        for format in ExportFormat.allCases {
            let options = ExportOptions(format: format)
            let path = root.appendingPathComponent("test." + format.fileExtension)
            try await engine.export(url: source, recipe: plain, options: options, to: path)
            let neutral = try Data(contentsOf: path)
            plain.lut = linked.selection
            try await engine.export(url: source, recipe: plain, options: options, to: path)
            let tinted = try Data(contentsOf: path)
            let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(path as CFURL, nil)!, 0, nil)!
            try require(neutral != tinted && image.bitsPerComponent == (format == .png ? 16 : 8),
                        "exported unchanged colors or wrong depth")
            plain.lut = nil
        }
        print("PASS photo preview cache, full-size LUT, JPEG and 16-bit PNG exports")
    }
}
