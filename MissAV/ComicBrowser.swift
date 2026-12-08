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
    @StateObject private var session: ComicSession
    @State private var jumpPage = 1
    @State private var showPages = false
    let title: String
    let homeSite: Binding<Site>?

    init(_ url: URL, title: String, bookmark: ComicBookmark? = nil, homeSite: Binding<Site>? = nil) {
        _session = StateObject(wrappedValue: ComicSession(url: url, bookmark: bookmark))
        self.title = title
        self.homeSite = homeSite
    }

    var body: some View {
        ZStack {
            ink.ignoresSafeArea()
            let showWebSurface = session.document?.kind == .reader || session.showingVerification
            SiteView(webView: session.webView)
                .opacity(showWebSurface ? 1 : 0).allowsHitTesting(showWebSurface).accessibilityHidden(!showWebSurface)
            if let error = session.failure {
                LoadError(message: error, retry: session.retry).background(ink)
            } else {
                switch session.document?.kind {
                case .listing:
                    if let doc = session.document { listing(doc) }
                case .album:
                    if let book = session.book { album(book) }
                case .verification:
                    if !session.showingVerification {
                        ContentUnavailableView {
                            Label("需要站点验证", systemImage: "person.badge.shield.checkmark")
                        } actions: {
                            Button("打开站点验证") { session.showingVerification = true }.buttonStyle(.borderedProminent)
                        }
                    }
                case .empty:
                    ContentUnavailableView("没有找到漫画", systemImage: "books.vertical")
                case .reader: EmptyView()
                default:
                    ProgressView("正在读取漫画").frame(maxWidth: .infinity, maxHeight: .infinity).background(ink)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let doc = session.document, doc.kind == .reader, let count = doc.count, count > 0 {
                readerBar(doc, count: count)
            }
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(session.canGoBack)
        .toolbar {
            if let homeSite, !session.canGoBack, session.document?.kind != .reader, session.document?.kind != .verification {
                ToolbarItem(placement: .principal) { SitePicker(site: homeSite) }
            }
            if session.canGoBack {
                ToolbarItem(placement: .topBarLeading) {
                    Button("返回", systemImage: "chevron.backward") { session.webView.goBack() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if session.showingVerification {
                    Button("关闭验证") { session.showingVerification = false }
                } else {
                    Button("刷新", systemImage: "arrow.clockwise", action: session.retry)
                }
            }
        }
        .toolbar(session.document?.kind == .reader ? .hidden : .automatic, for: .tabBar)
        .onAppear { session.activate(library) }
        .onDisappear { session.deactivate() }
        .sheet(isPresented: $showPages) {
            if let count = session.document?.count, count > 0 {
                VStack {
                    Picker("页码", selection: $jumpPage) {
                        ForEach(1...count, id: \.self) { n in Text("第 \(n) 页").tag(n) }
                    }.pickerStyle(.wheel)
                    Button("跳到第 \(jumpPage) 页") { session.jump(to: jumpPage); showPages = false }
                        .buttonStyle(.borderedProminent)
                }.presentationDetents([.height(290)])
            }
        }
    }

    private var navigationTitle: String {
        if let doc = session.document {
            if doc.kind == .reader {
                let id = ComicLink(url: doc.url, name: "").number(in: "photo")
                return session.chapters.first { $0.id == id }?.name ?? session.book?.name ?? "阅读"
            }
            if doc.kind == .album { return session.book?.name ?? title }
            if doc.kind == .verification { return "站点验证" }
        }
        return title
    }

    private func listing(_ doc: ComicDocument) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if homeSite != nil, doc.url.path == session.entry.path, library.remembersHistory, let last = library.comicHistory.first {
                    NavigationLink(value: LibraryRoute.comic(last.chapter.readerURL, last)) {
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 200), spacing: 12, alignment: .top)], spacing: 18) {
                    ForEach(doc.books ?? []) { book in
                        Button { session.visitBook(book) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.secondary.opacity(0.15).aspectRatio(3.0/4.0, contentMode: .fit)
                                    .overlay {
                                        AsyncImage(url: book.cover) { phase in
                                            if let image = phase.image { image.resizable().scaledToFill() }
                                            else { Image(systemName: "book.closed").foregroundStyle(.secondary) }
                                        }
                                    }.clipShape(.rect(cornerRadius: 8))
                                Text(book.name).font(.subheadline).lineLimit(3)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                if let next = doc.next, Site.jmcomic.allows(next), next != doc.url {
                    Button("下一页") { session.visit(next) }.buttonStyle(.bordered)
                }
            }.padding().frame(maxWidth: 1040).frame(maxWidth: .infinity)
        }.background(ink)
    }

    private func album(_ book: ComicLink) -> some View {
        let saved = library.comicResume(book)
        let resume = saved.flatMap { mark in session.chapters.first { $0.id == mark.chapter.id } }
        return List {
            Section {
                Text(book.name).font(.title2.bold())
                if let chapter = resume ?? session.chapters.first {
                    Button(resume != nil ? "继续阅读 · \(saved?.label ?? "")" : "开始阅读") {
                        session.visit(chapter.readerURL)
                    }
                }
                Button(library.comicFavorites.contains { $0.id == book.id } ? "取消收藏" : "收藏漫画") {
                    library.toggleComic(book)
                }
            }
            Section("章节 · \(session.chapters.count)") {
                ForEach(session.chapters) { chapter in
                    Button(chapter.name) { session.visit(chapter.readerURL) }
                }
            }
        }.scrollContentBackground(.hidden).background(ink)
    }

    private func readerBar(_ doc: ComicDocument, count: Int) -> some View {
        let id = ComicLink(url: doc.url, name: "").number(in: "photo")
        let index = session.chapters.firstIndex { $0.id == id }
        return HStack {
            Menu {
                if let book = session.book { Button("作品目录") { session.visit(book.url) } }
                ForEach(session.chapters) { chapter in
                    Button(chapter.name) { session.visit(chapter.readerURL) }
                }
            } label: { Label("选章", systemImage: "list.bullet") }
            Spacer()
            Button("第 \(doc.position?.page ?? 1) / \(count) 页") {
                jumpPage = min(doc.position?.page ?? 1, count)
                showPages = true
            }.monospacedDigit()
            Spacer()
            if let index, session.chapters.indices.contains(index + 1) {
                Button("下一话") { session.visit(session.chapters[index + 1].readerURL) }
            } else if let book = session.book {
                Button("目录") { session.visit(book.url) }
            }
        }.padding(.horizontal).padding(.vertical, 9).background(.bar)
    }
}
