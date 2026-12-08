import SwiftUI

struct ComicDiscoverView: View {
    private let categories = [
        ("同人志", "doujin", "pencil.and.outline"),
        ("单行本", "single", "book.closed"),
        ("短篇", "short", "doc.text"),
        ("韩漫", "hanman", "rectangle.portrait"),
        ("美漫", "meiman", "square.grid.2x2"),
        ("其他漫画", "another", "books.vertical")
    ]

    var body: some View {
        let albums = Site.jmcomic.home.appending(component: "albums")
        List {
            Section {
                category("全部作品", url: albums, icon: "square.grid.3x3")
            }
            Section("分类浏览") {
                ForEach(categories, id: \.1) { name, path, icon in
                    category(name, url: albums.appending(component: path), icon: icon)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("发现")
    }

    private func category(_ name: String, url: URL, icon: String) -> some View {
        NavigationLink(value: LibraryRoute.comicCategory(CatalogLink(name: name, url: url))) {
            Label(name, systemImage: icon)
        }
    }
}

struct ComicBrowser: View {
    @EnvironmentObject private var library: FilmLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openReader) private var openReader
    @StateObject private var session: ComicSession
    @State private var choosingChapter = false
    @State private var scrubPage: Double?
    let title: String
    let homeSite: Binding<Site>?
    let closeReader: (() -> Void)?
    let showReaderAlbum: ((ComicLink) -> Void)?

    init(_ url: URL, title: String, bookmark: ComicBookmark? = nil, book: ComicLink? = nil,
         chapters: [ComicLink] = [], homeSite: Binding<Site>? = nil, fallback: URL? = nil,
         closeReader: (() -> Void)? = nil, showReaderAlbum: ((ComicLink) -> Void)? = nil) {
        _session = StateObject(wrappedValue: ComicSession(url: bookmark?.book.url ?? url, book: book ?? bookmark?.book,
                                                        chapters: chapters, resumeChapter: bookmark?.chapter, fallback: fallback))
        self.title = title
        self.homeSite = homeSite
        self.closeReader = closeReader
        self.showReaderAlbum = showReaderAlbum
    }

    var body: some View {
        let reading = session.document?.kind == .reader
        ZStack {
            ink.ignoresSafeArea()
            if !session.showingVerification {
                SiteView(webView: session.webView)
                    .accessibilityIdentifier(reading ? "comicReaderPages" : "comicSource")
                    .opacity(reading ? 1 : 0).allowsHitTesting(reading).accessibilityHidden(!reading)
                    .ignoresSafeArea(.container, edges: reading ? .vertical : [])
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: reading)
                    .accessibilityAction(named: Text("切换阅读工具栏")) { session.readerControlsVisible.toggle() }
            }
            if let error = session.failure {
                LoadError(message: error, retry: session.retry).background(ink)
            } else {
                switch session.document?.kind {
                case .listing, .empty:
                    if let doc = session.document { listing(doc) }
                case .album:
                    if let book = session.book {
                        if let closeReader {
                            ProgressView().onAppear {
                                if let showReaderAlbum { showReaderAlbum(book) }
                                else { closeReader() }
                            }
                        } else { ComicAlbumDetail(book: book, session: session) }
                    }
                case .age:
                    if let message = session.ageMessage {
                        LoadError(message: message, retry: session.retry)
                    } else { ProgressView("正在进入漫画") }
                case .verification:
                    if !session.showingVerification {
                        ContentUnavailableView {
                            Label("网站安全检查", systemImage: "checkmark.shield")
                        } actions: {
                            Button("打开站点验证") { session.showingVerification = true }.buttonStyle(.borderedProminent)
                        }
                    }
                case .reader, .readerTap: EmptyView()
                default:
                    ProgressView("正在读取漫画").frame(maxWidth: .infinity, maxHeight: .infinity).background(ink)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: session.document?.kind)
        .overlay(alignment: .bottom) {
            if session.readerControlsVisible, let doc = session.document, doc.kind == .reader, let count = doc.count, count > 0 {
                readerBar(doc, count: count)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            if reading && session.atLatestChapter {
                Text("已是最新章节").font(.callout.weight(.medium))
                    .padding(.horizontal, 18).padding(.vertical, 10).background(.regularMaterial, in: .capsule)
                    .allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: session.atLatestChapter)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: session.readerControlsVisible)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(reading && !session.readerControlsVisible ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(reading && !session.readerControlsVisible)
        .toolbar {
            if let closeReader {
                ToolbarItem(placement: .topBarLeading) {
                    Button("返回", systemImage: "chevron.backward", action: closeReader)
                        .labelStyle(.iconOnly).tint(.primary)
                }
            }
            if let homeSite {
                ToolbarItem(placement: .principal) { SitePicker(site: homeSite) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("刷新", systemImage: "arrow.clockwise", action: session.retry)
            }
        }
        .toolbar(closeReader != nil ? .hidden : (session.document?.kind == .album ? .visible : .automatic), for: .tabBar)
        .onAppear { session.activate(library) }
        .onDisappear { if !session.showingVerification { session.deactivate() } }
        .onChange(of: session.document?.url) { _, _ in scrubPage = nil; choosingChapter = false }
        .sheet(isPresented: $choosingChapter) {
            ChapterSheet(chapters: session.chapters, currentID: currentChapter?.id) { chapter in
                choosingChapter = false
                if chapter.id != currentChapter?.id { session.visit(chapter.readerURL) }
            }
        }
        .sheet(isPresented: $session.showingVerification) {
            NavigationStack {
                SiteView(webView: session.webView)
                    .navigationTitle("网站安全检查").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("关闭") { session.showingVerification = false } }
                    }
            }
        }
    }

    private var currentChapter: ComicLink? {
        session.currentChapterIndex.map { session.chapters[$0] }
    }

    private var navigationTitle: String {
        if let doc = session.document {
            if doc.kind == .reader {
                return currentChapter?.name ?? session.book?.name ?? "阅读"
            }
            if doc.kind == .album { return "漫画详情" }
            if doc.kind == .verification { return "站点验证" }
        }
        return title
    }

    private func listing(_ doc: ComicDocument) -> some View {
        ListingScroll(controls: doc.controls, visiblePage: session.visiblePage,
                      sort: session.choose,
                      jump: { if let url = doc.controls?.url(forPage: $0) { session.replaceListing(with: url) } }) {
            VStack(alignment: .leading, spacing: 18) {
                if homeSite != nil, doc.url.path == session.entry.path, library.remembersHistory, let last = library.comicHistory.first {
                    Button { openReader(.resume(last)) } label: {
                        VStack(alignment: .leading) {
                            Label("继续阅读", systemImage: "bookmark").font(.headline)
                            Text(last.book.name).lineLimit(1)
                            Text(last.label).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.bordered)
                }
                if homeSite != nil, doc.url.path == session.entry.path {
                    Text("禁漫天堂首页作品").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                }
                if let random = doc.random, Site.jmcomic.allows(random) {
                    let id = ComicLink(url: random, name: "").number(in: "album")
                    let listed = doc.books?.first { $0.id == id }
                    NavigationLink(value: listed.map(LibraryRoute.comicAlbum) ?? .randomComic(random)) {
                        Label("随便看", systemImage: "shuffle")
                    }.buttonStyle(.bordered)
                }
                if doc.kind == .empty && (doc.books ?? []).isEmpty {
                    ContentUnavailableView("没有找到漫画", systemImage: "books.vertical")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 200), spacing: 12, alignment: .top)], spacing: 18) {
                    ForEach(doc.books ?? []) { book in
                        NavigationLink(value: LibraryRoute.comicAlbum(book)) {
                            ComicCard(book: book)
                        }.buttonStyle(.plain).id(book.url)
                    }
                }.scrollTargetLayout()
                if session.loadingMore {
                    ProgressView("正在载入更多").frame(maxWidth: .infinity)
                } else if let next = doc.next, Site.jmcomic.allows(next) {
                    Color.clear.frame(height: 36).accessibilityHidden(true)
                        .onScrollVisibilityChange(threshold: 0.05) { if $0 { session.loadMore() } }.id(next)
                }
            }
        }.background(ink)
    }


    private func readerBar(_ doc: ComicDocument, count: Int) -> some View {
        let index = session.currentChapterIndex
        let current = min(count, max(1, doc.position?.page ?? 1))
        return VStack(spacing: 5) {
            HStack {
                Button {
                    choosingChapter = true
                } label: { Label("选章", systemImage: "list.bullet") }
                Spacer()
                Text("第 \(Int(scrubPage ?? Double(current))) / \(count) 页").monospacedDigit()
                Spacer()
                if let index, session.chapters.indices.contains(index + 1) {
                    if let showReaderAlbum, let book = session.book {
                        Button("目录") { showReaderAlbum(book) }
                    }
                    Button("下一话", action: session.advanceChapter)
                } else if let showReaderAlbum, let book = session.book {
                    Button("目录") { showReaderAlbum(book) }
                } else if let closeReader {
                    Button("目录", action: closeReader)
                }
            }
            if count > 1 {
                Slider(value: Binding(get: { scrubPage ?? Double(current) }, set: { scrubPage = $0.rounded() }),
                       in: 1...Double(count), step: 1) { Text("阅读页码") } onEditingChanged: { editing in
                    if !editing, let target = scrubPage {
                        session.jump(to: min(count, Int(target)))
                        scrubPage = nil
                    }
                }
                .accessibilityValue("第 \(current) 页，共 \(count) 页")
                .accessibilityAdjustableAction { direction in
                    session.jump(to: min(count, max(1, current + (direction == .increment ? 1 : -1))))
                }
            }
        }.padding(.horizontal).padding(.vertical, 9).background(.regularMaterial)
    }
}
