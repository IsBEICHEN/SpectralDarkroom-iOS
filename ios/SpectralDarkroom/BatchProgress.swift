import Foundation

// Indexes refer to the original ordered selection, including after a retry.
struct BatchProgress {
    let count: Int
    private(set) var saved = Set<Int>()
    private(set) var failures = [Int: String]()
    private(set) var missingHistory = Set<Int>()

    init(count: Int = 0) { self.count = count }

    var pending: [Int] { (0..<count).filter { !saved.contains($0) } }
    var completed: Int { saved.count + failures.count }
    var remaining: Int { count - completed }

    mutating func beginRetry() { failures.removeAll() }

    mutating func recordSaved(_ index: Int, history: Bool) {
        saved.insert(index)
        failures[index] = nil
        if !history { missingHistory.insert(index) }
    }

    mutating func recordFailure(_ index: Int, reason: String) {
        if !saved.contains(index) { failures[index] = reason }
    }
}
