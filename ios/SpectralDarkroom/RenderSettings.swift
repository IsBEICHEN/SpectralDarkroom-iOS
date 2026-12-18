import Foundation

struct RenderSettings: Sendable, Hashable, Codable {
    var exposure = 0.0
    var autoExposure = true
    var filmFormat = 35.0
    var lensBlur = 0.0
    var scannerBlur = 0.0
    var printExposure = 1.0
    var magenta = 0.0
    var yellow = 0.0
    var filterScale = 20.0
    var preflash = 0.0
    var grain = 1.0
    var grainActive = true
    var halation = 1.0
    var halationBoost = 0.0
    var scatter = 1.0
    var halationActive = true
    var dirCouplers = 1.0
    var dirActive = true
    var densityGamma = 1.0
    var glare = 1.0
    var glareActive = true
    var contrastMaskActive = false
    var contrastHighlights = 0.0
    var contrastShadows = 0.0
    var contrastCore = 1.0
    var contrastScale = 0.03
    var paperGrade = "2"
    var latitudeActive = false
    var highlightKnee = 2.0
    var highlightRoom = 0.0
    var shadowKnee = -2.0
    var shadowRoom = 0.0
    var latitudeRolloff = 2.0
    var antiHalationRemoved = false
    var scannerWhite = false
    var scannerBlack = false

    var wire: [String: AnyHashable] {
        [
            "exposure_compensation_ev": exposure,
            "auto_exposure": autoExposure,
            "film_format_mm": filmFormat,
            "lens_blur_um": lensBlur,
            "scanner_lens_blur": scannerBlur,
            "print_exposure": printExposure,
            "m_filter_shift": magenta,
            "y_filter_shift": yellow,
            "filter_shift_scale": filterScale,
            "preflash_exposure": preflash,
            "grain_active": grainActive,
            "grain_amount": grain,
            "halation_active": halationActive,
            "halation_amount": halation,
            "halation_boost_ev": halationBoost,
            "halation_scatter_amount": scatter,
            "dir_couplers_active": dirActive,
            "dir_couplers_amount": dirCouplers,
            "density_curve_gamma": densityGamma,
            "glare_active": glareActive,
            "glare_amount": glare,
            "contrast_mask_active": contrastMaskActive,
            "contrast_mask_highlights": contrastHighlights,
            "contrast_mask_shadows": contrastShadows,
            "contrast_mask_core": contrastCore,
            "contrast_mask_scale": contrastScale,
            "scene_latitude_active": latitudeActive,
            "scene_latitude_highlight_knee": highlightKnee,
            "scene_latitude_highlight_room": highlightRoom,
            "scene_latitude_shadow_knee": shadowKnee,
            "scene_latitude_shadow_room": shadowRoom,
            "scene_latitude_rolloff": latitudeRolloff,
            "antihalation_removed": antiHalationRemoved,
            "scanner_white_correction": scannerWhite,
            "scanner_black_correction": scannerBlack,
        ]
    }
}

struct PaperGrades: Decodable {
    struct Grade: Decodable {
        let m_filter_neutral: Double
        let y_filter_neutral: Double
        let print_exposure: Double
    }
    let grades: [String: Grade]

    static let bundled = load(from: Bundle.main.resourceURL ?? Bundle.main.bundleURL)

    static func load(from directory: URL) -> PaperGrades? {
        let url = directory.appendingPathComponent("paper_grades.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PaperGrades.self, from: data)
    }
}

// UI and renderer use the same limits, including when changing grades or
// restoring settings while an earlier frame is still being rendered.
extension RenderSettings {
    static let kneeGap = 0.1
    var highlightRange: ClosedRange<Double> { max(-4, shadowKnee + Self.kneeGap)...8 }
    var shadowRange: ClosedRange<Double> { -8...min(4, highlightKnee - Self.kneeGap) }

    func exposureRange(grade: PaperGrades.Grade?) -> ClosedRange<Double> {
        let multiplier = grade?.print_exposure ?? 1
        // Round up to the two decimal places displayed by the slider.
        let minimum = max(0.05, ceil(5 / multiplier) / 100)
        return minimum...4
    }

    mutating func constrain(grade: PaperGrades.Grade?) {
        printExposure = min(4, max(exposureRange(grade: grade).lowerBound, printExposure))
        shadowKnee = min(4, max(-8, shadowKnee))
        highlightKnee = min(8, max(highlightRange.lowerBound, highlightKnee))
    }
}

struct RenderRecipe: Sendable, Hashable, Codable {
    static let initial = RenderRecipe(film: "kodak_portra_400", paper: "kodak_portra_endura",
                                      scanFilm: false, settings: RenderSettings())
    var film: String
    var paper: String
    var scanFilm: Bool
    var settings: RenderSettings
    var balance = WhiteBalance()
    var curve = ToneCurve()
    var finish = PrintFinish()
    var lut: LUTSelection?
    var framing = Framing()
    var masks = LocalMasks()

    var unframed: Self {
        var copy = self
        copy.framing = Framing()
        return copy
    }

    // Saved recipes are portable between photos. Keep composition local
    // to the current edit and accept libraries written by version 0.5.
    enum CodingKeys: String, CodingKey { case film, paper, scanFilm, settings, balance, curve, finish, lut }

    var usesGrades: Bool { !scanFilm && paper == "ilford_multigrade_iv_rc" }

    func parameters(grades: PaperGrades?, previewLongEdge: Int) throws -> [String: AnyHashable] {
        let grade = usesGrades ? grades?.grades[settings.paperGrade] : nil
        if usesGrades && grade == nil { throw RenderError.message("无法读取黑白相纸等级") }
        var adjusted = settings
        adjusted.constrain(grade: grade)
        var fields = adjusted.wire
        fields["film_stock"] = film
        fields["print_stock"] = scanFilm ? "kodak_portra_endura" : paper
        fields["scan_film"] = scanFilm
        fields["input_color_space"] = "sRGB"
        fields["input_cctf_decoding"] = false
        fields["output_color_space"] = "Display P3"
        fields["preview_long_edge"] = previewLongEdge
        fields["grain_sublayers_active"] = !usesGrades
        if let grade {
            fields["c_filter_neutral"] = 0.0
            fields["m_filter_neutral"] = grade.m_filter_neutral
            fields["y_filter_neutral"] = grade.y_filter_neutral
            fields["print_exposure"] = max(0.05, adjusted.printExposure * grade.print_exposure)
        }
        return fields
    }
}

extension RenderRecipe {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        film = try fields.decode(String.self, forKey: .film)
        paper = try fields.decode(String.self, forKey: .paper)
        scanFilm = try fields.decode(Bool.self, forKey: .scanFilm)
        settings = try fields.decode(RenderSettings.self, forKey: .settings)
        balance = try fields.decodeIfPresent(WhiteBalance.self, forKey: .balance) ?? WhiteBalance()
        lut = try fields.decodeIfPresent(LUTSelection.self, forKey: .lut)
        finish = try fields.decodeIfPresent(PrintFinish.self, forKey: .finish) ?? PrintFinish()
        curve = try fields.decodeIfPresent(ToneCurve.self, forKey: .curve) ?? ToneCurve()
    }
}
