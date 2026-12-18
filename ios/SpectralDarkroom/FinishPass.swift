import Foundation
import Metal

enum HueBand: Int, CaseIterable, Codable, Sendable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    var name: String { ["红", "橙", "黄", "绿", "青", "蓝", "紫", "洋红"][rawValue] }
    var degrees: Float { [0, 30, 60, 120, 180, 235, 275, 315][rawValue] }
}

struct ColorMix: Hashable, Codable, Sendable {
    var hue = 0.0
    var saturation = 0.0
    var lightness = 0.0
}

struct PrintFinish: Hashable, Codable, Sendable {
    private var changes: [HueBand: ColorMix] = [:]
    var vignette = 0.0
    var midpoint = 0.5
    var sharpness = 0.0
    var radius = 1.0

    subscript(_ band: HueBand) -> ColorMix {
        get { changes[band] ?? ColorMix() }
        set { changes[band] = newValue == ColorMix() ? nil : newValue }
    }

    var hasMix: Bool { !changes.isEmpty }
    var active: Bool { hasMix || vignette != 0 || sharpness != 0 }
    mutating func resetMix() { changes.removeAll() }
}

// The engine supplies an RGBA16 unorm texture. Finish directly on that device
// and retain the shared result buffer until the last CGImage releases it.
final class FinishPass {
    private let pipeline: MTLComputePipelineState
    private let queue: MTLCommandQueue

    private let store: LUTStore
    private var cube: (id: String, size: Int, buffer: MTLBuffer)?
    private var brushCache: (key: BrushRaster, bytes: [UInt8])?
    private var brushTexture: MTLBuffer?

    private func brushBuffer(_ mask: LocalMask?, width: Int, height: Int, preview: Bool) throws -> MTLBuffer? {
        guard let mask, mask.active, !mask.strokes.isEmpty else { return nil }
        let key = BrushRaster(strokes: mask.strokes, feather: mask.feather, width: width, height: height)
        if brushCache?.key == key { return brushTexture }
        let bytes = try key.make(reusing: brushCache)
        guard let buffer = pipeline.device.makeBuffer(bytes: bytes, length: bytes.count, options: .storageModeShared) else {
            throw RenderError.message("内存不足，无法绘制画笔蒙版")
        }
        if preview {
            brushCache = (key, bytes)
            brushTexture = buffer
        }
        return buffer
    }

    init(device: MTLDevice, bundle: URL, store: LUTStore = LUTStore()) throws {
        self.store = store
        let source = try String(contentsOf: bundle.appendingPathComponent("Finish.metal"), encoding: .utf8)
        let library = try device.makeLibrary(source: source, options: nil)
        guard let kernel = library.makeFunction(name: "finishPrint"), let queue = device.makeCommandQueue() else {
            throw RenderError.message("无法启动调色处理")
        }
        self.queue = queue
        pipeline = try device.makeComputePipelineState(function: kernel)
    }

    // A table is shared by all preview sizes and intensity changes in this engine.
    private func prepareCube(_ selection: LUTSelection?) throws -> Float {
        guard let selection, selection.active, store.contains(selection.id) else {
            if selection?.id != cube?.id || selection?.active == true { cube = nil }
            return 0
        }
        if cube?.id != selection.id {
            let loaded = try store.load(selection.id)
            let buffer = loaded.data.withUnsafeBytes { bytes in
                pipeline.device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            }
            guard let buffer else { throw RenderError.message("内存不足，无法加载 LUT") }
            cube = (selection.id, loaded.size, buffer)
        }
        return Float(selection.intensity)
    }

    func process(_ texture: MTLTexture, recipe: RenderRecipe, highDepth: Bool,
                 curve: [UInt16]?, cached: Bool) throws -> RenderedFrame {
        let w = texture.width, h = texture.height
        let rect = recipe.framing.sourceRect(CGSize(width: w, height: h))
        let finish = recipe.finish
        let byteCount = w * h * (highDepth ? 8 : 4)
        let options = SIMD4<Float>(Float(finish.vignette), Float(finish.midpoint), Float(finish.sharpness),
                                  Float(finish.radius) * Float(max(w, h)) / 1600)
        let area = SIMD4<Float>(Float(rect.midX), Float(rect.midY), Float(rect.width / 2), Float(rect.height / 2))
        let intensity = try prepareCube(recipe.lut)
        let flags = SIMD4<Float>(finish.hasMix ? 1 : 0, highDepth ? 1 : 0, curve == nil ? 0 : 1, intensity)
        let bands = HueBand.allCases.map { band -> SIMD4<Float> in
            let mix = finish[band]
            return SIMD4(band.degrees, Float(mix.hue), Float(mix.saturation), Float(mix.lightness))
        }
        let brush = try brushBuffer(recipe.masks[.brush], width: w, height: h, preview: max(w, h) <= 1600)
        let extra = SIMD4<Float>(Float(cube?.size ?? 0), recipe.masks.active ? 1 : 0, brush == nil ? 0 : 1, 0)
        let parameters = [options, area, flags] + bands + [extra] + recipe.masks.parameters(size: CGSize(width: w, height: h))
        let device = pipeline.device
        let lut = curve ?? [0]
        guard let output = device.makeBuffer(length: byteCount, options: .storageModeShared),
              let table = device.makeBuffer(bytes: lut, length: lut.count * 2, options: .storageModeShared),
              let command = queue.makeCommandBuffer(),
              let encoder = command.makeComputeCommandEncoder() else {
            throw RenderError.message("调色内存不足，请尝试较小的照片")
        }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texture, index: 0)
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.setBuffer(table, offset: 0, index: 1)
        if let cube {
            encoder.setBuffer(cube.buffer, offset: 0, index: 3)
        } else {
            var unused = SIMD4<Float>.zero
            encoder.setBytes(&unused, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        }
        if let brush {
            encoder.setBuffer(brush, offset: 0, index: 4)
        } else {
            var unused: UInt32 = 0
            encoder.setBytes(&unused, length: 4, index: 4)
        }
        parameters.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 2) }
        let width = pipeline.threadExecutionWidth
        let height = min(8, pipeline.maxTotalThreadsPerThreadgroup / width)
        encoder.dispatchThreadgroups(MTLSize(width: (w + width - 1) / width, height: (h + height - 1) / height, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        try Task.checkCancellation()
        let pixels = Data(bytesNoCopy: output.contents(), count: byteCount, deallocator: .custom { [output] _, _ in
            withExtendedLifetime(output) {}
        })
        return RenderedFrame(pixels: pixels, width: w, height: h, negativeWasCached: cached, depth: highDepth ? 16 : 8)
    }
}
