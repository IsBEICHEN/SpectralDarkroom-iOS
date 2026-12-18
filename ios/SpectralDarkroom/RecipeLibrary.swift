import Foundation
import Observation

struct Stock: Identifiable, Decodable {
    let id: String
    let label: String
    let originalName: String
    let targetPrint: String
    let category: String
    let positive: Bool
    let strongHalation: Bool
    let calibratedPapers: [String]

    var iso: Int {
        originalName.split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
            .first(where: { $0 >= 25 }) ?? Int.max
    }
}

struct StockCatalog: Decodable {
    let films: [Stock]
    let papers: [Stock]

    static func load() -> StockCatalog {
        guard let url = Bundle.main.url(forResource: "stock-catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(StockCatalog.self, from: data) else {
            return StockCatalog(films: [], papers: [])
        }
        return catalog
    }
}

extension StockCatalog {
    func description(of recipe: RenderRecipe) -> String {
        let film = films.first { $0.id == recipe.film }?.label ?? recipe.film
        let paper = papers.first { $0.id == recipe.paper }?.label ?? recipe.paper
        return film + " · " + (recipe.scanFilm ? "直接扫描" : paper)
    }

    func supports(_ recipe: RenderRecipe) -> Bool {
        guard let film = films.first(where: { $0.id == recipe.film }),
              film.positive == recipe.scanFilm else { return false }
        return film.positive || (film.calibratedPapers.contains(recipe.paper)
            && papers.contains { $0.id == recipe.paper })
    }
}

extension RenderRecipe {
    // Keep the selected paper when tapping the current film again. A different
    // negative starts with its calibrated default, just like its thumbnail.
    func selecting(_ stock: Stock, isFilm: Bool, grades: PaperGrades? = .bundled) -> Self {
        var next = self
        if isFilm {
            if film != stock.id && !stock.positive { next.paper = stock.targetPrint }
            next.film = stock.id
            next.scanFilm = stock.positive
        } else {
            next.paper = stock.id
            next.scanFilm = false
        }
        next.settings.constrain(grade: next.usesGrades ? grades?.grades[settings.paperGrade] : nil)
        return next
    }
}

struct SavedRecipe: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    let recipe: RenderRecipe
}

@MainActor @Observable
final class RecipeLibrary {
    private struct Contents: Codable {
        var recipes: [SavedRecipe] = []
        var favorites: Set<String> = []
    }

    private let defaults: UserDefaults
    private static let key = "darkroom.library.v1"
    private var contents = Contents()
    private(set) var unreadable = false
    var recipes: [SavedRecipe] { contents.recipes }
    var favorites: Set<String> { contents.favorites }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key) {
            do { contents = try JSONDecoder().decode(Contents.self, from: data) }
            catch { unreadable = true }
        }
    }

    private func update(_ edit: (inout Contents) -> Void) throws {
        guard !unreadable else { throw RenderError.message("无法读取配方库，已保留原有数据") }
        var next = contents
        edit(&next)
        let data = try JSONEncoder().encode(next)
        defaults.set(data, forKey: Self.key)
        contents = next
    }

    func toggleFavorite(_ id: String) throws {
        try update {
            if !$0.favorites.insert(id).inserted { $0.favorites.remove(id) }
        }
    }

    func nameError(_ input: String, excluding id: UUID? = nil) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "请输入配方名称" }
        if name.count > 40 { return "名称最多 40 个字符" }
        if recipes.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return "已有同名配方，请换个名称"
        }
        return nil
    }

    func availableName(_ name: String) -> String {
        if nameError(name) == nil { return name }
        for n in 2...(recipes.count + 2) {
            let suffix = " (\(n))"
            let candidate = String(name.prefix(40 - suffix.count)) + suffix
            if nameError(candidate) == nil { return candidate }
        }
        return ""
    }

    func save(_ recipe: RenderRecipe, name: String) throws {
        if let error = nameError(name) { throw RenderError.message(error) }
        let saved = SavedRecipe(id: UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                recipe: recipe.unframed)
        try update { $0.recipes.insert(saved, at: 0) }
    }

    func rename(_ saved: SavedRecipe, to name: String) throws {
        if let error = nameError(name, excluding: saved.id) { throw RenderError.message(error) }
        guard let index = recipes.firstIndex(where: { $0.id == saved.id }) else { return }
        try update { $0.recipes[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func remove(_ saved: SavedRecipe) throws {
        try update { $0.recipes.removeAll { $0.id == saved.id } }
    }
}
