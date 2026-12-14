import CoreGraphics
import Foundation

struct Histogram: Sendable {
    var red = [Int](repeating: 0, count: 256)
    var green = [Int](repeating: 0, count: 256)
    var blue = [Int](repeating: 0, count: 256)
    var luma = [Int](repeating: 0, count: 256)
    var count: Int { luma.reduce(0, +) }

    // Only the editor's opaque, packed RGBA8 preview is accepted. Count exactly
    // the pixels inside the crop, regardless of zoom or the quarter-turn angle.
    static func measure(_ image: CGImage, framing: Framing) async -> Self? {
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              let data = image.dataProvider?.data, let raw = CFDataGetBytePtr(data),
              CFDataGetLength(data) >= image.bytesPerRow * image.height else { return nil }
        defer { withExtendedLifetime(data) {} }
        let region = framing.sourceRect(CGSize(width: image.width, height: image.height))
        var result = Self()
        for y in Int(region.minY)..<Int(region.maxY) {
            if y.isMultiple(of: 32) && Task.isCancelled { return nil }
            let row = raw.advanced(by: y * image.bytesPerRow)
            for x in Int(region.minX)..<Int(region.maxX) {
                let i = x * 4
                let r = Int(row[i]), g = Int(row[i+1]), b = Int(row[i+2])
                result.red[r] += 1
                result.green[g] += 1
                result.blue[b] += 1
                result.luma[(229 * r + 692 * g + 79 * b + 500) / 1000] += 1
            }
        }
        return result
    }
}
