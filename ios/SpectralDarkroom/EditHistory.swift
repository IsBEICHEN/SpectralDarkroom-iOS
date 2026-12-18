import Foundation

// Only recipes are retained. A whole slider drag commits once, regardless
// of how many intermediate frames the GPU was able to produce.
struct EditHistory {
    private let limit: Int
    private var past: [RenderRecipe] = []
    private var future: [RenderRecipe] = []
    private(set) var current: RenderRecipe

    init(_ initial: RenderRecipe, limit: Int = 60) {
        current = initial
        self.limit = max(1, limit)
    }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    mutating func commit(_ edit: RenderRecipe) {
        // Installing/removing a local file can change availability when an
        // older edit is restored. That must not consume a step or erase redo.
        if current.lut?.id == edit.lut?.id, let lut = edit.lut {
            current.lut?.unavailable = lut.unavailable
        }
        guard current != edit else { return }
        past.append(current)
        if past.count > limit { past.removeFirst() }
        current = edit
        future.removeAll()
    }

    mutating func undo() -> RenderRecipe? {
        guard let prior = past.popLast() else { return nil }
        future.append(current)
        current = prior
        return prior
    }

    mutating func redo() -> RenderRecipe? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        current = next
        return next
    }
}
