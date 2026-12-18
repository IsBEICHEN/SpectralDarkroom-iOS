import Foundation
import CryptoKit
import Observation

// Recipes retain the reference even on a phone that hasn't imported the table.
struct LUTSelection: Hashable, Codable, Sendable {
    let id: String
    let name: String
    var intensity = 1.0
    var enabled = true

    // Local availability participates in preview invalidation, never in shared files.
    var unavailable = false
    enum CodingKeys: String, CodingKey { case id, name, intensity, enabled }
    var active: Bool { !unavailable && enabled && intensity > 0 }

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    var summary: String {
        name + (unavailable ? " · 缺少 LUT" : enabled ? " · \(Int((intensity * 100).rounded()))%" : " · 已暂停")
    }
}

struct LUTItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let name: String
    let size: Int
    var selection: LUTSelection { LUTSelection(id: id, name: name) }
}

// Access a Files URL only for the duration of the read, including iCloud providers.
enum ImportFile {
    static func read(_ url: URL, limit: Int) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
            result = Result {
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: limit + 1) ?? Data()
                guard data.count <= limit else { throw RenderError.message("文件过大，请选择较小的文件") }
                return data
            }
        }
        if let error { throw error }
        guard let result else { throw RenderError.message("无法打开所选文件") }
        return try result.get()
    }
}

// Canonical little-endian float4 rows: domain minimum, domain maximum,
// then samples with red varying fastest. Titles and comments do not affect ID.
struct ColorCube: Sendable {
    static let maxBytes = 16 * 1024 * 1024
    let size: Int
    let bytes: Data

    var id: String { Self.digest(bytes) }
    static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    init(data: Data) throws {
        guard data.count <= Self.maxBytes, var text = String(data: data, encoding: .utf8) else {
            throw RenderError.message("请选择不超过 16 MB 的 UTF-8 文本 .cube 文件")
        }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        var side = 0, count = 0
        var low: SIMD4<Float>?, high: SIMD4<Float>?
        var rows = [SIMD4<Float>](repeating: .zero, count: 2)
        // Walk line by line instead of allocating a substring array for the entire file.
        var remaining = text[...]
        var index = 0
        while !remaining.isEmpty {
            let end = remaining.firstIndex(where: \.isNewline) ?? remaining.endIndex
            let raw = remaining[..<end]
            remaining = remaining[end...].dropFirst()
            index += 1
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            let line = raw.prefix { $0 != "#" }
            let fields = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
            guard let first = fields.first else { continue }
            var invalid: RenderError { .message("第 \(index) 行格式不正确，请检查三维 .cube 文件") }
            func value(_ s: Substring) throws -> Float {
                guard let number = Float(s), number.isFinite, abs(number) <= 65504 else { throw invalid }
                return number == 0 ? 0 : number
            }
            func triple(_ start: Int) throws -> SIMD4<Float> {
                guard fields.count == start + 3 else { throw invalid }
                return try SIMD4(value(fields[start]), value(fields[start+1]), value(fields[start+2]), 0)
            }
            switch first {
            case "TITLE":
                guard count == 0 else { throw invalid }
            case "LUT_1D_SIZE", "LUT_1D_INPUT_RANGE":
                throw RenderError.message("仅支持三维 LUT，暂不支持一维或混合 LUT")
            case "LUT_3D_SIZE":
                guard side == 0, fields.count == 2, let n = Int(fields[1]), (2...65).contains(n) else {
                    throw RenderError.message("请使用一个 2 至 65 阶的三维 LUT")
                }
                side = n
                rows.reserveCapacity(2 + n * n * n)
            case "DOMAIN_MIN":
                guard count == 0, low == nil else { throw invalid }
                low = try triple(1)
            case "DOMAIN_MAX":
                guard count == 0, high == nil else { throw invalid }
                high = try triple(1)
            case "LUT_3D_INPUT_RANGE":
                guard count == 0, low == nil, high == nil, fields.count == 3 else { throw invalid }
                let a = try value(fields[1]), b = try value(fields[2])
                low = SIMD4(a, a, a, 0)
                high = SIMD4(b, b, b, 0)
            default:
                guard count < side * side * side else { throw invalid }
                rows.append(try triple(0))
                count += 1
            }
        }
        guard side > 0 else { throw RenderError.message("没有找到 LUT_3D_SIZE，请选择三维 .cube 文件") }
        guard count == side * side * side else {
            throw RenderError.message("LUT 数据不完整，需要 \(side * side * side) 行，实际 \(count) 行")
        }
        rows[0] = low ?? .zero
        rows[1] = high ?? SIMD4(1, 1, 1, 0)
        guard (0..<3).allSatisfy({ rows[1][$0] - rows[0][$0] >= 1e-7 }) else {
            throw RenderError.message("LUT 输入范围无效，每个通道的最大值应大于最小值")
        }
        size = side
        bytes = rows.withUnsafeBytes { Data($0) }
    }
}

struct LUTStore: Sendable {
    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appendingPathComponent("ColorLUTs", isDirectory: true)) {
        self.folder = folder
    }

    private func directory(_ id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }

    func contains(_ id: String) -> Bool {
        LUTSelection.validID(id) && FileManager.default.isReadableFile(atPath: directory(id).appendingPathComponent("table.bin").path)
    }

    func item(_ id: String) -> LUTItem? {
        guard contains(id),
              let data = try? Data(contentsOf: directory(id).appendingPathComponent("info.json")),
              let info = try? JSONDecoder().decode(LUTItem.self, from: data),
              info.id == id, (2...65).contains(info.size) else { return nil }
        return info
    }

    func list() -> [LUTItem] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return ids.compactMap(item).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func load(_ id: String) throws -> (size: Int, data: Data) {
        guard let info = item(id) else { throw RenderError.message("请重新导入配方关联的 LUT") }
        let data = try Data(contentsOf: directory(id).appendingPathComponent("table.bin"), options: .mappedIfSafe)
        let n = info.size
        guard data.count == (2 + n * n * n) * MemoryLayout<SIMD4<Float>>.stride, ColorCube.digest(data) == id else {
            throw RenderError.message("本机 LUT 已损坏，请删除后重新导入")
        }
        return (n, data)
    }

    func install(from url: URL) throws -> LUTItem {
        guard url.pathExtension.lowercased() == "cube" else { throw RenderError.message("请选择扩展名为 .cube 的文件") }
        let cube = try ColorCube(data: ImportFile.read(url, limit: ColorCube.maxBytes))
        let id = cube.id
        if let existing = item(id) { return existing }
        let stem = url.deletingPathExtension().lastPathComponent
            .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let name = String(stem.prefix(64))
        let info = LUTItem(id: id, name: name.isEmpty ? "LUT \(id.prefix(6))" : name, size: cube.size)
        let fm = FileManager.default
        let staging = directory(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try cube.bytes.write(to: staging.appendingPathComponent("table.bin"))
        try JSONEncoder().encode(info).write(to: staging.appendingPathComponent("info.json"))
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: directory(id))
        return info
    }

    func remove(_ item: LUTItem) throws {
        guard LUTSelection.validID(item.id) else { throw RenderError.message("无效的 LUT 标识") }
        try FileManager.default.removeItem(at: directory(item.id))
    }
}

@Observable @MainActor
final class LUTLibrary {
    private let store = LUTStore()
    private(set) var items: [LUTItem]
    private(set) var importing = false

    init() { items = store.list() }

    func missing(_ selection: LUTSelection?) -> Bool {
        guard let selection else { return false }
        return !items.contains { $0.id == selection.id }
    }

    func resolved(_ recipe: RenderRecipe) -> RenderRecipe {
        var copy = recipe
        copy.lut?.unavailable = missing(recipe.lut)
        return copy
    }

    func install(_ url: URL) async throws -> LUTItem {
        guard !importing else { throw RenderError.message("正在导入 LUT") }
        importing = true
        defer { importing = false }
        let item = try await Task.detached(priority: .userInitiated) { [store] in
            try store.install(from: url)
        }.value
        items = store.list()
        return item
    }

    func remove(_ item: LUTItem) throws {
        try store.remove(item)
        items.removeAll { $0.id == item.id }
    }
}
