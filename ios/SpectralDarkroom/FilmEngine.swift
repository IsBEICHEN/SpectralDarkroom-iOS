import CoreGraphics
import CoreImage
import Metal
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct RenderedFrame: Sendable {
    let pixels: Data
    let width: Int
    let height: Int
    let negativeWasCached: Bool
    let depth: Int

    func image() throws -> CGImage {
        var bitmap = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        if depth == 16 { bitmap.insert(.byteOrder16Little) }
        guard let provider = CGDataProvider(data: pixels as CFData),
              let p3 = CGColorSpace(name: CGColorSpace.displayP3),
              let image = CGImage(
                width: width, height: height,
                bitsPerComponent: depth, bitsPerPixel: 4 * depth,
                bytesPerRow: width * (depth / 2), space: p3,
                bitmapInfo: bitmap,
                provider: provider, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent
              )
        else { throw RenderError.message("无法显示渲染结果") }
        return image
    }
}

enum RenderError: Error, LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case let .message(text) = self { return text }
        return nil
    }
}

enum RenderTier: String { case live, full }

// C pointers never leave the actor. A request updates an existing frame by
// delta, so print edits can use the engine's retained negative.
actor FilmEngine {
    private var engine: OpaquePointer?
    private var session: OpaquePointer?
    private var frameURL: URL?
    private var frameBalance = WhiteBalance()
    private var inputSize = CGSize.zero
    private var applied: [String: AnyHashable] = [:]
    private var context: CIContext?
    private var finishPass: FinishPass?
    private let lutStore: LUTStore
    private let resources: URL
    private let grades: PaperGrades?
    private let maxEdge: CGFloat
    private let previewLongEdge: Int

    init(bundle: URL = Bundle.main.resourceURL ?? Bundle.main.bundleURL,
         maxEdge: CGFloat = 4096, previewLongEdge: Int = 1600, lutStore: LUTStore = LUTStore()) {
        self.lutStore = lutStore
        resources = bundle.appendingPathComponent("engine")
        grades = PaperGrades.load(from: bundle)
        self.maxEdge = maxEdge
        self.previewLongEdge = previewLongEdge
    }

    deinit { spk_engine_destroy(engine) } // Also releases any remaining session.

    private func closeFrame() {
        if let session { spk_session_release(session) }
        session = nil
        frameURL = nil
        applied.removeAll()
    }

    func releaseResources() {
        closeFrame()
        context?.clearCaches()
        context = nil
        finishPass = nil
        spk_engine_destroy(engine)
        engine = nil
    }

    private func prepare(url: URL, recipe: RenderRecipe) throws -> OpaquePointer {
        let fields = try recipe.parameters(grades: grades, previewLongEdge: previewLongEdge)
        if let session, frameURL == url, frameBalance == recipe.balance {
            let newStock = fields["film_stock"] != applied["film_stock"]
                || fields["print_stock"] != applied["print_stock"]
            // A stock change reloads the database neutral pack, even if the
            // new film uses the same black-and-white paper and grade.
            let delta = fields.filter { key, value in
                applied[key] != value || (newStock && key.hasSuffix("_filter_neutral"))
            }
            if !delta.isEmpty {
                let json = try encode(delta)
                guard spk_set_params(session, json, nil) == SPK_OK else {
                    let error = failure("无法应用设置")
                    closeFrame() // A rejected pipeline rebuild may have applied part of the edit.
                    throw error
                }
                applied = fields
            }
            return session
        }

        closeFrame()
        if engine == nil {
            guard let created = spk_engine_create(resources.path, nil) else {
                throw failure("胶片引擎启动失败")
            }
            engine = created
        }
        try Task.checkCancellation()
        let opened = try openPhoto(url, balance: recipe.balance, json: encode(fields))
        frameBalance = recipe.balance
        frameURL = url
        session = opened
        applied = fields
        return opened
    }

    private func encode(_ fields: [String: AnyHashable]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: fields.mapValues(\.base))
        return String(decoding: data, as: UTF8.self)
    }

    func render(url: URL, recipe: RenderRecipe, tier: RenderTier = .live,
                highDepth: Bool = false) throws -> RenderedFrame {
        try Task.checkCancellation()
        let opened = try prepare(url: url, recipe: recipe)
        try Task.checkCancellation()
        defer { if tier == .full { spk_discard_full_cache(opened) } }
        var result = spk_result()
        guard spk_reprint(opened, tier.rawValue, &result) == SPK_OK else {
            throw failure("冲印失败")
        }
        defer { spk_result_free(&result) }
        try Task.checkCancellation()
        guard let source = result.rgba16, result.width > 0, result.height > 0 else {
            throw RenderError.message("引擎没有返回像素")
        }
        let w = Int(result.width), h = Int(result.height)
        let stride = Int(result.row_stride_px)
        // A shared 16-bit transfer table preserves precision through the curve.
        // Only the display and JPEG paths quantize to eight bits.
        let lut: [UInt16]? = recipe.curve == ToneCurve() ? nil :
            recipe.curve.samples(count: 65536).map { UInt16(($0 * 65535).rounded()) }
        if recipe.finish.active || recipe.lut?.active == true || recipe.masks.active {
            guard let handle = result.texture,
                  let texture = Unmanaged<AnyObject>.fromOpaque(handle).takeUnretainedValue() as? MTLTexture else {
                throw RenderError.message("无法读取调色纹理")
            }
            let pass = try finishPass ?? FinishPass(device: texture.device, bundle: resources.deletingLastPathComponent(), store: lutStore)
            finishPass = pass
            return try pass.process(texture, recipe: recipe, highDepth: highDepth,
                                    curve: lut, cached: result.negative_was_cached != 0)
        }
        var bytes = Data(count: w * h * (highDepth ? 8 : 4))
        try bytes.withUnsafeMutableBytes { raw in
            let packed = raw.baseAddress!
            for y in 0..<h {
                if y.isMultiple(of: 64) { try Task.checkCancellation() }
                let row = source.advanced(by: y * stride * 4)
                if highDepth {
                    let dst = packed.assumingMemoryBound(to: UInt16.self).advanced(by: y * w * 4)
                    for x in 0..<w {
                        let i = 4 * x
                        dst[i] = lut?[Int(row[i])] ?? row[i]
                        dst[i+1] = lut?[Int(row[i+1])] ?? row[i+1]
                        dst[i+2] = lut?[Int(row[i+2])] ?? row[i+2]
                        dst[i+3] = 65535
                    }
                } else {
                    let dst = packed.assumingMemoryBound(to: UInt8.self).advanced(by: y * w * 4)
                    for x in 0..<w {
                        let i = 4 * x
                        dst[i] = UInt8((lut?[Int(row[i])] ?? row[i]) >> 8)
                        dst[i+1] = UInt8((lut?[Int(row[i+1])] ?? row[i+1]) >> 8)
                        dst[i+2] = UInt8((lut?[Int(row[i+2])] ?? row[i+2]) >> 8)
                        dst[i+3] = 255
                    }
                }
            }
        }
        return RenderedFrame(pixels: bytes, width: w, height: h,
                             negativeWasCached: result.negative_was_cached != 0, depth: highDepth ? 16 : 8)
    }

    // Decode the unedited comparison once per import. Match the oriented
    // preview's exact pixel grid, including the rounded short edge.
    func initialImages(url: URL, recipe: RenderRecipe) throws -> (edited: CGImage, original: CGImage, inputSize: CGSize) {
        let frame = try render(url: url, recipe: recipe)
        let edited = try frame.image()
        guard let source = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
              let context, let p3 = CGColorSpace(name: CGColorSpace.displayP3) else {
            throw RenderError.message("无法生成原图预览")
        }
        let bounds = CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
        let normalized = source.transformed(by: CGAffineTransform(
            translationX: -source.extent.minX, y: -source.extent.minY))
        let scaled = normalized.transformed(by: CGAffineTransform(
            scaleX: bounds.width / normalized.extent.width, y: bounds.height / normalized.extent.height))
        guard let original = context.createCGImage(scaled, from: bounds, format: .RGBA8,
                                                   colorSpace: p3, deferred: false) else {
            throw RenderError.message("无法生成原图预览")
        }
        return (edited, original, inputSize)
    }

    func export(url: URL, recipe: RenderRecipe, options: ExportOptions, to target: URL,
                metadata: PhotoMetadata? = nil) throws {
        let frame = try render(url: url, recipe: recipe, tier: .full, highDepth: options.format == .png)
        try Task.checkCancellation()
        let metadata = options.design.needsMetadata ? (metadata ?? PhotoMetadata.read(url)) : PhotoMetadata()
        let picture = try options.compose(frame.image(), framing: recipe.framing, metadata: metadata)
        guard let destination = CGImageDestinationCreateWithURL(
            target as CFURL, options.format.type.identifier as CFString, 1, nil
        ) else { throw RenderError.message("无法创建 \(options.format.rawValue) 文件") }
        let properties: [CFString: Any] = options.format == .jpeg
            ? [kCGImageDestinationLossyCompressionQuality: Double(options.quality) / 100] : [:]
        try Task.checkCancellation()
        CGImageDestinationAddImage(destination, picture, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw RenderError.message("无法写入 \(options.format.rawValue) 文件")
        }
    }

    private func failure(_ prefix: String) -> RenderError {
        .message("\(prefix)：\(String(cString: spk_last_error(engine)))")
    }

    // spk_open copies its input. Keep the float bitmap local so a 12 MP
    // image does not leave a second 192 MiB allocation in the editor.
    private func openPhoto(_ url: URL, balance: WhiteBalance, json: String) throws -> OpaquePointer {
        guard var image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw RenderError.message("无法解码照片，请尝试 JPEG、HEIC 或系统支持的 RAW")
        }
        let longEdge = max(image.extent.width, image.extent.height)
        if longEdge > maxEdge {
            let scale = maxEdge / longEdge
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        if balance != WhiteBalance() {
            // Adapt the linear input before metering and film exposure, keeping
            // the original comparison and neutral black-and-white prints intact.
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: balance.kelvin, y: balance.tint),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }
        let bounds = image.extent.integral
        let w = Int(bounds.width), h = Int(bounds.height)
        guard w > 0, h > 0, let linear = CGColorSpace(name: CGColorSpace.linearSRGB) else {
            throw RenderError.message("照片尺寸或色彩空间无效")
        }
        var decoded = [Float](repeating: 0, count: w * h * 4)
        let ci = context ?? CIContext(options: [.workingColorSpace: linear, .outputColorSpace: linear,
                                               .cacheIntermediates: false])
        context = ci
        ci.render(image, toBitmap: &decoded, rowBytes: w * 4 * MemoryLayout<Float>.size,
                  bounds: bounds, format: .RGBAf, colorSpace: linear)
        try Task.checkCancellation()
        let opened = decoded.withUnsafeBufferPointer { buffer -> OpaquePointer? in
            var input = spk_image(data: buffer.baseAddress, width: UInt32(w),
                                  height: UInt32(h), channels: 4)
            return spk_open(engine, &input, json, nil)
        }
        guard let opened else { throw failure("无法打开照片") }
        inputSize = CGSize(width: w, height: h)
        return opened
    }

    #if ENGINE_TESTS
    func resolvedParameters() throws -> Data {
        var reply: UnsafeMutablePointer<CChar>?
        guard spk_get_params(session, &reply) == SPK_OK, let reply else { throw failure("读取参数失败") }
        defer { spk_string_free(reply) }
        return Data(String(cString: reply).utf8)
    }
    #endif
}
