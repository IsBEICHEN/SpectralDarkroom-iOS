import CoreGraphics
import CoreText
import Foundation
import ImageIO

// Read an allowlist only. A batch never stores a previous file's values in its settings.
struct PhotoMetadata: Hashable, Sendable {
    var camera = ""
    var date = ""
    var settings = ""

    static func read(_ url: URL) -> Self {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return Self()
        }
        return parse(exif: properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:],
                     tiff: properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:])
    }

    static func parse(exif: [CFString: Any], tiff: [CFString: Any]) -> Self {
        var result = Self()
        if let model = tiff[kCGImagePropertyTIFFModel] as? String {
            result.camera = PrintDesign.singleLine(model, limit: 44)
        }
        if let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone(secondsFromGMT: 0)
            fmt.dateFormat = "yyyy:MM:dd"
            let day = String(original.prefix(10))
            if let parsed = fmt.date(from: day), fmt.string(from: parsed) == day {
                result.date = day.replacingOccurrences(of: ":", with: ".")
            }
        }
        func positive(_ key: CFString) -> Double? {
            guard let value = (exif[key] as? NSNumber)?.doubleValue, value.isFinite, value > 0,
                  value < 1e7 else { return nil }
            return value
        }
        func decimal(_ value: Double) -> String {
            value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never)
                .precision(.fractionLength(0...2)))
        }
        var parts = [String]()
        if let mm = positive(kCGImagePropertyExifFocalLength) { parts.append(decimal(mm) + " mm") }
        if let f = positive(kCGImagePropertyExifFNumber) { parts.append("ƒ/" + decimal(f)) }
        if let t = positive(kCGImagePropertyExifExposureTime), t >= 0.0000001 {
            let reciprocal = (1 / t).rounded()
            if t < 1, abs(reciprocal * t - 1) < 0.015 {
                parts.append("1/\(Int(reciprocal)) s")
            } else { parts.append(decimal(t) + " s") }
        }
        let speed = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first ??
            (exif[kCGImagePropertyExifISOSpeedRatings] as? NSNumber)
        if let iso = speed?.doubleValue, iso.isFinite, iso >= 1, iso < 1e8 { parts.append("ISO \(Int(iso))") }
        result.settings = parts.joined(separator: "   ")
        return result
    }
}

enum PrintBorder: String, CaseIterable, Sendable {
    case none = "无边框", paper = "留白", instant = "复古相纸", film = "胶片齿孔"
}

enum PrintColor: String, CaseIterable, Sendable {
    case white = "纯白", ivory = "象牙白", black = "炭黑", navy = "深海蓝"

    var dark: Bool { self == .black || self == .navy }
    var color: CGColor {
        let rgb: (CGFloat, CGFloat, CGFloat) = switch self {
        case .white: (1, 1, 1)
        case .ivory: (0.969, 0.937, 0.865)
        case .black: (0.061, 0.061, 0.063)
        case .navy: (0.061, 0.126, 0.172)
        }
        return CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
    }
}

enum PrintRatio: String, CaseIterable, Sendable {
    case original = "原比例", square = "1:1", portrait = "4:5", landscape = "3:2", wide = "16:9"
}

enum MarkPosition: String, CaseIterable, Sendable {
    case footer = "底边", left = "左下", right = "右下", top = "右上", center = "居中"
}

struct PrintLayout {
    let canvas: CGRect
    let photo: CGRect
    var unit: CGFloat { min(canvas.width, canvas.height) }
}

struct PrintDesign: Hashable, Sendable {
    var style = PrintBorder.none
    var color = PrintColor.ivory
    var ratio = PrintRatio.original
    var margin = 0.065
    var text = ""
    var camera = false
    var date = false
    var exposure = false
    var position = MarkPosition.footer
    var opacity = 0.95
    var fontScale = 0.04
    var inset = 0.04
    var needsMetadata: Bool { camera || date || exposure }
    var hasMark: Bool { !Self.singleLine(text).isEmpty || needsMetadata }
    var summary: String {
        if style == .none { return hasMark ? "仅水印" : "关闭" }
        return style.rawValue + (hasMark ? " · 水印" : "")
    }

    static func singleLine(_ raw: String, limit: Int = 64) -> String {
        let value = raw.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
        return String(value.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }

    func lines(_ info: PhotoMetadata) -> [String] {
        let caption = Self.singleLine(text)
        let details = [camera ? info.camera : "", date ? info.date : "", exposure ? info.settings : ""]
            .filter { !$0.isEmpty }.joined(separator: "   ·   ")
        return [caption, details].filter { !$0.isEmpty }
    }

    func aspectRatio(for source: CGSize) -> CGFloat {
        switch style == .none ? PrintRatio.original : ratio {
        case .original: source.width / source.height
        case .square: 1
        case .portrait: 4.0 / 5
        case .landscape: 3.0 / 2
        case .wide: 16.0 / 9
        }
    }

    // Core Graphics coordinates, with the paper caption below the image.
    func layout(_ size: CGSize, source: CGSize) -> PrintLayout {
        let bounds = CGRect(origin: .zero, size: size)
        guard style != .none else { return PrintLayout(canvas: bounds, photo: bounds) }
        let unit = min(size.width, size.height)
        let side = margin * unit
        let bottom = side + (style == .instant ? 0.115 * unit : 0)
        let box = CGRect(x: side, y: bottom, width: size.width - 2 * side, height: size.height - side - bottom)
        let scale = min(1, min(box.width / source.width, box.height / source.height))
        let width = max(1, (source.width * scale).rounded()), height = max(1, (source.height * scale).rounded())
        let photo = CGRect(x: ((size.width - width) / 2).rounded(), y: (box.midY - height / 2).rounded(),
                           width: width, height: height)
        return PrintLayout(canvas: bounds, photo: photo)
    }

    func drawBorder(in ctx: CGContext, layout: PrintLayout) {
        guard style != .none else { return }
        ctx.setFillColor(color.color)
        ctx.fill(layout.canvas)
        guard style == .film else { return }
        let side = min(layout.photo.minX, layout.unit * 0.075)
        let count = max(1, Int((layout.canvas.height / (layout.unit * 0.085)).rounded()))
        let step = layout.canvas.height / CGFloat(count)
        let w = side * 0.56, h = min(step * 0.58, w * 1.35)
        ctx.setFillColor(gray: color.dark ? 0.96 : 0.09, alpha: 0.93)
        for i in 0..<count {
            for x in [side / 2, layout.canvas.width - side / 2] {
                let r = CGRect(x: x - w / 2, y: step * (CGFloat(i) + 0.5) - h / 2, width: w, height: h)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: w * 0.2, cornerHeight: w * 0.2, transform: nil))
            }
        }
        ctx.fillPath()
    }

    func drawText(_ lines: [String], in ctx: CGContext, layout: PrintLayout) {
        guard !lines.isEmpty, opacity > 0 else { return }
        let footer = style != .none && position == .footer
        let safe = layout.unit * inset
        let area: CGRect
        if footer {
            let x = max(safe, style == .film ? layout.unit * 0.09 : 0)
            area = CGRect(x: x, y: 0, width: layout.canvas.width - 2*x, height: layout.photo.minY)
        } else {
            let padding = min(safe, min(layout.photo.width, layout.photo.height) * 0.15)
            area = layout.photo.insetBy(dx: padding, dy: padding)
        }
        guard area.width > 0, area.height > 0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: area)
        ctx.setAlpha(opacity)
        let light = !footer || color.dark
        if !footer {
            ctx.setShadow(offset: CGSize(width: 0, height: -layout.unit * 0.001),
                          blur: layout.unit * 0.004, color: CGColor(gray: 0, alpha: 0.88))
        }
        let ink = CGColor(gray: light ? 1 : 0.1, alpha: 1)
        let two = lines.count == 2
        let requested = layout.unit * fontScale
        let pointSize = min(requested, area.height / (two ? 2.6 : 1.55))
        let pitch = pointSize * 1.18
        let half = (pointSize + (two ? pitch : 0)) / 2
        let midY: CGFloat = switch position {
        case .top: area.maxY - half
        case .center: area.midY
        default: footer ? area.midY : area.minY + half
        }
        for (i, string) in lines.enumerated() {
            let secondary = i > 0
            let name = secondary ? "HelveticaNeue" : "AvenirNext-DemiBold"
            // Shape each line separately so fallback fonts (including Chinese) work.
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): CTFontCreateWithName(name as CFString, 100, nil),
                .init(kCTForegroundColorAttributeName as String): ink
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
            let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let scale = min(pointSize * (secondary ? 0.78 : 1) / 100,
                            (area.width * 0.98) / bounds.width, pointSize * 0.98 / bounds.height)
            let x: CGFloat = switch position {
            case .left: area.minX - bounds.minX * scale
            case .right, .top: area.maxX - bounds.maxX * scale
            default: area.midX - bounds.midX * scale
            }
            let y = midY + (two ? (secondary ? -0.5 : 0.5) * pitch : 0) - bounds.midY * scale
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.scaleBy(x: scale, y: scale)
            ctx.textMatrix = .identity
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }
}
