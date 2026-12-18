import Foundation
import CoreGraphics
import ImageIO
import Metal

// Exercise the actual iOS parameter mapping, session lifetime and JPEG path
// against the bundled resources on an Apple silicon Mac.
@main
struct EngineTests {
    static func require(_ condition: Bool, _ reason: String) throws {
        if !condition { throw RenderError.message(reason) }
    }

    static func params(_ engine: FilmEngine) async throws -> [String: NSNumber] {
        let data = try await engine.resolvedParameters()
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return json.compactMapValues { $0 as? NSNumber }
    }

    static func checkEditHistory() throws {
        var history = EditHistory(.initial, limit: 2)
        var first = RenderRecipe.initial
        first.settings.exposure = 1
        var second = first
        second.film = "fujifilm_c200"
        second.paper = "fujifilm_crystal_archive_typeii"
        history.commit(first)
        history.commit(first)
        history.commit(second)
        try require(history.undo() == first && history.undo() == .initial && !history.canUndo,
                    "one action must undo one full recipe")
        try require(history.redo() == first && history.redo() == second && !history.canRedo,
                    "redo did not restore the paired stock and paper")
        history.commit(.initial)
        try require(history.undo() == second && history.undo() == first && !history.canUndo,
                    "history exceeded its limit")
        history.commit(.initial)
        try require(!history.canRedo, "new edit kept a divergent redo branch")
        history = EditHistory(second)
        try require(!history.canUndo && !history.canRedo && history.current == second,
                    "new photo inherited old edits")
        print("PASS undo, redo, duplicate edits, history limit and reset")
    }

    @MainActor
    static func checkLibrary() throws {
        let suite = "SpectralTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = RecipeLibrary(defaults: defaults)
        var edit = RenderRecipe.initial
        edit.settings.exposure = -0.7
        edit.settings.grainActive = false
        edit.settings.halationBoost = 0.3
        try library.save(edit, name: "  夜景 A  ")
        try library.toggleFavorite(edit.film)
        try require(library.nameError(" 夜景 a ") != nil && library.nameError(" \n ") != nil,
                    "accepted empty or duplicate recipe name")
        let again = RecipeLibrary(defaults: defaults)
        try require(again.recipes == library.recipes && again.recipes.first?.name == "夜景 A" &&
                    again.recipes.first?.recipe == edit && again.favorites == [edit.film],
                    "recipe data did not survive reload")
        try require(again.availableName("夜景 A") == "夜景 A (2)", "import would replace existing recipe")
        let item = again.recipes[0]
        try again.rename(item, to: "街景")
        try require(again.recipes[0].id == item.id && again.recipes[0].name == "街景",
                    "renaming changed recipe identity")
        try again.remove(item)
        try again.toggleFavorite(edit.film)
        let empty = RecipeLibrary(defaults: defaults)
        try require(empty.recipes.isEmpty && empty.favorites.isEmpty, "deletions were not persistent")
        print("PASS recipe and favorite persistence, naming, renaming and deletion")
    }

    static func checkBatch() throws {
        var batch = BatchProgress(count: 5)
        batch.recordSaved(0, history: true)
        batch.recordFailure(1, reason: "unreadable")
        batch.recordSaved(2, history: false)
        try require(batch.completed == 3 && batch.remaining == 2 && batch.missingHistory == [2],
                    "incorrect partial batch counts")
        try require(batch.pending == [1, 3, 4], "retry included an already saved photo")
        batch.beginRetry()
        for index in batch.pending { batch.recordSaved(index, history: true) }
        try require(batch.saved.count == 5 && batch.pending.isEmpty && batch.failures.isEmpty,
                    "retry skipped work or duplicated an export")
        print("PASS partial batch, missing local history and retry without duplicates")
    }

    static func checkPhotoEdits() throws {
        var edit = RenderRecipe.initial
        edit.curve = .contrast
        edit.finish[.green].saturation = 0.32
        edit.finish.sharpness = 0.9
        edit.balance = WhiteBalance(kelvin: 7100, tint: 5)
        edit.framing = Framing(turns: 1, ratio: .portrait, zoom: 2)
        let data = try JSONEncoder().encode(edit)
        let decoded = try JSONDecoder().decode(RenderRecipe.self, from: data)
        try require(decoded == edit.unframed, "saved recipe lost color or leaked the current crop")
        var legacy = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        legacy["finish"] = nil
        let v6 = try JSONDecoder().decode(RenderRecipe.self, from: JSONSerialization.data(withJSONObject: legacy))
        try require(v6.finish == PrintFinish() && v6.curve == edit.curve && v6.balance == edit.balance,
                    "0.6 color recipe migration")
        legacy["balance"] = nil
        legacy["curve"] = nil
        let old = try JSONDecoder().decode(RenderRecipe.self, from: JSONSerialization.data(withJSONObject: legacy))
        try require(old == .initial, "0.5 recipe migration")
        let identity = ToneCurve().samples(count: 65536)
        try require(identity.enumerated().allSatisfy { abs($0.element - Double($0.offset)/65535) < 1e-12 },
                    "neutral curve is not linear")
        for preset in [ToneCurve.contrast, .soft, .fade] {
            let samples = preset.samples(count: 1025)
            try require(zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 }, "curve overshoot")
            for (i, key) in ToneCurve.controls.enumerated() {
                try require(abs(samples[i*256] - preset[keyPath:key]) < 0.000001, "curve missed a control")
            }
        }
        var history = EditHistory(.initial)
        history.commit(edit)
        try require(history.undo() == .initial && history.redo() == edit, "crop and color history")

        let fixture = RenderedFrame(pixels: Data((1...6).flatMap { [UInt8($0 * 30), 0, 0, 255] }),
                                    width: 3, height: 2, negativeWasCached: false, depth: 8)
        let original = try fixture.image()
        let expected = [[1,2,3,4,5,6], [4,1,5,2,6,3], [6,5,4,3,2,1], [3,6,2,5,1,4]]
        for turn in 0...3 {
            let rotated = try ExportOptions().compose(original, framing: Framing(turns: turn))
            let raw = rotated.dataProvider!.data! as Data
            let order = (0..<6).map { Int(raw[($0 / rotated.width) * rotated.bytesPerRow + ($0 % rotated.width) * 4]) / 30 }
            try require(order == expected[turn], "incorrect quarter turn \(turn) \(order)")
            let size = CGSize(width: 960, height: 640)
            for ratio in CropRatio.allCases {
                var frame = Framing(turns: turn, ratio: ratio, zoom: 1.8, centerX: -0.2, centerY: 1.4)
                frame.constrain(in: frame.rotated(size))
                let rect = frame.sourceRect(size)
                try require(CGRect(origin: .zero, size: size).contains(rect), "crop outside source")
                if let aspect = ratio.value {
                    let out = frame.rotated(rect.size)
                    try require(abs(out.width - out.height * aspect) < 1.5, "incorrect crop ratio")
                }
            }
        }
        let small = CGSize(width: 320, height: 240)
        try require(ExportOptions(longEdge: 1600).dimensions(small) == small, "unexpected upscale")
        print("PASS 0.5 migration, color recipe round trip, curve, all crop ratios and rotation direction")
    }

    static func checkOutput(_ url: URL, engine: FilmEngine) async throws {
        func average(_ frame: RenderedFrame) -> [Double] {
            var rgb = [0.0,0.0,0.0]
            for i in stride(from: 0, to: frame.pixels.count, by: 64) {
                for c in 0...2 { rgb[c] += Double(frame.pixels[i+c]) }
            }
            return rgb.map { $0 / Double(frame.pixels.count / 64) }
        }
        var edit = RenderRecipe.initial
        edit.settings.grainActive = false
        let neutral = try await engine.render(url: url, recipe: edit)
        edit.curve = .fade
        let curved = try await engine.render(url: url, recipe: edit)
        try require(curved.negativeWasCached && curved.pixels != neutral.pixels, "curve output/cache")
        edit.curve = ToneCurve()
        edit.balance.kelvin = 4000
        let cool = try await engine.render(url: url, recipe: edit)
        edit.balance.kelvin = 8200
        let warm = try await engine.render(url: url, recipe: edit)
        let a = average(cool), b = average(warm)
        try require(!warm.negativeWasCached && !cool.negativeWasCached && a[0]-a[2] < b[0]-b[2],
                    "color temperature direction or cache")
        edit.balance = WhiteBalance(tint: -70)
        let green = average(try await engine.render(url: url, recipe: edit))
        edit.balance.tint = 70
        let magenta = average(try await engine.render(url: url, recipe: edit))
        try require(green[0]+green[2]-2*green[1] < magenta[0]+magenta[2]-2*magenta[1],
                    "green/magenta tint reversed")
        edit.curve = .contrast
        edit.finish[.blue].saturation = -0.35
        edit.finish.sharpness = 0.75
        edit.finish.vignette = -0.6
        edit.framing = Framing(turns: 1, ratio: .portrait, zoom: 1.25)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ExportFormat.allCases {
            let dest = folder.appendingPathComponent("test." + format.fileExtension)
            let options = ExportOptions(format: format, quality: 88, longEdge: 400)
            try await engine.export(url: url, recipe: edit, options: options, to: dest)
            let source = CGImageSourceCreateWithURL(dest as CFURL, nil)!
            let out = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            try require(out.colorSpace?.name == CGColorSpace.displayP3 && out.width == 320 && out.height == 400,
                        "wrong output dimensions or color profile \(format) \(out.width)x\(out.height)")
            try require(out.bitsPerComponent == (format == .png ? 16 : 8),
                        "wrong export depth \(out.bitsPerComponent)")
            if format == .png {
                let bytes = out.dataProvider!.data! as Data
                let fine = stride(from: 0, to: bytes.count-1, by: 8).contains { bytes[$0] != bytes[$0+1] }
                try require(fine, "PNG had only expanded 8-bit values")
            }
        }
        print("PASS pre-film white balance, cached curve, resized rotated Display P3 JPEG and 16-bit PNG")
    }

    static func checkDraft(_ source: URL) async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        let draft = DraftStore(folder: folder)
        var edit = RenderRecipe.initial
        edit.finish[.red].hue = 12
        edit.finish.vignette = -1.2
        edit.framing = Framing(turns: 1, ratio: .square, zoom: 1.8, centerX: 0.55, centerY: 0.45)
        try await draft.save(source: source, recipe: edit)
        let restart = DraftStore(folder: folder)
        guard let saved = try await restart.load() else { throw RenderError.message("draft missing after restart") }
        try require(saved.recipe == edit && fm.contentsEqual(atPath: saved.source.path, andPath: source.path),
                    "draft image or color/framing mismatch")
        edit.finish.sharpness = 1.1
        try await draft.save(source: source, recipe: edit)
        let edited = try await restart.load()
        try require(edited?.source == saved.source && edited?.recipe == edit, "edited draft copied original again")
        var failed = false
        do {
            try await draft.save(source: folder.appendingPathComponent("missing.jpg"), recipe: .initial)
        } catch { failed = true }
        let prior = try await restart.load()
        try require(failed && prior?.recipe == edit, "failed switch replaced the working draft")
        let next = source.deletingLastPathComponent().appendingPathComponent("night.jpg")
        try await draft.save(source: next, recipe: .initial)
        let switched = try await restart.load()
        try require(switched?.recipe == .initial && !fm.fileExists(atPath: saved.source.path),
                    "previous input not retired after successful import")
        try await draft.discard()
        let empty = try await restart.load()
        try require(empty == nil && fm.fileExists(atPath: source.path), "discard touched original")
        print("PASS draft persistence, edit-only saves, failed and successful replacement, discard")
    }

    static func checkFinish(_ bundle: URL) async throws {
        let device = MTLCreateSystemDefaultDevice()!
        let pass = try FinishPass(device: device, bundle: bundle)
        let w = 64, h = 32
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Unorm,
                                                                 width: w, height: h, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        let texture = device.makeTexture(descriptor: descriptor)!
        let red = SIMD4<UInt16>(65535,0,0,65535)
        let blue = SIMD4<UInt16>(0,0,65535,65535)
        let gray = SIMD4<UInt16>(32768,32768,32768,65535)
        func load(_ values: [SIMD4<UInt16>]) {
            values.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0,
                                withBytes: $0.baseAddress!, bytesPerRow: w * 8)
            }
        }
        var edit = RenderRecipe.initial
        func render(_ highDepth: Bool = false) throws -> RenderedFrame {
            try pass.process(texture, recipe: edit, highDepth: highDepth, curve: nil, cached: false)
        }
        load((0..<w*h).map { ($0 % w) < 16 ? red : (($0 % w) < 48 ? blue : gray) })
        edit.finish[.red].hue = 30
        let shifted = try render()
        try require(shifted.pixels[0] == 255 && (127...128).contains(shifted.pixels[1]) &&
                    shifted.pixels[32*4+2] == 255 && shifted.pixels[32*4] == 0 &&
                    shifted.pixels[52*4] == shifted.pixels[52*4+1], "hue leaked to blue or neutral pixels")
        let histogram = await Histogram.measure(try shifted.image(), framing: Framing(ratio: .square))
        try require(histogram?.count == 1024 && histogram?.blue[255] == 1024 && histogram?.red[0] == 1024,
                    "histogram does not match the crop")
        edit.finish[.red] = ColorMix(saturation: -1)
        let desaturated = try render()
        try require(desaturated.pixels[0] == desaturated.pixels[1] && desaturated.pixels[0] == desaturated.pixels[2],
                    "desaturating red did not produce gray")
        edit.finish[.red] = ColorMix(lightness: 0.5)
        let lighter = try render()
        try require(lighter.pixels[1] > 0 && lighter.pixels[2] > 0, "HSL lightness ineffective")
        edit.finish.resetMix()
        try require(!edit.finish.active, "reset mix did not bypass finish")
        load(Array(repeating: gray, count: w*h))
        edit.finish.vignette = -1
        edit.framing = Framing(ratio: .square, centerX: 0.25)
        let vignette = try render()
        let center = (w * 16 + 16) * 4
        try require(vignette.pixels[center] == 128 && vignette.pixels[0] < 85 &&
                    vignette.pixels[center+32*4] < 85, "vignette did not follow crop center")
        edit.finish.vignette = 0
        edit.finish.sharpness = 1.5
        load((0..<w*h).map { ($0 % w) < 32 ? gray : SIMD4<UInt16>(49000,49000,49000,65535) })
        let detail = try render()
        let deep = try render(true)
        try require(detail.pixels[31*4] < detail.pixels[0] && detail.pixels[32*4] > detail.pixels[60*4],
                    "sharpening did not increase edge contrast")
        try require(deep.depth == 16 && detail.pixels.indices.allSatisfy { detail.pixels[$0] == deep.pixels[$0*2+1] },
                    "8-bit and 16-bit finish paths diverged")
        print("PASS HSL isolation and neutral pixels, cropped histogram, vignette center, sharpening and output depth")
    }

    static func main() async throws {
        try checkEditHistory()
        try checkLibrary()
        try checkBatch()
        try checkPhotoEdits()
        let bundle = URL(fileURLWithPath: CommandLine.arguments[1])
        let references = URL(fileURLWithPath: CommandLine.arguments[2])
        let url = references.appendingPathComponent("landscape.jpg")
        try await checkDraft(url)
        try await checkFinish(bundle)
        try await checkMasks(bundle, source: url)
        let catalog = try JSONDecoder().decode(StockCatalog.self, from: Data(contentsOf:
            bundle.appendingPathComponent("stock-catalog.json")))
        try await checkLUTs(bundle, catalog: catalog, source: url)
        let grades = try JSONDecoder().decode(PaperGrades.self, from: Data(contentsOf:
            bundle.appendingPathComponent("paper_grades.json")))
        let engine = FilmEngine(bundle: bundle, previewLongEdge: 800)
        let color = RenderRecipe(film: "kodak_portra_400", paper: "kodak_portra_endura",
                                 scanFilm: false, settings: RenderSettings())
        var bw = RenderRecipe(film: "kodak_tri_x_400", paper: "ilford_multigrade_iv_rc",
                              scanFilm: false, settings: RenderSettings())
        bw.settings.printExposure = 0.05
        for key in ["00", "0", "1", "2", "3", "4", "5"] {
            bw.settings.paperGrade = key
            let grade = grades.grades[key]!
            let result = try await engine.render(url: url, recipe: bw)
            try require(result.negativeWasCached == (key != "00"), "grade cache \(key)")
            let resolved = try await params(engine)
            try require(resolved["m_filter_neutral"]?.doubleValue == grade.m_filter_neutral &&
                        resolved["y_filter_neutral"]?.doubleValue == grade.y_filter_neutral,
                        "overwritten filters for grade \(key)")
            let exposure = resolved["print_exposure"]!.doubleValue
            try require((0.05...20).contains(exposure), "out-of-bounds exposure \(key)")
        }
        let hp5 = RenderRecipe(film: "ilford_hp5_plus_400", paper: bw.paper,
                               scanFilm: false, settings: bw.settings)
        _ = try await engine.render(url: url, recipe: hp5)
        let changed = try await params(engine)
        try require(changed["m_filter_neutral"]!.doubleValue == grades.grades["5"]!.m_filter_neutral,
                    "grade lost after switching black-and-white film")
        print("PASS 7 grades, minimum exposures and black-and-white stock changes")

        var recipe = color
        let first = try await engine.render(url: url, recipe: recipe)
        let comparison = try await engine.initialImages(url: url, recipe: recipe)
        try require(comparison.inputSize == CGSize(width: 960, height: 640) &&
                    comparison.edited.width == first.width &&
                    comparison.edited.width == comparison.original.width &&
                    comparison.edited.height == comparison.original.height &&
                    comparison.original.colorSpace?.name == CGColorSpace.displayP3,
                    "original and preview must have the same oriented size and P3 color space")
        print("PASS aligned original and edited previews")
        let restored = try await params(engine)
        try require(!first.negativeWasCached && restored["grain_sublayers_active"]!.boolValue,
                    "color settings not restored")
        try require(first.width == 800 && first.pixels.count == first.width * first.height * 4,
                    "wrong preview size")
        var timings = [Double]()
        for i in 1...9 {
            recipe.settings.printExposure = 1 + Double(i) * 0.05
            let start = DispatchTime.now().uptimeNanoseconds
            let next = try await engine.render(url: url, recipe: recipe)
            timings.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            try require(next.negativeWasCached && next.pixels != first.pixels, "print delta \(i)")
        }
        print("PASS 9 cached print edits, median \(String(format: "%.1f", timings.sorted()[4])) ms at 800 px")
        recipe.settings.exposure = 1
        let exposed = try await engine.render(url: url, recipe: recipe)
        try require(!exposed.negativeWasCached, "film edit kept the wrong negative")
        recipe.settings.latitudeActive = true
        recipe.settings.highlightRoom = 1
        recipe.settings.shadowRoom = 1
        recipe.settings.highlightKnee = -4
        recipe.settings.shadowKnee = 4
        _ = try await engine.render(url: url, recipe: recipe)
        let knees = try await params(engine)
        try require(knees["scene_latitude_shadow_knee"]!.doubleValue <
                    knees["scene_latitude_highlight_knee"]!.doubleValue, "latitude knees crossed")
        print("PASS negative invalidation and latitude constraints")

        let output = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: output) }
        try await engine.export(url: url, recipe: recipe, options: ExportOptions(), to: output)
        let jpeg = CGImageSourceCreateWithURL(output as CFURL, nil)!
        let image = CGImageSourceCreateImageAtIndex(jpeg, 0, nil)!
        try require(image.width == 960 && image.height == 640, "incorrect full dimensions")
        try require(image.colorSpace?.name == CGColorSpace.displayP3, "JPEG lost Display P3")
        let after = try await engine.render(url: url, recipe: recipe)
        try require(after.negativeWasCached, "export discarded the live negative")
        let full = try await engine.render(url: url, recipe: recipe, tier: .full)
        try require(!full.negativeWasCached, "export retained the full-size negative")
        let other = try await engine.render(url: references.appendingPathComponent("night.jpg"), recipe: recipe)
        try require(!other.negativeWasCached && other.pixels != after.pixels, "old photo reused")
        await engine.releaseResources()
        let reloaded = try await engine.render(url: url, recipe: color)
        try require(!reloaded.negativeWasCached, "could not resume after memory pressure")
        print("PASS full Display P3 JPEG, export cleanup, photo switch and memory recovery")

        try require(catalog.films.count == 25 && catalog.papers.count == 9, "incomplete stock catalog")
        let mini = FilmEngine(bundle: bundle, maxEdge: 320, previewLongEdge: 800)
        let a = try await mini.render(url: url, recipe: color)
        let b = try await mini.render(url: references.appendingPathComponent("night.jpg"), recipe: color)
        try require(a.width == 320 && b.pixels != a.pixels, "thumbnail source did not change")
        let alternative = catalog.papers.first { $0.id == "kodak_ultra_endura" }!
        let custom = color.selecting(alternative, isFilm: false)
        let currentFilm = catalog.films.first { $0.id == custom.film }!
        try require(custom.selecting(currentFilm, isFilm: true) == custom && catalog.supports(custom),
                    "current film reset the selected paper")
        for film in catalog.films {
            let edit = color.selecting(film, isFilm: true, grades: grades)
            try require(catalog.supports(edit) && (film.positive || edit.paper == film.targetPrint),
                        "bad thumbnail pairing \(film.id)")
            let thumbnail = try await mini.render(url: url, recipe: edit)
            try require(thumbnail.width == 320, "oversized thumbnail \(film.id)")
            if film.id == "kodak_tri_x_400" {
                try require(thumbnail.pixels != a.pixels, "film thumbnail unchanged")
            }
            let live = try await engine.render(url: url, recipe: edit)
            let full = try await engine.render(url: url, recipe: edit, tier: .full)
            try require(live.width == 800 && full.width == 960, "wrong size for \(film.id)")
        }
        print("PASS thumbnail, live and full rendering for all \(catalog.films.count) films")
        try await checkOutput(url, engine: engine)
        try await checkPrints(url, engine: engine)
        var adjusted = RenderRecipe.initial
        adjusted.finish[.orange].hue = 32
        adjusted.finish.vignette = -1
        adjusted.finish.sharpness = 1
        let enhanced = try await engine.render(url: url, recipe: adjusted)
        try require(enhanced.pixels.count == enhanced.width * enhanced.height * 4, "invalid finish")
        print("PASS Metal finish")
    }
}
