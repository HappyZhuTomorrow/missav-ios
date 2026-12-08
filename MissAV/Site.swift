import Foundation

enum Site: String, CaseIterable {
    case missav, hanime1, jmcomic

    static var startupChoice: String {
        let defaults = UserDefaults.standard
        return defaults.string(forKey: "library.startupSite") ?? defaults.string(forKey: "library.site") ?? "choose"
    }

    var title: String {
        switch self {
        case .missav: "MissAV"
        case .hanime1: "Hanime1"
        case .jmcomic: "禁漫天堂"
        }
    }

    var home: URL {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MISSAV_FIXTURE"] == "1" {
            if self == .jmcomic { return URL(string: "http://localhost:8931/jm/")! }
            return URL(string: self == .missav ? "http://localhost:8931/cn/" : "http://localhost:8931/hanime/")!
        }
        #endif
        if self == .jmcomic { return URL(string: "https://18comic.vip/")! }
        return URL(string: self == .missav ? "https://missav.ws/cn" : "https://hanime1.me/")!
    }

    static func matching(_ url: URL) -> Site? {
        guard url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return nil }
        #if DEBUG
        if ProcessInfo.processInfo.environment["MISSAV_FIXTURE"] == "1",
           url.scheme == "http", host == "localhost", url.port == 8931 {
            if url.pathComponents.dropFirst().first == "jm" { return .jmcomic }
            return url.pathComponents.dropFirst().first == "hanime" ? .hanime1 : .missav
        }
        #endif
        guard url.scheme == "https" else { return nil }
        if ["18comic.vip", "www.18comic.vip", "18comic.org", "www.18comic.org"].contains(host) { return .jmcomic }
        if host == "hanime1.me" || host == "www.hanime1.me" { return .hanime1 }
        if ["missav.ws", "missav.ai"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return .missav }
        return nil
    }

    func allows(_ url: URL) -> Bool { Self.matching(url) == self }

    func filmID(for url: URL) -> String? {
        guard self != .jmcomic, allows(url) else { return nil }
        if self == .missav { return url.lastPathComponent.lowercased() }
        let watchPath = url.host == "localhost" ? "/hanime/watch" : "/watch"
        guard url.path == watchPath,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let ids = items.filter { $0.name == "v" }
        guard ids.count == 1, let id = ids.first?.value, !id.isEmpty,
              id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return id
    }

    func isSameFilm(_ url: URL?, as entry: URL) -> Bool {
        guard let url, let id = filmID(for: entry) else { return false }
        return filmID(for: url) == id
    }

    func searchURL(for query: String) -> URL {
        let search = home.appending(component: "search")
        if self == .missav { return search.appending(component: query) }
        let endpoint = self == .jmcomic ? search.appending(component: "photos") : search
        var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: self == .jmcomic ? "search_query" : "query", value: query)]
        // The site's HTML form decodes a literal plus as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }
}
