import Foundation

// The manifest is the commit point. Copy a new input first, then replace
// only the small JSON file on edits. Keep recoverable data on a failed write.
actor DraftStore {
    struct Snapshot: Sendable {
        let source: URL
        let recipe: RenderRecipe
    }

    private struct Manifest: Codable {
        let version: Int
        let file: String
        let recipe: RenderRecipe
        let framing: Framing
        let masks: LocalMasks?
    }

    private let folder: URL
    private var manifestURL: URL { folder.appendingPathComponent("current.json") }
    private var active: (source: URL, name: String)?

    init(folder: URL = URL.applicationSupportDirectory.appendingPathComponent("EditorDraft", isDirectory: true)) {
        self.folder = folder
    }

    func load() throws -> Snapshot? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: manifestURL.path) else { return nil }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
        let frame = manifest.framing
        let file = folder.appendingPathComponent(manifest.file)
        guard manifest.version == 1, manifest.masks?.valid != false, file.lastPathComponent == manifest.file,
              UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil,
              fm.isReadableFile(atPath: file.path), (0...3).contains(frame.turns),
              (1...5).contains(frame.zoom), (0...1).contains(frame.centerX), (0...1).contains(frame.centerY) else {
            throw RenderError.message("草稿文件不完整")
        }
        var recipe = manifest.recipe
        recipe.framing = frame
        recipe.masks = manifest.masks ?? LocalMasks()
        active = (file, manifest.file)
        removeOldFiles(except: manifest.file)
        return Snapshot(source: file, recipe: recipe)
    }

    func save(source: URL, recipe: RenderRecipe) throws {
        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        var directory = folder
        try directory.setResourceValues(settings)
        let name: String
        let replacing = active?.source != source
        if let active, !replacing {
            name = active.name
        } else {
            name = UUID().uuidString + "." + source.pathExtension
            try fm.copyItem(at: source, to: folder.appendingPathComponent(name))
        }
        do {
            let manifest = Manifest(version: 1, file: name, recipe: recipe.portable, framing: recipe.framing,
                                    masks: recipe.masks.count == 0 ? nil : recipe.masks)
            let data = try JSONEncoder().encode(manifest)
            try Task.checkCancellation()
            try data.write(to: manifestURL, options: .atomic)
            active = (source, name)
            if replacing { removeOldFiles(except: name) }
        } catch {
            if replacing { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
            throw error
        }
    }

    // The editor uses a temporary working file so deleting the draft never
    // invalidates the open photo. Subsequent edits reuse the existing copy.
    func attachRestoredCopy(_ url: URL) {
        if let active { self.active = (url, active.name) }
    }

    private func removeOldFiles(except kept: String) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent != kept &&
            UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
            try? fm.removeItem(at: file)
        }
    }

    func discard() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
        active = nil
    }
}
