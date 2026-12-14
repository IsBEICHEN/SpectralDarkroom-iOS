import ImageIO
import SwiftUI

// Bound decode work when a batch completes or a long history scrolls into view.
private actor ThumbnailReader {
    static let shared = ThumbnailReader()

    func read(_ url: URL) -> CGImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 480,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

struct ExportThumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Rectangle()
            .fill(.white.opacity(0.06))
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .task(id: url, priority: .utility) {
                let result = await ThumbnailReader.shared.read(url)
                if !Task.isCancelled { image = result }
            }
    }
}
