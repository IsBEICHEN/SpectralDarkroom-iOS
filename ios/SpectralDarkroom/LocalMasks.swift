import Foundation
import CoreGraphics

enum MaskTool: String, CaseIterable, Codable, Sendable {
    case linear, radial, brush

    var title: String {
        switch self {
        case .linear: "线性渐变"
        case .radial: "径向渐变"
        case .brush: "画笔"
        }
    }
}

// All geometry lives on the oriented input, before any user rotation or crop.
// Only the viewport maps these coordinates to the cropped, zoomed screen.
struct MaskPoint: Hashable, Codable, Sendable {
    var x: Double
    var y: Double

    func pixels(_ size: CGSize) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
    var valid: Bool { (0...1).contains(x) && (0...1).contains(y) }
}

struct MaskSpace: Equatable, Sendable {
    let source: CGSize
    let frame: Framing
    var crop: CGRect { frame.sourceRect(source) }
    var displayed: CGSize { frame.rotated(crop.size) }

    func sourcePoint(_ location: CGPoint, in view: CGSize) -> MaskPoint {
        let u = min(1, max(0, location.x / max(1, view.width)))
        let v = min(1, max(0, location.y / max(1, view.height)))
        let xy: (Double, Double) = switch frame.turns {
        case 1: (v, 1-u)
        case 2: (1-u, 1-v)
        case 3: (1-v, u)
        default: (u, v)
        }
        let rect = crop
        return MaskPoint(x: (rect.minX + xy.0 * rect.width) / source.width,
                         y: (rect.minY + xy.1 * rect.height) / source.height)
    }

    func displayPoint(_ point: MaskPoint, in view: CGSize) -> CGPoint {
        let rect = crop
        let u = (point.x * source.width - rect.minX) / rect.width
        let v = (point.y * source.height - rect.minY) / rect.height
        let xy: (Double, Double) = switch frame.turns {
        case 1: (1-v, u)
        case 2: (1-u, 1-v)
        case 3: (v, 1-u)
        default: (u, v)
        }
        return CGPoint(x: xy.0 * view.width, y: xy.1 * view.height)
    }

    func initial(_ tool: MaskTool) -> LocalMask {
        let view = displayed
        let a = CGPoint(x: view.width / 2, y: view.height * (tool == .linear ? 0.26 : 0.5))
        let b = tool == .linear ? CGPoint(x: a.x, y: view.height * 0.74) :
            CGPoint(x: a.x + 0.32 * min(view.width, view.height), y: a.y)
        return LocalMask(start: sourcePoint(a, in: view), end: sourcePoint(b, in: view))
    }

    func brushRadius(_ fraction: Double) -> Double {
        fraction * min(crop.width, crop.height) / min(source.width, source.height)
    }
}

struct MaskStroke: Hashable, Codable, Sendable {
    var points: [MaskPoint]
    let radius: Double
    let erase: Bool
}

struct LocalMask: Hashable, Codable, Sendable {
    var start: MaskPoint
    var end: MaskPoint
    var strokes: [MaskStroke] = []
    var enabled = true
    var inverted = false
    var feather = 0.65
    var exposure = 0.5
    var warmth = 0.0
    var saturation = 0.0

    var active: Bool { enabled && (exposure != 0 || warmth != 0 || saturation != 0) }

    var valid: Bool {
        start.valid && end.valid && (0...1).contains(feather) && (-3...3).contains(exposure)
        && (-1...1).contains(warmth) && (-1...1).contains(saturation)
        && strokes.allSatisfy { $0.radius > 0 && $0.radius <= 1 && !$0.points.isEmpty &&
            $0.points.allSatisfy(\.valid) }
    }

    func parameters(size: CGSize) -> [SIMD4<Float>] {
        let a = start.pixels(size), b = end.pixels(size)
        return [SIMD4(Float(a.x), Float(a.y), Float(b.x), Float(b.y)),
                SIMD4(Float(exposure), Float(warmth), Float(saturation), active ? 1 : 0),
                SIMD4(Float(feather), inverted ? 1 : 0, 0, 0)]
    }
}

struct LocalMasks: Hashable, Codable, Sendable {
    private var linear: LocalMask?
    private var radial: LocalMask?
    private var brush: LocalMask?

    subscript(_ tool: MaskTool) -> LocalMask? {
        get {
            switch tool {
            case .linear: linear
            case .radial: radial
            case .brush: brush
            }
        }
        set {
            switch tool {
            case .linear: linear = newValue
            case .radial: radial = newValue
            case .brush: brush = newValue
            }
        }
    }

    var active: Bool { MaskTool.allCases.contains { self[$0]?.active == true } }
    var count: Int { MaskTool.allCases.filter { self[$0] != nil }.count }
    var valid: Bool { MaskTool.allCases.allSatisfy { self[$0]?.valid != false } }

    func parameters(size: CGSize) -> [SIMD4<Float>] {
        MaskTool.allCases.flatMap { self[$0]?.parameters(size: size) ?? [SIMD4<Float>](repeating: .zero, count: 3) }
    }
}

// Rasterize only brush segments' bounding boxes. Continuous round-ended
// segments avoid gaps between touch events. Overlap within a stroke never
// increases density, and an eraser only removes earlier paint.
struct BrushRaster: Equatable, Sendable {
    let strokes: [MaskStroke]
    let feather: Double
    let width: Int
    let height: Int

    // An in-progress stroke only appends points. Reuse the prior alpha plane
    // when its full drawing history is a prefix of this one. Erasing, undoing,
    // changing feather or resizing must never leave stale pixels behind.
    private func continuation(from previous: BrushRaster) -> (stroke: Int, point: Int)? {
        guard previous.width == width, previous.height == height, previous.feather == feather,
              let last = previous.strokes.last, !last.points.isEmpty, previous.strokes.count <= strokes.count else { return nil }
        let i = previous.strokes.count - 1
        guard previous.strokes.dropLast().elementsEqual(strokes.prefix(i)),
              strokes[i].radius == last.radius, strokes[i].erase == last.erase,
              strokes[i].points.starts(with: last.points) else { return nil }
        return (i, last.points.count)
    }

    func make(reusing previous: (key: BrushRaster, bytes: [UInt8])? = nil) throws -> [UInt8] {
        let offset = previous.flatMap { continuation(from: $0.key) }
        var result: [UInt8]
        if let previous, offset != nil {
            result = previous.bytes
        } else {
            result = [UInt8](repeating: 0, count: width * height)
        }
        let size = CGSize(width: width, height: height)
        for i in (offset?.stroke ?? 0)..<strokes.count {
            let stroke = strokes[i]
            guard !stroke.points.isEmpty else { continue }
            let first = offset?.stroke == i ? (offset?.point ?? 0) : 0
            var a = stroke.points[max(0, first - 1)].pixels(size)
            let radius = max(0.5, stroke.radius * Double(min(width, height)))
            let soft = max(0.5, radius * feather)
            for point in stroke.points.dropFirst(first) {
                try Task.checkCancellation()
                let b = point.pixels(size)
                let dx = b.x - a.x, dy = b.y - a.y
                let inv = 1 / max(0.000001, dx * dx + dy * dy)
                let x0 = max(0, Int(min(a.x, b.x) - radius))
                let y0 = max(0, Int(min(a.y, b.y) - radius))
                let x1 = min(width, Int(ceil(max(a.x, b.x) + radius)))
                let y1 = min(height, Int(ceil(max(a.y, b.y) + radius)))
                guard x0 < x1, y0 < y1 else { a = b; continue }
                for y in y0..<y1 {
                    let py = Double(y) + 0.5 - a.y
                    for x in x0..<x1 {
                        let px = Double(x) + 0.5 - a.x
                        let t = min(1, max(0, (px * dx + py * dy) * inv))
                        let u = px - dx * t, v = py - dy * t
                        let d2 = u * u + v * v
                        if d2 >= radius * radius { continue }
                        let f = min(1, (radius - sqrt(d2)) / soft)
                        let weight = UInt8((255 * f * f * (3 - 2 * f)).rounded())
                        let i = y * width + x
                        result[i] = stroke.erase ? min(result[i], 255 - weight) : max(result[i], weight)
                    }
                }
                a = b
            }
        }
        return result
    }
}

extension RenderRecipe {
    // Local selections are never transferred to a different image.
    var portable: Self {
        var copy = unframed
        copy.masks = LocalMasks()
        return copy
    }

    func forBatch(includeFraming: Bool) -> Self {
        var copy = portable
        if includeFraming { copy.framing = framing }
        return copy
    }
}
