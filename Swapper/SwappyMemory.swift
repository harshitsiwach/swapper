import Foundation

// Absence of a valid record means off. Never reconstruct preferences from
// recent questions, wallet balances, boards or transactions.
struct SwappyMemory: Codable, Equatable {
    static let key = "swappy.preferences.v1"
    var favorites = Array(PulseQuery.supported.prefix(3)).map(\.id)
    var guided = true
    private(set) var learned: Set<String> = []

    var assets: [Asset] {
        favorites.compactMap { id in PulseQuery.supported.first { $0.id == id } }
    }

    var valid: Bool {
        !favorites.isEmpty && favorites.count == Set(favorites).count && assets.count == favorites.count &&
        learned.isSubset(of: TradeLesson.allCases.map(\.rawValue))
    }

    var next: TradeLesson? { TradeLesson.allCases.first { !learned.contains($0.rawValue) } }

    func completed(_ lesson: TradeLesson) -> Self {
        var result = self
        result.learned.insert(lesson.rawValue)
        return result
    }

    static func read(_ defaults: UserDefaults = .standard) -> Self? {
        guard let data = defaults.data(forKey: key), data.count < 2048,
              let memory = try? JSONDecoder().decode(Self.self, from: data), memory.valid else { return nil }
        return memory
    }

    static func save(_ memory: Self?, in defaults: UserDefaults = .standard) -> Bool {
        if let memory {
            guard memory.valid, let data = try? JSONEncoder().encode(memory) else { return false }
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        return read(defaults) == memory
    }

    static func record(_ lesson: TradeLesson, in defaults: UserDefaults = .standard) {
        guard let memory = read(defaults), !memory.learned.contains(lesson.rawValue) else { return }
        _ = save(memory.completed(lesson), in: defaults)
    }
}
