import Foundation

struct ComicLink: Hashable, Codable, Identifiable {
    let url: URL
    let name: String
    var cover: URL? = nil
    var listedCover: Bool? = nil

    func number(in section: String) -> String? {
        guard Site.jmcomic.allows(url) else { return nil }
        var parts = Array(url.pathComponents.dropFirst())
        if url.host == "localhost", parts.first == "jm" { parts.removeFirst() }
        guard parts.count >= 2, parts[0] == section, !parts[1].isEmpty,
              parts[1].utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return parts[1]
    }

    var id: String { number(in: "album") ?? number(in: "photo") ?? url.absoluteString }

    var sourcePoster: URL? {
        guard let album = number(in: "album"), let cover, let scheme = cover.scheme, ["http", "https"].contains(scheme),
              cover.host != nil, !cover.path.contains("/media/photos/") else { return nil }
        if cover.path.contains("/media/albums/") {
            let base = cover.deletingPathExtension().lastPathComponent
            guard base == album + "_3x4", ["jpg", "jpeg", "webp", "png"].contains(cover.pathExtension.lowercased()) else { return nil }
            return cover
        }
        return listedCover == true ? cover : nil
    }

    var posterURLs: [URL] {
        guard let album = number(in: "album") else { return [] }
        let host = url.host == "localhost" ? url : URL(string: "https://cdn-msp3.18comic.vip")!
        let fallback = URL(string: "/media/albums/\(album)_3x4.jpg", relativeTo: host)!.absoluteURL
        if let sourcePoster, sourcePoster != fallback { return [sourcePoster, fallback] }
        return [fallback]
    }
    var readerURL: URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        var query = (parts.queryItems ?? []).filter { $0.name != "read_mode" }
        query.append(URLQueryItem(name: "read_mode", value: "read-by-full"))
        parts.queryItems = query
        return parts.url ?? url
    }
}
