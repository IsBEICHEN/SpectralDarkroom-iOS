import CoreGraphics
import Foundation
import ImageIO

extension EngineTests {
    static func checkPrints(_ source: URL, engine: FilmEngine) async throws {
        let fixture = try RenderedFrame(pixels: Data(repeating: 255, count: 320*240*4), width: 320,
                                        height: 240, negativeWasCached: false, depth: 8).image()
        let unchanged = try ExportOptions().compose(fixture, framing: Framing())
        try require(unchanged === fixture, "default export no longer bypasses compositing")
        for style in PrintBorder.allCases {
            for ratio in PrintRatio.allCases {
                for size in [CGSize(width: 901, height: 1600), CGSize(width: 1200, height: 801),
                             CGSize(width: 700, height: 700), CGSize(width: 4001, height: 500)] {
                    for margin in [0.035, 0.16] {
                        let design = PrintDesign(style: style, ratio: ratio, margin: margin)
                        let options = ExportOptions(longEdge: 960, design: design)
                        let canvas = options.dimensions(size)
                        let layout = design.layout(canvas, source: size)
                        let photo = layout.photo
                        try require(layout.canvas.contains(photo) && photo.width <= size.width && photo.height <= size.height,
                                    "photo outside paper or upscaled")
                        try require(max(canvas.width, canvas.height) == min(960, max(size.width, size.height)),
                                    "frame changed long edge")
                        try require(abs(canvas.width / canvas.height - design.aspectRatio(for: size)) < 0.01,
                                    "frame aspect ratio changed")
                        let scale = min(photo.width / size.width, photo.height / size.height)
                        try require(abs(scale - photo.width / size.width) <= 1 / min(size.width, size.height) &&
                                    abs(scale - photo.height / size.height) <= 1 / min(size.width, size.height),
                                    "photo stretched by frame")
                    }
                }
            }
        }
        print("PASS default bypass and 160 print layouts across paper ratios, orientations and margins")

        let invalid: [CFString: Any] = [kCGImagePropertyExifExposureTime: Double.nan,
            kCGImagePropertyExifFNumber: -1, kCGImagePropertyExifDateTimeOriginal: "2026:02:31",
            kCGImagePropertyExifISOSpeedRatings: [0], kCGImagePropertyExifFocalLength: 0]
        try require(PhotoMetadata.parse(exif: invalid, tiff: [:]) == PhotoMetadata(), "invalid EXIF values leaked")
        let info = PhotoMetadata.parse(exif: [kCGImagePropertyExifExposureTime: 0.6,
            kCGImagePropertyExifDateTimeOriginal: "2024:02:29 08:12:13", kCGImagePropertyExifFNumber: 2.8,
            kCGImagePropertyExifFocalLength: 35, kCGImagePropertyExifISOSpeedRatings: [400]],
            tiff: [kCGImagePropertyTIFFModel: " Camera\n01 ", kCGImagePropertyTIFFArtist: "Excluded"])
        try require(info.settings == "35 mm   ƒ/2.8   0.6 s   ISO 400" && info.camera == "Camera 01" &&
                    info.date == "2024.02.29", "EXIF formatting \(info)")
        var design = PrintDesign(text: " 晚风\n 暮色 ", date: true)
        try require(design.lines(info) == ["晚风 暮色", "2024.02.29"] && design.lines(PhotoMetadata()) == ["晚风 暮色"],
                    "unselected metadata or placeholder appeared")
        design.text = ""
        let absent = try ExportOptions(design: design).compose(fixture, framing: Framing())
        try require(absent === fixture, "missing metadata changed the picture")
        try require(PrintDesign.singleLine(String(repeating: "云", count: 72)).count == 64, "caption limit")
        print("PASS EXIF allowlist, field selection, empty and malformed metadata, Unicode caption normalization")

        func pixels(_ image: CGImage) -> Data { image.dataProvider!.data! as Data }
        func value(_ image: CGImage, _ x: Int, _ y: Int) -> UInt8 {
            pixels(image)[image.bytesPerRow * y + x * 4]
        }
        design = PrintDesign(style: .film, color: .black, ratio: .square)
        let film = try ExportOptions(design: design).compose(fixture, framing: Framing(turns: 1))
        let edge = (0..<film.height).map { value(film, 10, $0) }
        try require(edge.min()! < 35 && edge.max()! > 200 && value(film, 160, 160) == 255,
                    "film perforations missing or over photo")
        design = PrintDesign(style: .instant, color: .ivory, margin: 0.1)
        let plain = try ExportOptions(design: design).compose(fixture, framing: Framing())
        let frame = design.layout(CGSize(width: 320, height: 240), source: CGSize(width: 320, height: 240))
        let limit = Int(240 - frame.photo.minY)
        design.text = "暮色 · Field Notes"
        design.exposure = true
        let printed = try ExportOptions(design: design).compose(fixture, framing: Framing(), metadata: info)
        let unmarked = pixels(plain), marked = pixels(printed)
        let first = limit * printed.bytesPerRow
        try require(unmarked.prefix(first) == marked.prefix(first) && unmarked != marked,
                    "footer text absent or painted over photograph")
        design.opacity = 0
        try require(try pixels(ExportOptions(design: design).compose(fixture, framing: Framing(), metadata: info))
                    == unmarked, "zero opacity changed pixels")
        print("PASS film perforations, two-line paper footer, selected metadata and opacity")

        var flat = Data(repeating: 0, count: 320*240*4)
        for i in stride(from: 3, to: flat.count, by: 4) { flat[i] = 255 }
        let black = try RenderedFrame(pixels: flat, width: 320, height: 240, negativeWasCached: false, depth: 8).image()
        for position in MarkPosition.allCases {
            design = PrintDesign(text: "山海", position: position, fontScale: 0.075, inset: 0.08)
            let result = try ExportOptions(design: design).compose(black, framing: Framing())
            let bytes = pixels(result)
            var box = CGRect.null
            for y in 0..<result.height {
                for x in 0..<result.width where bytes[y*result.bytesPerRow+x*4] > 40 {
                    box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            try require(!box.isNull && CGRect(x: 18, y: 18, width: 284, height: 204).contains(box),
                        "caption missing or outside safety margin \(position) \(box)")
            switch position {
            case .left: try require(box.midX < 80 && box.midY > 180, "left")
            case .right: try require(box.midX > 240 && box.midY > 180, "right")
            case .top: try require(box.midX > 240 && box.midY < 60, "top")
            case .center: try require(abs(box.midX-160) < 3 && abs(box.midY-120) < 3, "center")
            case .footer: try require(abs(box.midX-160) < 3 && box.midY > 180, "bottom")
            }
        }
        print("PASS Chinese watermark placement and safe margins at five positions without a frame")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = CGImageSourceCreateWithURL(source as CFURL, nil)!
        let image = CGImageSourceCreateImageAtIndex(original, 0, nil)!
        var recipe = RenderRecipe.initial
        recipe.framing = Framing(turns: 1, ratio: .portrait, zoom: 1.1)
        recipe.settings.grainActive = false
        recipe.settings.glareActive = false
        design = PrintDesign(style: .instant, ratio: .square, text: "春日", camera: true, date: true, exposure: true)
        let options = ExportOptions(format: .png, longEdge: 480, design: design)
        var footers = Set<Data>()
        for index in 0..<3 {
            let input = folder.appendingPathComponent("item\(index).jpg")
            let output = folder.appendingPathComponent("item\(index).png")
            let dest = CGImageDestinationCreateWithURL(input as CFURL, "public.jpeg" as CFString, 1, nil)!
            let exif: [CFString: Any] = [kCGImagePropertyExifFNumber: 2.8, kCGImagePropertyExifExposureTime: 0.004,
                kCGImagePropertyExifISOSpeedRatings: [100*(index+1)], kCGImagePropertyExifFocalLength: 35]
            let properties: [CFString: Any] = [kCGImagePropertyExifDictionary: exif,
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Studio \(index)"]]
            CGImageDestinationAddImage(dest, image, index == 2 ? nil : properties as CFDictionary)
            try require(CGImageDestinationFinalize(dest), "EXIF fixture write failed")
            let metadata = PhotoMetadata.read(input)
            try require(index == 2 ? metadata == PhotoMetadata() :
                metadata.settings.contains("1/250 s   ISO \(100*(index+1))") && metadata.camera == "Studio \(index)",
                "wrong metadata for batch item \(index) \(metadata)")
            try await engine.export(url: input, recipe: recipe, options: options, to: output)
            let saved = CGImageSourceCreateWithURL(output as CFURL, nil)!
            let png = CGImageSourceCreateImageAtIndex(saved, 0, nil)!
            try require(png.width == 480 && png.height == 480 && png.bitsPerComponent == 16 &&
                        png.colorSpace?.name == CGColorSpace.displayP3, "framed PNG lost depth, size or P3")
            let bytes = pixels(png)
            let offset = png.bytesPerRow * 406
            footers.insert(bytes.suffix(from: offset))
            try require(stride(from: png.bytesPerRow*100, to: png.bytesPerRow*300, by: 8)
                .contains { bytes[$0] != bytes[$0+1] }, "print lost 16-bit precision")
            try require(PhotoMetadata.read(output) == PhotoMetadata(), "source metadata copied to output")
        }
        try require(footers.count == 3, "metadata reused across batch")
        let jpgURL = folder.appendingPathComponent("framed.jpg")
        try await engine.export(url: source, recipe: recipe,
                                options: ExportOptions(format: .jpeg, longEdge: 480, design: design), to: jpgURL)
        let jpg = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(jpgURL as CFURL, nil)!, 0, nil)!
        try require(jpg.width == 480 && jpg.height == 480 && jpg.bitsPerComponent == 8 &&
                    jpg.colorSpace?.name == CGColorSpace.displayP3, "framed JPEG mismatch")
        print("PASS per-file batch metadata, missing EXIF, rotated crop, framed P3 JPEG and 16-bit PNG")
    }
}
