import Foundation
import Combine
import WebKit

struct Film: Identifiable, Hashable, Codable {
    let url: URL
    var title: String
    var badges: [String]
    let cover: URL?
    let preview: URL?
    var duration: String?
    let group: String

    var id: URL { url }
    var code: String { url.lastPathComponent.uppercased() }
    var libraryKey: String { url.lastPathComponent.lowercased() }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        url = try values.decode(URL.self, forKey: .url)
        cover = try values.decodeIfPresent(URL.self, forKey: .cover)
        preview = try values.decodeIfPresent(URL.self, forKey: .preview)
        group = try values.decode(String.self, forKey: .group)
        title = try values.decode(String.self, forKey: .title)
        if let labels = try values.decodeIfPresent([String].self, forKey: .badges) {
            badges = labels
            duration = try values.decodeIfPresent(String.self, forKey: .duration)
        } else {
            // Older saved cards could contain hidden labels and a neighbouring film's duration.
            badges = []
            duration = nil
            let label = #"(?:中文字幕|英文字幕|中字|中文配音|[无無][码碼](?:影片|流出|破解)?|破[坏壞]版?|破解(?:流出)?|流出|[无無]修正|有[码碼]|[独獨]家|高清|4K|VR)"#
            title = title.replacingOccurrences(of: #"^(?:(?:【\#(label)】|\[\#(label)\])\s*)+"#,
                                               with: "", options: .regularExpression)
            if title.isEmpty || title.range(of: #"^(?:\#(label)\s*)+$"#, options: .regularExpression) != nil {
                title = url.lastPathComponent.uppercased()
            }
        }
    }
}

struct CatalogLink: Decodable, Hashable, Identifiable {
    let name: String
    let url: URL
    var portrait: URL? = nil
    var id: URL { url }
}

struct FilmMetadata: Decodable {
    let title: String?
    let actors: [CatalogLink]
    let tags: [CatalogLink]
    let hasRelatedSection: Bool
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

private struct Recommendations: Decodable {
    let found: Bool
    let more: Bool
    let busy: Bool
}

private struct Listing: Decodable {
    let films: [Film]
    let detail: FilmMetadata?
    let home: Recommendations?
    let directory: [CatalogLink]?
    let feeds: [CatalogLink]?
    let empty: Bool?
    let gate: Bool?
    let next: URL?
    let searchAction: URL?
    let searchField: String?
}

@MainActor
final class Catalog: WebSession, ObservableObject {
    enum State: Equatable { case loading, ready, website, error(String) }
    enum Continuation: Equatable { case idle, loading, verify, failed(String) }
    enum Cursor: Hashable { case link(URL), recommendations }
    @Published private(set) var state: State = .loading
    @Published private(set) var films: [Film] = []
    @Published private(set) var metadata: FilmMetadata?
    @Published private(set) var canUseRelatedFallback = false
    @Published private(set) var directory: [CatalogLink] = []
    private var feeds: [CatalogLink] = []
    @Published private(set) var cursor: Cursor?
    @Published private(set) var continuation: Continuation = .idle
    private var pendingPage: Cursor?
    private var completedPages: Set<URL> = []
    private var filmKeys: Set<String> = []
    private var directoryKeys: Set<String> = []
    private var action: URL?
    private var field: String?
    private let page: CatalogPage
    private var reading: Task<Void, Never>?
    private var active = false
    private let extractor = Bundle.main.url(forResource: "Catalog", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    init(url: URL = Site.home, page: CatalogPage = .listing) {
        self.page = page
        super.init(entry: url)
        webView.frame.size = CGSize(width: 390, height: 780)
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
    }

    var isRecommendationFeed: Bool { page == .home }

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

    func loadMore(retrying: Bool = false) {
        guard active, state == .ready, pendingPage == nil, let cursor,
              continuation == .idle || retrying else { return }
        reading?.cancel()
        pendingPage = cursor
        continuation = .loading
        switch cursor {
        case .link(let url): webView.load(URLRequest(url: url))
        case .recommendations: readPage(advanceRecommendations: true)
        }
    }

    override func open() {
        openFirstPage(cachePolicy: .useProtocolCachePolicy)
    }

    func refresh() {
        guard state != .loading else { return }
        openFirstPage(cachePolicy: .reloadIgnoringLocalCacheData)
    }

    private func openFirstPage(cachePolicy: URLRequest.CachePolicy) {
        reading?.cancel()
        pendingPage = nil
        cursor = nil
        completedPages.removeAll()
        filmKeys.removeAll()
        directoryKeys.removeAll()
        films.removeAll()
        metadata = nil
        canUseRelatedFallback = false
        directory.removeAll()
        continuation = .idle
        state = .loading
        webView.load(URLRequest(url: entry, cachePolicy: cachePolicy))
    }

    func activate() {
        guard !active else { return }
        active = true
        if pendingPage != nil {
            if !webView.isLoading { loaded() }
        } else if webView.url == nil && state != .ready { open() }
        else if !webView.isLoading && (state != .ready || (page == .detail && films.isEmpty)) { loaded() }
    }

    func deactivate() {
        active = false
        reading?.cancel()
    }

    override func began() {
        reading?.cancel()
        if pendingPage == nil { state = .loading }
    }

    override func failed(_ description: String) {
        reading?.cancel()
        if pendingPage != nil {
            pendingPage = nil
            continuation = .failed(description)
        } else { state = .error(description) }
    }

    override func loaded() {
        readPage(advanceRecommendations: false)
    }

    private func readPage(advanceRecommendations: Bool) {
        reading?.cancel()
        guard active else { return }
        if state == .ready, let current = webView.url, completedPages.contains(current) {
            if pendingPage != nil {
                pendingPage = nil
                cursor = nil
                continuation = .idle
            }
            return
        }
        guard let extractor else { return failed("缺少影片列表解析文件。") }
        reading = Task { [weak self] in
            var attempt = 0
            var mayAdvance = advanceRecommendations
            var requestedBatch = false
            var pollsWithoutMore = 0
            while !Task.isCancelled {
                guard let self else { return }
                if let raw = try? await self.evaluate("(\(extractor))('\(self.page.rawValue)')") as? String,
                   let listing = try? JSONDecoder().decode(Listing.self, from: Data(raw.utf8)), !Task.isCancelled {
                    let films = listing.films.filter { Site.allows($0.url) }
                    if self.page == .home, let recommendations = listing.home {
                        self.feeds = (listing.feeds ?? []).filter { Site.allows($0.url) }
                        self.action = listing.searchAction.flatMap { Site.allows($0) ? $0 : nil }
                        self.field = listing.searchField
                        if recommendations.found && self.continuation == .verify {
                            self.continuation = .loading
                            mayAdvance = true
                            requestedBatch = false
                            attempt = 0
                        }
                        pollsWithoutMore = recommendations.found && !recommendations.more && !recommendations.busy ? pollsWithoutMore + 1 : 0
                        let settled = !recommendations.busy && (recommendations.more || pollsWithoutMore >= 3)
                        let new = settled ? films.filter { self.filmKeys.insert($0.libraryKey).inserted } : []
                        if !new.isEmpty {
                            let firstBatch = self.films.isEmpty && self.pendingPage == nil
                            self.films.append(contentsOf: new)
                            self.cursor = recommendations.more ? .recommendations : nil
                            self.pendingPage = nil
                            self.continuation = .idle
                            self.state = .ready
                            if firstBatch && recommendations.more { self.loadMore() }
                            return
                        }
                        if pollsWithoutMore >= 8 {
                            self.cursor = nil
                            self.pendingPage = nil
                            self.continuation = .idle
                            self.state = .ready
                            return
                        }
                        if recommendations.more && !recommendations.busy && !requestedBatch &&
                            (mayAdvance || (self.pendingPage == nil && self.films.isEmpty && attempt >= 3)) {
                            let action = try? await self.evaluate("(\(extractor))('advanceRecommendations')") as? String
                            guard !Task.isCancelled else { return }
                            requestedBatch = action == "clicked"
                        }
                    } else if self.page == .detail, let detail = listing.detail,
                       self.webView.url?.lastPathComponent.lowercased() == self.entry.lastPathComponent.lowercased() {
                        let actors = detail.actors.filter { Site.allows($0.url) }
                        let tags = detail.tags.filter { Site.allows($0.url) }
                        self.metadata = FilmMetadata(title: detail.title ?? self.metadata?.title,
                                                     actors: actors.isEmpty ? self.metadata?.actors ?? [] : actors,
                                                     tags: tags.isEmpty ? self.metadata?.tags ?? [] : tags,
                                                     hasRelatedSection: detail.hasRelatedSection)
                        var seen: Set<String> = [self.entry.lastPathComponent.lowercased()]
                        let related = films.filter { seen.insert($0.libraryKey).inserted }
                        if !related.isEmpty { self.films = related }
                        if attempt >= 8 || (!detail.hasRelatedSection && attempt >= 2) { self.canUseRelatedFallback = true }
                        self.state = .ready
                        if !actors.isEmpty && !tags.isEmpty && !self.films.isEmpty { return }
                    } else if self.page == .actors || self.page == .tags {
                        let entries = (listing.directory ?? []).filter { Site.allows($0.url) }
                        if !entries.isEmpty || listing.empty == true {
                            self.receive(listing, films: [], entries: entries)
                            self.state = .ready
                            return
                        }
                    } else if self.page == .listing && (!films.isEmpty || listing.empty == true) {
                        self.receive(listing, films: films, entries: [])
                        self.state = .ready
                        return
                    }
                    if listing.gate == true {
                        if self.pendingPage != nil { self.continuation = .verify }
                        else { self.state = .website }
                    }
                }
                guard !Task.isCancelled else { return }
                attempt += 1
                if self.pendingPage != nil {
                    if attempt >= 16 && self.continuation != .verify {
                        self.failed("未能读取更多内容。")
                        return
                    }
                } else if self.page != .listing {
                    if attempt >= 9 && self.state != .website {
                        if self.page == .detail, self.state == .ready { self.canUseRelatedFallback = true }
                        if self.state != .ready {
                            switch self.page {
                            case .home: self.state = .error("暂时无法读取站点的「推荐给你」。")
                            case .detail: self.state = .error("暂时无法读取这部影片的详细资料。")
                            default: self.state = .error("暂时无法读取站点目录。")
                            }
                        }
                        return
                    }
                } else if attempt >= 4 && self.state != .ready { self.state = .website }
                try? await Task.sleep(for: .seconds(attempt >= 4 ? 2 : 0.4))
            }
        }
    }

    private func receive(_ listing: Listing, films incomingFilms: [Film], entries incomingEntries: [CatalogLink]) {
        let appending = pendingPage != nil
        if !appending {
            filmKeys.removeAll()
            directoryKeys.removeAll()
        }
        let newFilms = incomingFilms.filter { filmKeys.insert($0.libraryKey).inserted }
        let newEntries = incomingEntries.filter { directoryKeys.insert($0.url.pathComponents.suffix(2).joined(separator: "/")).inserted }
        if appending {
            if !newFilms.isEmpty { films.append(contentsOf: newFilms) }
            if !newEntries.isEmpty { directory.append(contentsOf: newEntries) }
        } else {
            films = newFilms
            directory = newEntries
        }
        if case .link(let url) = pendingPage { completedPages.insert(url) }
        else { completedPages.insert(entry) }
        if let url = webView.url { completedPages.insert(url) }
        cursor = listing.next.flatMap { Site.allows($0) && !completedPages.contains($0) ? .link($0) : nil }
        pendingPage = nil
        continuation = .idle
    }
}
