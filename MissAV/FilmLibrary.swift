import Foundation
import Combine

enum SearchScript: String, CaseIterable {
    case traditional, simplified, simplifiedThenTraditional

    var title: String {
        switch self {
        case .traditional: return "使用繁体"
        case .simplified: return "使用简体"
        case .simplifiedThenTraditional: return "简体无结果时再搜繁体"
        }
    }

    func terms(for keyword: String) -> (first: String, fallback: String?) {
        func convert(_ identifier: String) -> String {
            keyword.applyingTransform(StringTransform(rawValue: identifier), reverse: false) ?? keyword
        }
        switch self {
        case .traditional: return (convert("Hans-Hant"), nil)
        case .simplified: return (convert("Hant-Hans"), nil)
        case .simplifiedThenTraditional:
            let simplified = convert("Hant-Hans"), traditional = convert("Hans-Hant")
            return (simplified, traditional == simplified ? nil : traditional)
        }
    }
}

struct WatchEntry: Codable, Identifiable, Equatable {
    var film: Film
    let seconds: Double
    let duration: Double
    let date: Date
    var id: String { film.libraryKey }
    var resumeTime: Double { duration > 0 && duration - seconds <= 5 ? 0 : seconds }
}

@MainActor
final class FilmLibrary: ObservableObject {
    @Published private(set) var favorites: [Film]
    @Published private(set) var history: [WatchEntry]
    @Published private(set) var searchHistory: [String] {
        didSet { UserDefaults.standard.set(searchHistory, forKey: "library.searchHistory") }
    }
    @Published var remembersHistory: Bool {
        didSet { UserDefaults.standard.set(remembersHistory, forKey: "library.remembersHistory") }
    }
    @Published var searchScript: SearchScript {
        didSet { UserDefaults.standard.set(searchScript.rawValue, forKey: "library.searchScript") }
    }

    init() {
        let defaults = UserDefaults.standard
        favorites = defaults.data(forKey: "library.favorites").flatMap { try? JSONDecoder().decode([Film].self, from: $0) } ?? []
        history = defaults.data(forKey: "library.history").flatMap { try? JSONDecoder().decode([WatchEntry].self, from: $0) } ?? []
        searchHistory = defaults.stringArray(forKey: "library.searchHistory") ?? []
        remembersHistory = defaults.object(forKey: "library.remembersHistory") as? Bool ?? true
        searchScript = defaults.string(forKey: "library.searchScript").flatMap(SearchScript.init(rawValue:)) ?? .simplifiedThenTraditional
    }

    func contains(_ film: Film) -> Bool { favorites.contains { $0.libraryKey == film.libraryKey } }

    func toggle(_ film: Film) {
        if contains(film) { favorites.removeAll { $0.libraryKey == film.libraryKey } }
        else { favorites.insert(film, at: 0) }
        persist(favorites, key: "library.favorites")
    }

    func resumeTime(for film: Film) -> Double {
        guard remembersHistory else { return 0 }
        return history.first { $0.id == film.libraryKey }?.resumeTime ?? 0
    }

    func record(_ film: Film, seconds: Double, duration: Double) {
        guard remembersHistory, seconds.isFinite, seconds >= 0 else { return }
        history.removeAll { $0.id == film.libraryKey }
        history.insert(WatchEntry(film: film, seconds: seconds, duration: duration, date: Date()), at: 0)
        history = Array(history.prefix(100))
        persist(history, key: "library.history")
    }

    func clearHistory() {
        history = []
        persist(history, key: "library.history")
    }

    func recordSearch(_ keyword: String) {
        let others = searchHistory.filter { $0.caseInsensitiveCompare(keyword) != .orderedSame }
        searchHistory = [keyword] + others.prefix(29)
    }

    func removeSearch(_ keyword: String) { searchHistory.removeAll { $0 == keyword } }

    func clearSearchHistory() { searchHistory = [] }

    func updateMetadata(from films: [Film]) {
        guard !films.isEmpty, !favorites.isEmpty || !history.isEmpty else { return }
        let incoming = Dictionary(films.map { ($0.libraryKey, $0) }, uniquingKeysWith: { first, _ in first })
        func updated(_ film: Film) -> Film {
            guard let current = incoming[film.libraryKey] else { return film }
            var result = film
            if current.title != current.code { result.title = current.title }
            result.badges = current.badges
            result.duration = current.duration
            return result
        }
        let saved = favorites.map(updated)
        if saved != favorites {
            favorites = saved
            persist(saved, key: "library.favorites")
        }
        let watched = history.map { entry in
            var entry = entry
            entry.film = updated(entry.film)
            return entry
        }
        if watched != history {
            history = watched
            persist(watched, key: "library.history")
        }
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}

enum PlayerPreferences {
    static let rates: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    static func rateLabel(_ rate: Double) -> String {
        rate.formatted(.number.precision(.fractionLength(1...2))) + "×"
    }

    static func clock(_ seconds: Double) -> String {
        let n = Int(min(max(0, seconds.isFinite ? seconds : 0), 35999999))
        return String(format: "%02d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    }
}
