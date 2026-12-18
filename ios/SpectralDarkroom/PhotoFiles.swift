import Foundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// An import owns only its temporary copy. Requests retain this object until
// they have finished reading, including when a newer photo supersedes one.
final class ImportedPhoto: Sendable {
    let url: URL

    let metadata: PhotoMetadata

    private init(url: URL) {
        self.url = url
        metadata = PhotoMetadata.read(url)
    }

    // A force quit bypasses deinit and export defers. Run once at launch,
    // before any new import, and match only files created by this app.
    static func removeAbandonedFiles() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: fm.temporaryDirectory,
                                                      includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for file in files {
            let stem = file.deletingPathExtension().lastPathComponent
            guard let prefix = ["spectral-photo-", "SpectralDarkroom-"].first(where: { stem.hasPrefix($0) }),
                  UUID(uuidString: String(stem.dropFirst(prefix.count))) != nil,
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            try? fm.removeItem(at: file)
        }
    }

    static func restore(from source: URL) async throws -> ImportedPhoto {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("spectral-photo-\(UUID().uuidString)")
            .appendingPathExtension(source.pathExtension)
        try FileManager.default.copyItem(at: source, to: url)
        return ImportedPhoto(url: url)
    }

    static func load(_ item: PhotosPickerItem) async throws -> ImportedPhoto {
        guard let data = try await item.loadTransferable(type: Data.self),
              let image = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(image) > 0 else {
            throw RenderError.message("无法读取这张照片，请选择 JPEG、HEIC 或系统支持的 RAW")
        }
        try Task.checkCancellation()
        let type = CGImageSourceGetType(image).flatMap { UTType($0 as String) }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("spectral-photo-\(UUID().uuidString)")
            .appendingPathExtension(type?.preferredFilenameExtension ?? "img")
        try data.write(to: url, options: .atomic)
        return ImportedPhoto(url: url)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

enum PhotoExport {
    static func authorize() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw RenderError.message("没有保存到相册的权限，请在系统设置中允许添加照片")
        }
    }

    static func historyDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
                                               in: .userDomainMask, appropriateFor: nil,
                                               create: true)
            .appendingPathComponent("ExportHistory", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    // Once Photos accepts a file, cancellation or a failed local copy must
    // never cause a retry to add the same image a second time.
    static func save(_ photo: ImportedPhoto, recipe: RenderRecipe, options: ExportOptions, engine: FilmEngine) async throws -> URL? {
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpectralDarkroom-\(UUID().uuidString).\(options.format.fileExtension)")
        defer { try? FileManager.default.removeItem(at: target) }
        try await engine.export(url: photo.url, recipe: recipe, options: options, to: target, metadata: photo.metadata)
        try Task.checkCancellation()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: target, options: nil)
        }
        do {
            let url = try historyDirectory().appendingPathComponent("\(UUID().uuidString).\(options.format.fileExtension)")
            try FileManager.default.moveItem(at: target, to: url)
            return url
        } catch { return nil }
    }
}
