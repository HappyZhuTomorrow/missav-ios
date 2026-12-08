import SwiftUI
import WebKit

struct ComicPosition: Hashable, Codable {
    let page: Int
    let fraction: Double
}

struct ComicBookmark: Hashable, Codable, Identifiable {
    let book: ComicLink
    let chapter: ComicLink
    let position: ComicPosition
    var date: Date? = nil
    var id: String { book.id }
    var label: String { "\(chapter.name) · 第 \(position.page) 页" }
}

struct ComicDocument: Decodable {
    enum Kind: String, Decodable { case pending, age, verification, empty, listing, album, reader, readerTap }
    let kind: Kind
    let url: URL
    var title: String?
    var books: [ComicLink]?
    var chapters: [ComicLink]?
    var details: ComicDetails?
    var next: URL?
    var random: URL?
    var controls: ListingControls?
    var count: Int?
    var position: ComicPosition?
    var tracking: Bool?
}

struct ComicDetails: Decodable {
    struct Comment: Decodable, Identifiable {
        let id, author, body, date: String
    }
    let cover: URL?
    let authors, tags: [String]
    let synopsis: String
    let comments: [Comment]
    let commentState: String
    let moreComments: Bool
}

@MainActor
final class ComicSession: WebSession, ObservableObject, WKScriptMessageHandler, WKUIDelegate {
    @Published private(set) var document: ComicDocument?
    @Published private(set) var failure: String?
    @Published var showingVerification = false
    @Published var readerControlsVisible = false
    @Published private(set) var ageMessage: String?
    @Published private(set) var atLatestChapter = false
    @Published private(set) var loadingMore = false
    private var precedingBooks: [ComicLink] = []
    private var pageNumbers: [URL: Int] = [:]
    private var visitedPages: Set<URL> = []
    private var fallbackSearchURL: URL?
    private var chosenOrder: String?
    private var chosenPeriod: String?
    private var confirmingAge = false
    private var ageRequest: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var endPanArmed = false
    private var resumeChapter: ComicLink?
    private var startAtFirstPageID: String?
    private var offeredVerification = false
    private let entryBook: ComicLink?
    private(set) var book: ComicLink?
    private(set) var chapters: [ComicLink] = []
    private var startedReading = false
    private var attached = false
    private var contentTimeout: Task<Void, Never>?
    private var requestedURL: URL
    private weak var library: FilmLibrary?

    init(url: URL, book: ComicLink?, chapters: [ComicLink], resumeChapter: ComicLink? = nil, fallback: URL? = nil) {
        requestedURL = url
        fallbackSearchURL = fallback
        entryBook = book
        self.book = book
        self.chapters = chapters
        self.resumeChapter = resumeChapter
        super.init(entry: url)
        webView.frame.size = CGSize(width: 390, height: 780)
        webView.uiDelegate = self
        webView.scrollView.alwaysBounceVertical = true
        webView.scrollView.panGestureRecognizer.addTarget(self, action: #selector(handleReaderPan(_:)))
        if let file = Bundle.main.url(forResource: "JMComic", withExtension: "js"),
           let js = try? String(contentsOf: file, encoding: .utf8) {
            webView.configuration.userContentController.addUserScript(WKUserScript(
                source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        }
    }

    func activate(_ library: FilmLibrary) {
        guard !attached else { return }
        attached = true
        self.library = library
        webView.configuration.userContentController.add(self, contentWorld: .defaultClient, name: "jmComic")
        if webView.url == nil { open() }
        else {
            if document == nil || document?.kind == .pending { awaitContent() }
            Task { _ = try? await evaluate("window.jmReader?.refresh()") }
        }
    }

    func deactivate() {
        attached = false
        clearReaderNotice()
        endAgeRequest()
        cancelTimeout()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "jmComic", contentWorld: .defaultClient)
    }

    func visit(_ url: URL) {
        guard site.allows(url) else { return }
        requestedURL = url
        load(URLRequest(url: url))
    }

    func visiblePage(for urls: [URL]) -> Int {
        urls.compactMap { pageNumbers[$0] }.min() ?? document?.controls?.currentPage ?? 1
    }

    func replaceListing(with url: URL) {
        guard site.allows(url) else { return }
        loadingMore = false
        precedingBooks = []
        pageNumbers = [:]
        visitedPages = []
        fallbackSearchURL = nil
        visit(url)
    }

    func choose(_ option: CatalogLink) {
        guard let controls = document?.controls else { return }
        if controls.periods?.contains(option) == true { chosenPeriod = option.name }
        else if controls.sorts.contains(option) { chosenOrder = option.name }
        else { return }
        replaceListing(with: option.url)
    }

    private func restoreSelections(in doc: inout ComicDocument) {
        guard var controls = doc.controls else { return }
        // Some versions of the site render the active choice as plain text and omit its link.
        func restore(_ chosen: String?, options: inout [CatalogLink], selected: inout String?) {
            guard selected == nil, let chosen, !options.isEmpty else { return }
            if !options.contains(where: { $0.name == chosen }) {
                options.insert(CatalogLink(name: chosen, url: doc.url), at: 0)
            }
            selected = chosen
        }
        restore(chosenOrder, options: &controls.sorts, selected: &controls.selectedSort)
        if var periods = controls.periods {
            restore(chosenPeriod, options: &periods, selected: &controls.selectedPeriod)
            controls.periods = periods
        }
        doc.controls = controls
    }

    func loadMore() {
        guard attached, !loadingMore, failure == nil, let doc = document, doc.kind == .listing,
              let next = doc.next, site.allows(next), !visitedPages.contains(next) else { return }
        precedingBooks = doc.books ?? []
        loadingMore = true
        visit(next)
    }

    func retry() {
        if let url = webView.url, url == requestedURL { webView.reload() }
        else { visit(requestedURL) }
    }

    private func confirmAge() {
        guard document?.kind == .age, !confirmingAge else { return }
        confirmingAge = true
        ageMessage = nil
        ageRequest = Task {
            let submitted = (try? await evaluate("window.jmReader?.confirmAge()")) as? Bool
            if submitted == true { try? await Task.sleep(for: .seconds(5)) }
            guard !Task.isCancelled, document?.kind == .age else { return }
            confirmingAge = false
            ageMessage = "站点尚未完成入站确认，请重新载入。"
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let agePrompt = message.range(of: #"(?:18\s*[歲岁]|成年|(?:確定|确定|確認|确认)[進进]入)"#, options: .regularExpression) != nil
        completionHandler(confirmingAge && document?.kind == .age && frame.isMainFrame &&
                          frame.request.url.map(site.allows) == true && agePrompt)
    }

    private func endAgeRequest() {
        ageRequest?.cancel()
        ageRequest = nil
        if confirmingAge { confirmingAge = false }
        if ageMessage != nil { ageMessage = nil }
    }

    var currentChapterIndex: Int? {
        guard let doc = document, doc.kind == .reader,
              let id = ComicLink(url: doc.url, name: "").number(in: "photo") else { return nil }
        return chapters.firstIndex { $0.id == id }
    }

    func advanceChapter() {
        guard attached, hasCommittedDocument, let index = currentChapterIndex else { return }
        if chapters.indices.contains(index + 1) {
            let next = chapters[index + 1]
            startAtFirstPageID = next.id
            visit(next.readerURL)
        } else {
            noticeTask?.cancel()
            atLatestChapter = true
            UIAccessibility.post(notification: .announcement, argument: "已是最新章节")
            noticeTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
                self?.atLatestChapter = false
            }
        }
    }

    private func clearReaderNotice() {
        endPanArmed = false
        noticeTask?.cancel()
        atLatestChapter = false
    }

    @objc private func handleReaderPan(_ pan: UIPanGestureRecognizer) {
        let scroll = webView.scrollView
        let delta = pan.translation(in: scroll)
        switch pan.state {
        case .began:
            let bottom = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
            let position = document?.position
            endPanArmed = attached && hasCommittedDocument && document?.kind == .reader &&
                position != nil && position?.page == document?.count &&
                pan.numberOfTouches == 1 && !scroll.isZooming && !scroll.isZoomBouncing &&
                scroll.contentOffset.y >= bottom - 2 && delta.y <= 0
        case .changed:
            if pan.numberOfTouches != 1 || scroll.isZooming || delta.y > 0 { endPanArmed = false }
        case .ended:
            let advance = endPanArmed && delta.y < -55 && -delta.y > abs(delta.x) * 1.3
            endPanArmed = false
            if advance { advanceChapter() }
        default:
            endPanArmed = false
        }
    }

    func loadComments() {
        guard document?.kind == .album else { return }
        Task { _ = try? await evaluate("void window.jmReader?.loadComments()") }
    }

    override func began() {
        cancelTimeout()
        endAgeRequest()
        clearReaderNotice()
        failure = nil
        readerControlsVisible = false
        if !loadingMore { document = nil }
        startedReading = false
    }

    override func committed() {
        if let url = webView.url { requestedURL = url }
        awaitContent()
    }
    override func failed(_ description: String) {
        cancelTimeout()
        showingVerification = false
        document = nil
        failure = description
    }

    private func cancelTimeout() {
        contentTimeout?.cancel()
        contentTimeout = nil
    }

    private func awaitContent() {
        guard attached, contentTimeout == nil else { return }
        contentTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self else { return }
            self.failure = "暂时读不到这个页面的漫画内容，请重新载入。"
            self.contentTimeout = nil
        }
    }

    func jump(to page: Int) {
        guard page >= 1, page <= document?.count ?? 0 else { return }
        Task { _ = try? await evaluate("window.jmReader?.jump(\(page))") }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard attached, hasCommittedDocument, message.frameInfo.isMainFrame,
              let json = message.body as? String,
              var incoming = try? JSONDecoder().decode(ComicDocument.self, from: Data(json.utf8)),
              site.allows(incoming.url), incoming.url == webView.url else { return }
        if incoming.kind == .readerTap {
            if document?.kind == .reader { readerControlsVisible.toggle() }
            return
        }
        if incoming.kind != .age { endAgeRequest() }
        if incoming.kind == .pending {
            awaitContent()
            if loadingMore && document?.kind == .listing { return }
        } else {
            cancelTimeout()
            failure = nil
        }
        if incoming.kind == .verification {
            if !offeredVerification { showingVerification = true }
            offeredVerification = true
        } else if incoming.kind != .pending {
            offeredVerification = false
            showingVerification = false
        }
        switch incoming.kind {
        case .listing, .empty:
            restoreSelections(in: &incoming)
            if incoming.kind == .empty, !loadingMore, let fallbackSearchURL {
                replaceListing(with: fallbackSearchURL)
                return
            }
            fallbackSearchURL = nil
            let page = incoming.controls?.currentPage ?? 1
            var seen = Set(precedingBooks.map(\.id))
            let books = (incoming.books ?? []).filter { $0.number(in: "album") != nil && seen.insert($0.id).inserted }
            for book in books { pageNumbers[book.url] = page }
            incoming.books = precedingBooks + books
            visitedPages.insert(incoming.url)
            if incoming.next.map(visitedPages.contains) == true || (books.isEmpty && !precedingBooks.isEmpty) {
                incoming.next = nil
            }
            loadingMore = false
        case .album:
            let link = ComicLink(url: incoming.url, name: incoming.title ?? "漫画")
            guard link.number(in: "album") != nil else { return }
            let original = entryBook?.id == link.id ? entryBook : nil
            let pinned = original?.sourcePoster
            book = ComicLink(url: link.url, name: link.name, cover: pinned ?? incoming.details?.cover,
                             listedCover: pinned == nil ? nil : original?.listedCover)
            chapters = (incoming.chapters ?? []).filter { $0.number(in: "photo") != nil }
            if let resumeChapter {
                self.resumeChapter = nil
                if let chapter = chapters.first(where: { $0.id == resumeChapter.id }) {
                    visit(chapter.readerURL)
                    return
                }
            }
        case .reader:
            let link = ComicLink(url: incoming.url, name: "")
            if let id = link.number(in: "photo"), let book,
               let chapter = chapters.first(where: { $0.id == id }), let library {
                if !startedReading {
                    startedReading = true
                    let saved = library.comicResume(book)
                    let target = saved?.chapter.id == chapter.id && startAtFirstPageID != chapter.id ? saved?.position : nil
                    startAtFirstPageID = nil
                    let js = "window.jmReader?.start(\(target?.page ?? 1), \(target?.fraction ?? 0))"
                    Task { _ = try? await evaluate(js) }
                } else if incoming.tracking == true, let position = incoming.position,
                          position.page > 0, position.page <= incoming.count ?? 0,
                          position.fraction.isFinite, (0...1).contains(position.fraction) {
                    library.recordComic(ComicBookmark(book: book, chapter: chapter, position: position))
                }
            }
        case .pending, .age, .verification, .readerTap: break
        }
        document = incoming
        if incoming.kind == .age && ageMessage == nil { confirmAge() }
    }
}
