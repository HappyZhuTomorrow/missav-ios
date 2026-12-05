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

struct FilmMetadata: Decodable {
    let actors: [CatalogLink]
    let tags: [CatalogLink]
}

enum CatalogPage: String, Hashable {
    case home, listing, detail, actors, tags
}

enum BrowseChannel: String, Hashable {
    case recent = "new"
    case today = "today-hot"
    case week = "weekly-hot"
    case month = "monthly-hot"
    case actors = "actresses"
    case tags = "genres"

    var title: String {
        switch self {
        case .recent: "最近更新"
        case .today: "今日热门"
        case .week: "本周热门"
        case .month: "本月热门"
        case .actors: "演员"
        case .tags: "标签"
        }
    }
}

struct HomeSections: Decodable {
    var featured: [Film] = []
    var recent: [Film] = []
    var hasRecommendations = false
}

private struct Listing: Decodable {
    let films: [Film]
    let detail: FilmMetadata?
    let home: HomeSections?
    let directory: [CatalogLink]?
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
    @Published private(set) var metadata: FilmMetadata?
    @Published private(set) var home = HomeSections()
    @Published private(set) var directory: [CatalogLink] = []
    private var feeds: [CatalogLink] = []
    @Published private(set) var nextPage: URL?
    @Published private(set) var previousPage: URL?
    private var action: URL?
    private var field: String?
    private var requestedURL: URL
    private let page: CatalogPage
    private var reading: Task<Void, Never>?
    private var active = false
    private let extractor = Bundle.main.url(forResource: "Catalog", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    init(url: URL = Site.home, page: CatalogPage = .listing) {
        self.page = page
        requestedURL = url
        super.init(entry: url)
        if page == .detail {
            webView.frame.size = CGSize(width: 390, height: 780)
            webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        }
    }

    func link(to channel: BrowseChannel) -> CatalogLink {
        let siteURL = feeds.first { $0.url.lastPathComponent == channel.rawValue }?.url
        return CatalogLink(name: channel.title, url: siteURL ?? Site.home.appending(component: channel.rawValue))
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
        else if !webView.isLoading && (state != .ready || (page == .detail && films.isEmpty)) { loaded() }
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
                if let raw = try? await self.evaluate("(\(extractor))('\(self.page.rawValue)')") as? String,
                   let listing = try? JSONDecoder().decode(Listing.self, from: Data(raw.utf8)), !Task.isCancelled {
                    let films = listing.films.filter { Site.allows($0.url) }
                    if self.page == .detail, let detail = listing.detail,
                       self.webView.url?.lastPathComponent.lowercased() == self.entry.lastPathComponent.lowercased() {
                        self.metadata = FilmMetadata(actors: detail.actors.filter { Site.allows($0.url) },
                                                     tags: detail.tags.filter { Site.allows($0.url) })
                        self.films = films.filter { $0.libraryKey != self.entry.lastPathComponent.lowercased() }
                        self.state = .ready
                        if attempt >= 7 || (!detail.actors.isEmpty && !detail.tags.isEmpty && !self.films.isEmpty) { return }
                    } else if self.page == .actors || self.page == .tags {
                        let entries = (listing.directory ?? []).filter { Site.allows($0.url) }
                        if !entries.isEmpty || listing.empty == true {
                            self.directory = entries
                            self.setPagination(listing)
                            self.state = .ready
                            return
                        }
                    } else if self.page != .detail && (!films.isEmpty || listing.empty == true) {
                        self.films = films
                        self.feeds = (listing.feeds ?? []).filter { Site.allows($0.url) }
                        self.action = listing.searchAction.flatMap { Site.allows($0) ? $0 : nil }
                        self.field = listing.searchField
                        self.setPagination(listing)
                        if var sections = listing.home {
                            sections.featured = sections.featured.filter { Site.allows($0.url) }
                            sections.recent = sections.recent.filter { Site.allows($0.url) }
                            self.home = sections
                        }
                        self.state = .ready
                        if self.page != .home || attempt >= 5 || (self.home.hasRecommendations && !self.home.recent.isEmpty) { return }
                    }
                    if listing.gate == true { self.state = .website }
                }
                guard !Task.isCancelled else { return }
                attempt += 1
                if self.page == .detail || self.page == .actors || self.page == .tags {
                    if attempt >= 9 && self.state != .website {
                        if self.state != .ready {
                            self.state = .error(self.page == .detail ? "暂时无法读取这部影片的详细资料。" : "暂时无法读取站点目录。")
                        }
                        return
                    }
                } else if attempt >= 4 && self.state != .ready { self.state = .website }
                try? await Task.sleep(for: .seconds(attempt >= 4 ? 2 : 0.4))
            }
        }
    }

    private func setPagination(_ listing: Listing) {
        nextPage = listing.next.flatMap { Site.allows($0) ? $0 : nil }
        previousPage = listing.previous.flatMap { Site.allows($0) ? $0 : nil }
    }
}
