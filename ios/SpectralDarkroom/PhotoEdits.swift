import CoreGraphics
import Foundation
import UniformTypeIdentifiers

struct WhiteBalance: Codable, Hashable, Sendable {
    var kelvin = 6500.0
    var tint = 0.0
}

struct ToneCurve: Codable, Hashable, Sendable {
    var black = 0.0
    var shadows = 0.25
    var midtones = 0.5
    var highlights = 0.75
    var white = 1.0

    static let contrast = Self(shadows: 0.18, highlights: 0.82)
    static let soft = Self(shadows: 0.31, highlights: 0.69)
    static let fade = Self(black: 0.11, shadows: 0.29, midtones: 0.54, highlights: 0.76, white: 0.94)

    static let controls: [WritableKeyPath<Self, Double>] = [\.black, \.shadows, \.midtones, \.highlights, \.white]

    // Equally spaced cubic Hermite segments. Limit slopes at extrema so
    // dragging a point cannot introduce a bright or dark halo in the curve.
    func samples(count: Int) -> [Double] {
        let values = Self.controls.map { min(1, max(0, self[keyPath: $0])) }
        let delta = (0..<4).map { values[$0 + 1] - values[$0] }
        var slopes = [delta[0]]
        for i in 1...3 {
            let a = delta[i-1], b = delta[i]
            slopes.append(a * b > 0 ? 2 * a * b / (a + b) : 0)
        }
        slopes.append(delta[3])
        return (0..<count).map { index in
            let x = Double(index) * 4 / Double(count - 1)
            let i = min(Int(x), 3)
            let t = x - Double(i)
            let mix = t * t * (3 - 2 * t)
            let base = values[i] + delta[i] * mix
            let tangent = (1 - t) * slopes[i] - t * slopes[i+1]
            return min(1, max(0, base + t * (1 - t) * tangent))
        }
    }
}

enum CropRatio: String, CaseIterable, Sendable, Codable {
    case original = "原比例", square = "1:1", portrait = "4:5", print = "3:2"
    case classic = "4:3", wide = "16:9", story = "9:16"
    var value: Double? {
        switch self {
        case .original: nil
        case .square: 1
        case .portrait: 4.0 / 5
        case .print: 3.0 / 2
        case .classic: 4.0 / 3
        case .wide: 16.0 / 9
        case .story: 9.0 / 16
        }
    }
}

// Work in normalized, top-left coordinates on the rotated photo. The crop
// editor, comparison, film cards and export all use this same rectangle.
struct Framing: Hashable, Sendable, Codable {
    var turns = 0
    var ratio = CropRatio.original
    var zoom = 1.0
    var centerX = 0.5
    var centerY = 0.5

    mutating func rotate(clockwise: Bool) {
        (centerX, centerY) = clockwise ? (1 - centerY, centerX) : (centerY, 1 - centerX)
        turns = (turns + (clockwise ? 1 : 3)) % 4
    }

    func rotated(_ size: CGSize) -> CGSize {
        turns.isMultiple(of: 2) ? size : CGSize(width: size.height, height: size.width)
    }

    func rect(in size: CGSize) -> CGRect {
        let aspect = ratio.value ?? size.width / size.height
        let w = min(size.width, size.height * aspect) / zoom
        let h = min(size.height, size.width / aspect) / zoom
        let x = max(0, min(size.width - w, size.width * centerX - w / 2))
        let y = max(0, min(size.height - h, size.height * centerY - h / 2))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    mutating func constrain(in size: CGSize) {
        zoom = min(5, max(1, zoom))
        let frame = rect(in: size)
        centerX = frame.midX / size.width
        centerY = frame.midY / size.height
    }

    func sourceRect(_ size: CGSize) -> CGRect {
        let crop = rect(in: rotated(size))
        let r: CGRect
        switch turns {
        case 1: r = CGRect(x: crop.minY, y: size.height - crop.maxX, width: crop.height, height: crop.width)
        case 2: r = CGRect(x: size.width - crop.maxX, y: size.height - crop.maxY, width: crop.width, height: crop.height)
        case 3: r = CGRect(x: size.width - crop.maxY, y: crop.minX, width: crop.height, height: crop.width)
        default: r = crop
        }
        let w = max(1, r.width.rounded()), h = max(1, r.height.rounded())
        return CGRect(x: min(size.width - w, max(0, r.minX.rounded())),
                      y: min(size.height - h, max(0, r.minY.rounded())), width: w, height: h)
    }

    func crop(_ image: CGImage) -> CGImage? {
        if zoom == 1 && ratio == .original { return image }
        return image.cropping(to: sourceRect(CGSize(width: image.width, height: image.height)))
    }
}

enum ExportFormat: String, CaseIterable, Sendable {
    case jpeg = "JPEG", png = "PNG"
    var fileExtension: String { self == .jpeg ? "jpg" : "png" }
    var type: UTType { self == .jpeg ? .jpeg : .png }
}

struct ExportOptions: Hashable, Sendable {
    var format = ExportFormat.jpeg
    var quality = 95
    var longEdge = 0
    var design = PrintDesign()

    func dimensions(_ size: CGSize) -> CGSize {
        let limit = max(size.width, size.height)
        let edge = longEdge > 0 ? min(limit, CGFloat(longEdge)) : limit
        let aspect = design.aspectRatio(for: size)
        if design.style == .none || design.ratio == .original {
            guard edge < limit else { return size }
            let factor = edge / limit
            return CGSize(width: max(1, (size.width * factor).rounded()),
                          height: max(1, (size.height * factor).rounded()))
        }
        return CGSize(width: max(1, (edge * min(1, aspect)).rounded()),
                      height: max(1, (edge / max(1, aspect)).rounded()))
    }

    func compose(_ image: CGImage, framing: Framing, metadata: PhotoMetadata = PhotoMetadata()) throws -> CGImage {
        guard let cropped = framing.crop(image) else { throw RenderError.message("裁剪范围无效") }
        let source = CGSize(width: cropped.width, height: cropped.height)
        let rotated = framing.rotated(source)
        let size = dimensions(rotated)
        let lines = design.lines(metadata)
        if framing.turns == 0 && size == source && design.style == .none && lines.isEmpty { return cropped }
        guard let space = image.colorSpace,
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: image.bitsPerComponent, bytesPerRow: 0,
                                      space: space, bitmapInfo: image.bitmapInfo.rawValue) else {
            throw RenderError.message("无法创建导出画布")
        }
        let layout = design.layout(size, source: rotated)
        design.drawBorder(in: context, layout: layout)
        context.saveGState()
        context.interpolationQuality = layout.photo.size == rotated ? .none : .high
        context.translateBy(x: layout.photo.midX, y: layout.photo.midY)
        context.rotate(by: -.pi * Double(framing.turns) / 2)
        let target = framing.rotated(layout.photo.size)
        context.draw(cropped, in: CGRect(x: -target.width / 2, y: -target.height / 2,
                                         width: target.width, height: target.height))
        context.restoreGState()
        design.drawText(lines, in: context, layout: layout)
        guard let result = context.makeImage() else { throw RenderError.message("无法生成导出图像") }
        return result
    }
}
