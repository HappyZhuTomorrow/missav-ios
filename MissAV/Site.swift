import Foundation

enum Site: String, CaseIterable {
    case missav, hanime1

    var title: String { self == .missav ? "MissAV" : "Hanime1" }

    var home: URL {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MISSAV_FIXTURE"] == "1" {
            return URL(string: self == .missav ? "http://localhost:8931/cn/" : "http://localhost:8931/hanime/")!
        }
        #endif
        return URL(string: self == .missav ? "https://missav.ws/cn" : "https://hanime1.me/")!
    }

    static func matching(_ url: URL) -> Site? {
        guard url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return nil }
        #if DEBUG
        if ProcessInfo.processInfo.environment["MISSAV_FIXTURE"] == "1",
           url.scheme == "http", host == "localhost", url.port == 8931 {
            return url.pathComponents.dropFirst().first == "hanime" ? .hanime1 : .missav
        }
        #endif
        guard url.scheme == "https" else { return nil }
        if host == "hanime1.me" || host == "www.hanime1.me" { return .hanime1 }
        if ["missav.ws", "missav.ai"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return .missav }
        return nil
    }

    func allows(_ url: URL) -> Bool { Self.matching(url) == self }

    func filmID(for url: URL) -> String? {
        guard allows(url) else { return nil }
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
        var parts = URLComponents(url: search, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "query", value: query)]
        // The site's HTML form decodes a literal plus as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }
}
