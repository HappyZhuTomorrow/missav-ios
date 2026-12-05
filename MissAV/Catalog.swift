import Foundation
import Combine
import WebKit

struct Film: Identifiable, Hashable, Codable {
    let url: URL
    let title: String
    let cover: URL?
    let preview: URL?
    let duration: String?
    let group: String

    var id: URL { url }
    var code: String { url.lastPathComponent.uppercased() }
    var libraryKey: String { url.lastPathComponent.lowercased() }
}

struct CatalogLink: Decodable, Hashable, Identifiable {
    let name: String
    let url: URL
    var id: URL { url }
}

private struct Listing: Decodable {
    let films: [Film]
    let feeds: [CatalogLink]?
    let empty: Bool?
    let gate: Bool?
    let next: URL?
    let previous: URL?
    let searchAction: URL?
    let searchField: String?
}

@MainActor
final class Catalog: WebSession, ObservableObject {
    enum State: Equatable { case loading, ready, website, error(String) }
    @Published private(set) var state: State = .loading
    @Published private(set) var films: [Film] = []
    @Published private(set) var feeds: [CatalogLink] = []
    @Published private(set) var nextPage: URL?
    @Published private(set) var previousPage: URL?
    private var action: URL?
    private var field: String?
    private var requestedURL: URL
    private var reading: Task<Void, Never>?
    private var active = false
    private let extractor = Bundle.main.url(forResource: "Catalog", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    init(url: URL = Site.home) {
        requestedURL = url
        super.init(entry: url)
    }

    func searchURL(for query: String) -> URL {
        if let action, let field, var parts = URLComponents(url: action, resolvingAgainstBaseURL: false) {
            var items = (parts.queryItems ?? []).filter { $0.name != field }
            items.append(URLQueryItem(name: field, value: query))
            parts.queryItems = items
            if let url = parts.url { return url }
        }
        let base = (webView.url.flatMap { Site.allows($0) && $0.lastPathComponent == "cn" ? $0 : nil }) ?? Site.home
        return base.appending(component: "search").appending(component: query)
    }

    func navigate(to url: URL) {
        guard Site.allows(url) else { return }
        requestedURL = url
        open()
    }

    override func open() {
        state = .loading
        webView.load(URLRequest(url: requestedURL))
    }

    func refresh() {
        guard state != .loading else { return }
        state = .loading
        webView.load(URLRequest(url: requestedURL, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func activate() {
        guard !active else { return }
        active = true
        if webView.url == nil { open() }
        else if !webView.isLoading && state != .ready { loaded() }
    }

    func deactivate() {
        active = false
        reading?.cancel()
    }

    override func began() {
        reading?.cancel()
        state = .loading
    }

    override func failed(_ description: String) {
        reading?.cancel()
        state = .error(description)
    }

    override func loaded() {
        reading?.cancel()
        guard active else { return }
        guard let extractor else { return failed("缺少影片列表解析文件。") }
        reading = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self else { return }
                if let raw = try? await self.evaluate(extractor) as? String,
                   let listing = try? JSONDecoder().decode(Listing.self, from: Data(raw.utf8)), !Task.isCancelled {
                    let films = listing.films.filter { Site.allows($0.url) }
                    if !films.isEmpty || listing.empty == true {
                        self.films = films
                        self.feeds = (listing.feeds ?? []).filter { Site.allows($0.url) }
                        self.action = listing.searchAction.flatMap { Site.allows($0) ? $0 : nil }
                        self.field = listing.searchField
                        self.nextPage = listing.next.flatMap { Site.allows($0) ? $0 : nil }
                        self.previousPage = listing.previous.flatMap { Site.allows($0) ? $0 : nil }
                        self.state = .ready
                        return
                    }
                    if listing.gate == true { self.state = .website }
                }
                guard !Task.isCancelled else { return }
                attempt += 1
                if attempt >= 4 { self.state = .website }
                try? await Task.sleep(for: .seconds(attempt >= 4 ? 2 : 0.4))
            }
        }
    }
}
