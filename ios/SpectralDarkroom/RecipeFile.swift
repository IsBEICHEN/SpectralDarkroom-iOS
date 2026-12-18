import Foundation

// Transfer only the recipe's portable fields. Device IDs, photos, file URLs,
// crops, undo history and the original LUT never enter this document.
struct RecipeFile: Codable, Sendable {
    let format: String
    let version: Int
    let name: String
    let recipe: RenderRecipe

    init(name: String, recipe: RenderRecipe) {
        format = "org.spectraldarkroom.recipe"
        version = 1
        self.name = name
        self.recipe = recipe.portable
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func read(_ url: URL, catalog: StockCatalog) throws -> Self {
        try decode(ImportFile.read(url, limit: 128 * 1024), catalog: catalog)
    }

    static func decode(_ data: Data, catalog: StockCatalog) throws -> Self {
        guard data.count <= 128 * 1024, let file = try? JSONDecoder().decode(Self.self, from: data),
              file.format == "org.spectraldarkroom.recipe" else {
            throw RenderError.message("请选择光谱暗房导出的 JSON 配方文件")
        }
        guard file.version == 1 else { throw RenderError.message("暂不支持这个配方版本，请检查应用更新") }
        guard catalog.supports(file.recipe), catalog.papers.contains(where: { $0.id == file.recipe.paper }) else {
            throw RenderError.message("当前版本不支持此配方的胶片或相纸组合")
        }
        guard file.recipe.validForImport else { throw RenderError.message("配方参数超出支持范围") }
        let clean = file.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 40 else { throw RenderError.message("配方名称应为 1 至 40 个字符") }
        return RecipeFile(name: clean, recipe: file.recipe)
    }
}

private extension RenderRecipe {
    // Files from another device must respect the same ranges as the editor.
    var validForImport: Bool {
        let s = settings
        let limits: [(Double, ClosedRange<Double>)] = [
            (s.exposure, -8...8), (s.filmFormat, 4...200), (s.lensBlur, 0...50), (s.scannerBlur, 0...20),
            (s.printExposure, 0.05...4), (s.magenta, -1...1), (s.yellow, -1...1), (s.filterScale, 1...60),
            (s.preflash, 0...1), (s.grain, 0...2), (s.halation, 0...4), (s.halationBoost, 0...8),
            (s.scatter, 0...1), (s.dirCouplers, 0...4), (s.densityGamma, 0.2...4), (s.glare, 0...30),
            (s.contrastHighlights, 0...3), (s.contrastShadows, 0...3), (s.contrastCore, 0...3),
            (s.contrastScale, 0.002...0.12), (s.highlightKnee, -4...8), (s.shadowKnee, -8...4),
            (s.highlightRoom, 0...8), (s.shadowRoom, 0...8), (s.latitudeRolloff, 1...4),
            (balance.kelvin, 2500...10000), (balance.tint, -100...100), (finish.vignette, -2...2),
            (finish.midpoint, 0...1), (finish.sharpness, 0...2), (finish.radius, 0.5...3)
        ]
        guard limits.allSatisfy({ $0.1.contains($0.0) }),
              s.highlightKnee - s.shadowKnee >= RenderSettings.kneeGap - 1e-9,
              ["00","0","1","2","3","4","5"].contains(s.paperGrade),
              ToneCurve.controls.allSatisfy({ (0...1).contains(curve[keyPath: $0]) }) else { return false }
        for band in HueBand.allCases {
            let mix = finish[band]
            guard (-45...45).contains(mix.hue), (-1...1).contains(mix.saturation),
                  (-1...1).contains(mix.lightness) else { return false }
        }
        if let lut {
            guard LUTSelection.validID(lut.id), (0...1).contains(lut.intensity),
                  !lut.name.isEmpty, lut.name.count <= 64, !lut.name.contains("/"),
                  lut.name.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        }
        return true
    }
}
