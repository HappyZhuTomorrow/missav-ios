import Foundation
import Combine
import Network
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
    var site: Site { Site.matching(url) ?? .missav }
    private var siteID: String { site.filmID(for: url) ?? url.lastPathComponent.lowercased() }
    var code: String { site == .hanime1 ? "Hanime1 · " + siteID : siteID.uppercased() }
    var libraryKey: String { site.rawValue + ":" + siteID }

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
    let empty: Bool
}

@MainActor
private final class CatalogNetwork {
    struct Route: Equatable {
        let online: Bool
        let interfaces: [Int]
    }

    static let shared = CatalogNetwork()
    let updates = CurrentValueSubject<Route?, Never>(nil)
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let route = Route(online: path.status == .satisfied,
                              interfaces: path.availableInterfaces.filter { path.usesInterfaceType($0.type) }.map(\.index).sorted())
            Task { @MainActor [weak self] in self?.updates.send(route) }
        }
        monitor.start(queue: DispatchQueue(label: "MissAV.catalog.network"))
    }
}

struct ListingControls: Decodable {
    var sorts: [CatalogLink]
    var selectedSort: String?
    var periods: [CatalogLink]?
    var selectedPeriod: String?
    let genres: [CatalogLink]?
    let selectedGenre: String?
    let currentPage: Int
    let lastPage: Int?
    let pageURL: URL?

    var hasSortOptions: Bool { !sorts.isEmpty || periods?.isEmpty == false }

    func url(forPage number: Int) -> URL? {
        guard number > 0, number <= lastPage ?? Int.max, let pageURL,
              var parts = URLComponents(url: pageURL, resolvingAgainstBaseURL: false) else { return nil }
        var query = (parts.percentEncodedQueryItems ?? []).filter { $0.name != "page" }
        query.append(URLQueryItem(name: "page", value: String(number)))
        parts.percentEncodedQueryItems = query
        parts.fragment = nil
        return parts.url
    }
}

struct HomeSection: Decodable, Equatable {
    let name: String
    let url: URL?
    let films: [Film]
}

private struct Listing: Decodable {
    let films: [Film]
    let episodes: [Film]?
    let sections: [HomeSection]?
    let controls: ListingControls?
    let detail: FilmMetadata?
    let home: Recommendations?
    let directory: [CatalogLink]?
    let feeds: [CatalogLink]?
    let empty: Bool?
    let emptyResults: Bool?
    let gate: Bool?
    let next: URL?
    let searchAction: URL?
    let searchField: String?
}

@MainActor
final class Catalog: WebSession, ObservableObject, WKScriptMessageHandler {
    enum State: Equatable { case loading, ready, website, error(String) }
    enum Continuation: Equatable { case idle, loading, verify, failed(String) }
    enum Surface: Hashable { case page, verification }
    enum Cursor: Hashable { case link(URL), recommendations }
    @Published private(set) var state: State = .loading
    @Published private(set) var films: [Film] = []
    @Published private(set) var sections: [HomeSection] = []
    @Published private(set) var metadata: FilmMetadata?
    @Published private(set) var episodes: [Film] = []
    @Published private(set) var finishedReadingRelated = false
    @Published private(set) var directory: [CatalogLink] = []
    @Published private(set) var controls: ListingControls?
    private var listStartURL: URL?
    private var fallbackSearchURL: URL?
    private var pageNumbers: [URL: Int] = [:]
    private var firstDisplayedPage = 1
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
    private var networkChanges: AnyCancellable?
    @Published private var retryTask: Task<Void, Never>?
    private var retryCount = 0
    private var needsRecovery = false
    private var awaitingHomeBatch = true
    private var clickedMore = false
    private var active = false
    private var visibleSurfaces: Set<Surface> = []
    private lazy var extractor = Bundle.main.url(forResource: site == .hanime1 ? "HanimeCatalog" : "Catalog", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    init(url: URL, page: CatalogPage = .listing, fallbackSearchURL: URL? = nil) {
        self.page = page
        self.fallbackSearchURL = fallbackSearchURL
        super.init(entry: url)
        webView.frame.size = CGSize(width: 390, height: 780)
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
    }

    var isHomePage: Bool { page == .home }
    var isRecommendationFeed: Bool { isHomePage && site == .missav }
    private var pageUpdateHandler: String? {
        if page == .detail { return "filmRecommendations" }
        return isHomePage && site == .hanime1 ? "homeSections" : nil
    }
    var requiresVerification: Bool { state == .website || continuation == .verify }
    var isRetrying: Bool { retryTask != nil }

    func link(to channel: BrowseChannel) -> CatalogLink {
        let siteURL = feeds.first { $0.url.lastPathComponent == channel.rawValue }?.url
        return CatalogLink(name: channel.title, url: siteURL ?? site.home.appending(component: channel.rawValue))
    }

    func searchURL(for query: String) -> URL {
        if site == .hanime1 { return site.searchURL(for: query) }
        if let action, let field, var parts = URLComponents(url: action, resolvingAgainstBaseURL: false) {
            var items = (parts.queryItems ?? []).filter { $0.name != field }
            items.append(URLQueryItem(name: field, value: query))
            parts.queryItems = items
            if let url = parts.url { return url }
        }
        if let base = webView.url, site.allows(base), base.lastPathComponent == "cn" {
            return base.appending(component: "search").appending(component: query)
        }
        return site.searchURL(for: query)
    }

    func loadMore(retrying: Bool = false) {
        guard active, state == .ready, pendingPage == nil, let cursor,
              continuation == .idle || retrying else { return }
        if retrying {
            if needsRecovery {
                retryCount = 0
                retryInterruptedLoad()
                return
            }
            clickedMore = false
        }
        cancelReading()
        pendingPage = cursor
        continuation = .loading
        switch cursor {
        case .link(let url): load(URLRequest(url: url))
        case .recommendations: readPage()
        }
    }

    override func open() {
        resetRecovery()
        openFirstPage(cachePolicy: .useProtocolCachePolicy)
    }

    func visiblePage(for ids: [URL]) -> Int {
        ids.compactMap { pageNumbers[$0] }.min() ?? firstDisplayedPage
    }

    func sort(by option: CatalogLink) {
        guard controls?.sorts.contains(option) == true else { return }
        replaceListing(with: option.url)
    }

    func selectGenre(_ genre: CatalogLink) {
        guard controls?.genres?.contains(genre) == true else { return }
        replaceListing(with: genre.url)
    }

    func jump(to number: Int) {
        if let url = controls?.url(forPage: number) { replaceListing(with: url) }
    }

    private func replaceListing(with url: URL) {
        guard active, state == .ready, site.allows(url) else { return }
        fallbackSearchURL = nil
        listStartURL = url
        open()
    }

    func refresh() {
        guard page == .home || state != .loading else { return }
        resetRecovery()
        openFirstPage(cachePolicy: .reloadIgnoringLocalCacheData)
    }

    private func openFirstPage(cachePolicy: URLRequest.CachePolicy) {
        cancelReading()
        pendingPage = nil
        cursor = nil
        completedPages.removeAll()
        controls = nil
        pageNumbers.removeAll()
        firstDisplayedPage = 1
        filmKeys.removeAll()
        directoryKeys.removeAll()
        if page != .home { films.removeAll() }
        awaitingHomeBatch = true
        clickedMore = false
        metadata = nil
        episodes = []
        finishedReadingRelated = false
        directory.removeAll()
        continuation = .idle
        state = .loading
        load(URLRequest(url: listStartURL ?? entry, cachePolicy: cachePolicy))
    }

    func activate(_ surface: Surface = .page) {
        visibleSurfaces.insert(surface)
        guard !active else { return }
        active = true
        if let pageUpdateHandler {
            webView.configuration.userContentController.add(self, contentWorld: .defaultClient, name: pageUpdateHandler)
        }
        retryCount = 0
        let updates = CatalogNetwork.shared.updates
        var previous = updates.value
        networkChanges = updates.removeDuplicates().sink { [weak self] route in
            let changed = previous != nil && previous != route
            previous = route
            guard let self, route?.online == true else { return }
            self.retryCount = 0
            if self.needsRecovery { self.scheduleRetry() }
            else if changed && (self.state == .loading || self.continuation == .loading) {
                self.retryInterruptedLoad()
            }
        }
        if needsRecovery { scheduleRetry(); return }
        let canRead = !webView.isLoading || ((requiresVerification || page == .home || page == .detail) && hasCommittedDocument)
        if pendingPage != nil {
            if canRead { readPage() }
        } else if webView.url == nil && !webView.isLoading && state != .ready { open() }
        else if canRead && (state != .ready || (page == .home && (awaitingHomeBatch || site == .hanime1)) ||
                            page == .detail) { readPage() }
    }

    func deactivate(_ surface: Surface = .page) {
        visibleSurfaces.remove(surface)
        guard visibleSurfaces.isEmpty, active else { return }
        active = false
        if let pageUpdateHandler {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: pageUpdateHandler, contentWorld: .defaultClient)
        }
        networkChanges = nil
        retryTask?.cancel()
        retryTask = nil
        cancelReading()
    }

    private func cancelReading() {
        reading?.cancel()
        reading = nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard active, message.name == pageUpdateHandler, message.frameInfo.isMainFrame,
              let current = webView.url, site.allows(current),
              message.body as? String == current.path(percentEncoded: true) else { return }
        if page == .detail && !site.isSameFilm(current, as: entry) { return }
        readPage()
    }

    func rereadRelated() {
        guard active, page == .detail else { return }
        finishedReadingRelated = false
        readPage()
    }

    override func began() {
        cancelReading()
        retryTask?.cancel()
        retryTask = nil
        needsRecovery = false
        if pendingPage == nil && !requiresVerification {
            state = .loading
            awaitingHomeBatch = true
            if page == .home { filmKeys.removeAll(); cursor = nil }
        }
    }

    override func failed(_ description: String) {
        cancelReading()
        if pendingPage != nil {
            pendingPage = nil
            continuation = .failed(description)
        } else { state = .error(description) }
    }

    override func interrupted() {
        recover("本次载入已中断，请重试。")
    }

    override func navigationFailed(_ error: NSError) {
        let networkErrors = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
                             NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed,
                             NSURLErrorDataNotAllowed]
        if error.domain == NSURLErrorDomain && networkErrors.contains(error.code) {
            recover(error.localizedDescription)
        } else { failed(error.localizedDescription) }
    }

    private func recover(_ message: String) {
        failed(message)
        needsRecovery = true
        scheduleRetry()
    }

    private func resetRecovery() {
        retryTask?.cancel()
        retryTask = nil
        retryCount = 0
        needsRecovery = false
    }

    private func scheduleRetry() {
        guard active, needsRecovery, retryTask == nil, retryCount < 2,
              CatalogNetwork.shared.updates.value?.online != false else { return }
        let delay = retryCount == 0 ? 1 : 3
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            self.retryTask = nil
            guard self.active, self.needsRecovery, CatalogNetwork.shared.updates.value?.online != false else { return }
            self.retryCount += 1
            self.retryInterruptedLoad()
        }
    }

    private func retryInterruptedLoad() {
        retryTask?.cancel()
        retryTask = nil
        needsRecovery = false
        cancelReading()
        var target = pendingPage
        if case .failed = continuation { target = cursor }
        if let target {
            pendingPage = target
            continuation = .loading
            clickedMore = false
            let url: URL
            switch target {
            case .link(let next): url = next
            case .recommendations: url = entry
            }
            load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        } else { openFirstPage(cachePolicy: .reloadIgnoringLocalCacheData) }
    }

    override func committed() {
        if active, requiresVerification || mainDocumentDenied || page == .home || page == .detail { readPage() }
    }

    override func loaded() {
        guard !needsRecovery else { return }
        if page == .home && (reading != nil || (state == .ready && pendingPage == nil && !awaitingHomeBatch)) { return }
        readPage()
    }

    private func receiveRecommendations(_ status: Recommendations, films incoming: [Film], quietPolls: Int) -> Bool {
        let firstPage = pendingPage == nil
        let settled = status.more || quietPolls >= 5
        var complete = false
        if status.found && !incoming.isEmpty && (firstPage || (!status.busy && settled)) {
            let replace = firstPage && filmKeys.isEmpty
            let new = incoming.filter { filmKeys.insert($0.libraryKey).inserted }
            if replace { films = new }
            else if !new.isEmpty { films.append(contentsOf: new) }
            state = .ready
            complete = settled && (firstPage || !new.isEmpty)
        } else if firstPage && status.empty && quietPolls >= 3 {
            films.removeAll()
            filmKeys.removeAll()
            complete = true
        }
        // A section with no cards may still be waiting for its first network response.
        let reachedEnd = !firstPage && quietPolls >= 8 && (!incoming.isEmpty || status.empty)
        guard complete || reachedEnd else { return false }
        cursor = status.more ? .recommendations : nil
        pendingPage = nil
        continuation = .idle
        awaitingHomeBatch = false
        clickedMore = false
        state = .ready
        resetRecovery()
        if firstPage && status.more { loadMore() }
        return true
    }

    private func readPage() {
        cancelReading()
        guard active else { return }
        if mainDocumentDenied && (state != .ready || pendingPage != nil) {
            if pendingPage != nil { continuation = .verify }
            else { state = .website }
        }
        if !requiresVerification, state == .ready, let current = webView.url, completedPages.contains(current) {
            if pendingPage != nil {
                pendingPage = nil
                cursor = nil
                continuation = .idle
            }
            return
        }
        guard let extractor else { return failed("缺少影片列表解析文件。") }
        reading = Task { [weak self] in
            defer { if !Task.isCancelled { self?.reading = nil } }
            var attempt = 0
            var pollsWithoutMore = 0
            var emptyResultPolls = 0
            while !Task.isCancelled {
                guard let self else { return }
                if self.requiresVerification {
                    let access = await self.siteAccessState()
                    guard !Task.isCancelled else { return }
                    let target = self.verificationReturnURL
                    let atTarget = self.matchesCatalogPage(self.webView.url, target)
                    if access == "content" {
                        self.documentAccessRestored()
                        if self.pendingPage != nil { self.continuation = .loading }
                        else { self.state = .loading }
                        attempt = 0
                        if !atTarget {
                            self.load(URLRequest(url: target))
                            return
                        }
                    } else if access == nil || access == "gate" || !atTarget {
                        try? await Task.sleep(for: .milliseconds(400))
                        continue
                    }
                }
                if let raw = try? await self.evaluate("(\(extractor))('\(self.page.rawValue)')") as? String,
                   let listing = try? JSONDecoder().decode(Listing.self, from: Data(raw.utf8)), !Task.isCancelled {
                    let films = listing.films.filter { self.site.filmID(for: $0.url) != nil }
                    emptyResultPolls = listing.emptyResults == true ? emptyResultPolls + 1 : 0
                    if self.page == .home, self.site == .hanime1, let sections = listing.sections, !sections.isEmpty || listing.empty == true {
                        let updated: [HomeSection] = sections.compactMap { section in
                            let cards = section.films.filter { self.site.filmID(for: $0.url) != nil }
                            guard !cards.isEmpty else { return nil }
                            return HomeSection(name: section.name, url: section.url.flatMap { self.site.allows($0) ? $0 : nil }, films: cards)
                        }
                        if updated != self.sections {
                            self.sections = updated
                            var seen = Set<String>()
                            self.films = updated.flatMap(\.films).filter { seen.insert($0.libraryKey).inserted }
                        }
                        self.awaitingHomeBatch = false
                        self.state = .ready
                        self.resetRecovery()
                        return
                    } else if self.page == .home, let recommendations = listing.home,
                              !self.mainDocumentDenied || recommendations.found {
                        self.feeds = (listing.feeds ?? []).filter { self.site.allows($0.url) }
                        self.action = listing.searchAction.flatMap { self.site.allows($0) ? $0 : nil }
                        self.field = listing.searchField
                        if self.state == .website {
                            self.state = .loading
                            attempt = 0
                        }
                        if self.continuation == .verify {
                            self.continuation = .loading
                            self.clickedMore = false
                            attempt = 0
                        }
                        pollsWithoutMore = recommendations.found && !recommendations.more && !recommendations.busy ? pollsWithoutMore + 1 : 0
                        let firstPage = self.pendingPage == nil
                        if self.receiveRecommendations(recommendations, films: films, quietPolls: pollsWithoutMore) { return }
                        if recommendations.more && !recommendations.busy && !self.clickedMore &&
                            (!firstPage || (self.filmKeys.isEmpty && attempt >= 3)) {
                            let action = try? await self.evaluate("(\(extractor))('advanceRecommendations')") as? String
                            guard !Task.isCancelled else { return }
                            self.clickedMore = action == "clicked"
                        }
                    } else if self.page == .detail, let detail = listing.detail,
                       self.site.isSameFilm(self.webView.url, as: self.entry) {
                        if self.state == .website { attempt = 0 }
                        let episodes = (listing.episodes ?? []).filter { self.site.filmID(for: $0.url) != nil }
                        if self.episodes != episodes { self.episodes = episodes }
                        self.metadata = FilmMetadata(title: detail.title,
                                                     actors: detail.actors.filter { self.site.allows($0.url) },
                                                     tags: detail.tags.filter { self.site.allows($0.url) },
                                                     hasRelatedSection: detail.hasRelatedSection)
                        var seen = Set<String>()
                        let related = films.filter { seen.insert($0.libraryKey).inserted }
                        let settled = !related.isEmpty && related == self.films && attempt >= 4
                        self.films = related
                        self.state = .ready
                        self.resetRecovery()
                        if settled {
                            self.finishedReadingRelated = true
                            return
                        }
                    } else if self.page == .actors || self.page == .tags {
                        let entries = (listing.directory ?? []).filter { self.site.allows($0.url) }
                        if !entries.isEmpty || listing.empty == true {
                            self.receive(listing, films: [], entries: entries)
                            self.state = .ready
                            return
                        }
                    } else if self.page == .listing && (!films.isEmpty || listing.empty == true || emptyResultPolls >= 3) {
                        let fallback = self.fallbackSearchURL
                        self.fallbackSearchURL = nil
                        if films.isEmpty, self.pendingPage == nil,
                           self.listStartURL == nil, let fallback, self.site.allows(fallback) {
                            self.listStartURL = fallback
                            self.open()
                            return
                        }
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
                        if self.page == .home { self.recover("未能载入更多推荐。") }
                        else { self.failed("未能读取更多内容。") }
                        return
                    }
                } else if self.page == .home {
                    if attempt >= 16 && self.state != .website {
                        self.recover("暂时无法载入站点的推荐影片。")
                        return
                    }
                } else if self.page != .listing {
                    let limit = self.page == .detail && self.metadata?.hasRelatedSection == true ? 14 : 9
                    if attempt >= limit && self.state != .website {
                        if self.page == .detail, self.state == .ready { self.finishedReadingRelated = true }
                        if self.state != .ready {
                            switch self.page {
                            case .detail: self.state = .error("暂时无法读取这部影片的详细资料。")
                            default: self.state = .error("暂时无法读取站点目录。")
                            }
                        }
                        return
                    }
                } else if attempt >= 14 && self.state != .website {
                    self.failed("暂时无法读取影片列表，请重试。")
                    return
                }
                try? await Task.sleep(for: .seconds(attempt >= 4 ? 2 : 0.4))
            }
        }
    }

    private var verificationReturnURL: URL {
        if case .link(let url) = pendingPage { return url }
        return listStartURL ?? entry
    }

    private func matchesCatalogPage(_ url: URL?, _ target: URL) -> Bool {
        guard let url, site.allows(url) else { return false }
        if page == .detail { return site.isSameFilm(url, as: target) }
        guard url.pathComponents == target.pathComponents else { return false }
        let expected = URLComponents(url: target, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let actual = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return expected.allSatisfy(actual.contains)
    }

    private func receive(_ listing: Listing, films incomingFilms: [Film], entries incomingEntries: [CatalogLink]) {
        resetRecovery()
        let appending = pendingPage != nil
        if !appending {
            filmKeys.removeAll()
            directoryKeys.removeAll()
        }
        let newFilms = incomingFilms.filter { filmKeys.insert($0.libraryKey).inserted }
        let newEntries = incomingEntries.filter { directoryKeys.insert($0.url.pathComponents.suffix(2).joined(separator: "/")).inserted }
        if !appending { pageNumbers.removeAll() }
        if let controls = listing.controls {
            self.controls = controls
            if !appending { firstDisplayedPage = controls.currentPage }
            for film in newFilms { pageNumbers[film.id] = controls.currentPage }
            for item in newEntries { pageNumbers[item.id] = controls.currentPage }
        }
        if appending {
            if !newFilms.isEmpty { films.append(contentsOf: newFilms) }
            if !newEntries.isEmpty { directory.append(contentsOf: newEntries) }
        } else {
            films = newFilms
            directory = newEntries
        }
        if case .link(let url) = pendingPage { completedPages.insert(url) }
        else { completedPages.insert(listStartURL ?? entry) }
        if let url = webView.url { completedPages.insert(url) }
        cursor = listing.next.flatMap { site.allows($0) && !completedPages.contains($0) ? .link($0) : nil }
        pendingPage = nil
        continuation = .idle
    }
}
