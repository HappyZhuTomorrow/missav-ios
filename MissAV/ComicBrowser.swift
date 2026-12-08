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
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: ComicSession
    @State private var showingComments = false
    @State private var scrubPage: Double?
    @State private var declinedAge = false
    let title: String
    let homeSite: Binding<Site>?
    let openedFromAlbum: Bool

    init(_ url: URL, title: String, bookmark: ComicBookmark? = nil, book: ComicLink? = nil,
         chapters: [ComicLink] = [], homeSite: Binding<Site>? = nil) {
        _session = StateObject(wrappedValue: ComicSession(url: url, book: book ?? bookmark?.book,
                                                        chapters: bookmark.map { [$0.chapter] } ?? chapters))
        self.title = title
        self.homeSite = homeSite
        openedFromAlbum = bookmark == nil && !chapters.isEmpty
    }

    var body: some View {
        let reading = session.document?.kind == .reader
        ZStack {
            ink.ignoresSafeArea()
            if !session.showingVerification {
                SiteView(webView: session.webView)
                    .opacity(reading ? 1 : 0).allowsHitTesting(reading).accessibilityHidden(!reading)
                    .ignoresSafeArea(.container, edges: reading ? .vertical : [])
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: reading)
                    .accessibilityAction(named: Text("切换阅读工具栏")) { session.readerControlsVisible.toggle() }
            }
            if let error = session.failure {
                LoadError(message: error, retry: session.retry).background(ink)
            } else {
                switch session.document?.kind {
                case .listing:
                    if let doc = session.document { listing(doc) }
                case .album:
                    if let book = session.book { album(book) }
                case .age:
                    ContentUnavailableView {
                        Label(declinedAge ? "已离开漫画" : "年龄确认", systemImage: "person.crop.circle")
                    } description: {
                        Text(session.ageMessage ?? "禁漫天堂仅向年满 18 岁的访客开放。")
                    } actions: {
                        if !declinedAge {
                            if session.confirmingAge { ProgressView("正在进入") }
                            else { Button("我已满 18 岁，进入", action: session.confirmAge).buttonStyle(.borderedProminent) }
                            Button("离开") { declinedAge = true; dismiss() }
                        }
                    }
                case .verification:
                    if !session.showingVerification {
                        ContentUnavailableView {
                            Label("网站安全检查", systemImage: "checkmark.shield")
                        } actions: {
                            Button("打开站点验证") { session.showingVerification = true }.buttonStyle(.borderedProminent)
                        }
                    }
                case .empty:
                    ContentUnavailableView("没有找到漫画", systemImage: "books.vertical")
                case .reader, .readerTap: EmptyView()
                default:
                    ProgressView("正在读取漫画").frame(maxWidth: .infinity, maxHeight: .infinity).background(ink)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: session.document?.kind)
        .overlay(alignment: .top) {
            if reading && session.readerControlsVisible {
                HStack {
                    Button("返回", systemImage: "chevron.backward") { dismiss() }.labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                    Text(navigationTitle).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
                    Button("刷新", systemImage: "arrow.clockwise", action: session.retry).labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }.padding(.horizontal).background(.regularMaterial)
                 .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if session.readerControlsVisible, let doc = session.document, doc.kind == .reader, let count = doc.count, count > 0 {
                readerBar(doc, count: count)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: session.readerControlsVisible)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(reading ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(reading)
        .toolbar {
            if let homeSite {
                ToolbarItem(placement: .principal) { SitePicker(site: homeSite) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("刷新", systemImage: "arrow.clockwise") { declinedAge = false; session.retry() }
            }
        }
        .toolbar(session.document?.kind == .reader ? .hidden : .automatic, for: .tabBar)
        .onAppear { session.activate(library) }
        .onDisappear { if !session.showingVerification { session.deactivate() } }
        .onChange(of: session.document?.url) { _, _ in scrubPage = nil }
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
                        NavigationLink(value: LibraryRoute.comicAlbum(book)) {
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
                    NavigationLink("下一页", value: LibraryRoute.comicCategory(CatalogLink(name: title, url: next)))
                        .buttonStyle(.bordered)
                }
            }.padding().frame(maxWidth: 1040).frame(maxWidth: .infinity)
        }.background(ink)
    }

    private func album(_ book: ComicLink) -> some View {
        let saved = library.comicResume(book)
        let resume = saved.flatMap { mark in session.chapters.first { $0.id == mark.chapter.id } }
        let details = session.document?.details
        return List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    Color.secondary.opacity(0.12)
                        .frame(width: 100, height: 140)
                        .overlay {
                            AsyncImage(url: book.cover) { phase in
                                if let image = phase.image { image.resizable().scaledToFit() }
                                else { Image(systemName: "book.closed").foregroundStyle(.secondary) }
                            }
                        }.clipShape(.rect(cornerRadius: 8)).accessibilityLabel("作品封面")
                    VStack(alignment: .leading, spacing: 8) {
                        Text(book.name).font(.title3.bold())
                        Text("JM\(book.id)").font(.subheadline.monospacedDigit()).textSelection(.enabled)
                        Text("作者　" + (details?.authors.joined(separator: "、").nonEmpty ?? "未标注"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4)
                LabeledContent("标签", value: details?.tags.joined(separator: " · ").nonEmpty ?? "未标注")
                if let chapter = resume ?? session.chapters.first {
                    NavigationLink(resume != nil ? "继续阅读 · \(saved?.label ?? "")" : "开始阅读",
                                   value: LibraryRoute.comicChapter(book, session.chapters, chapter))
                }
                Button(library.comicFavorites.contains { $0.id == book.id } ? "取消收藏" : "收藏漫画") {
                    library.toggleComic(book)
                }
            }
            Section("简介") {
                Text(details?.synopsis.nonEmpty ?? "暂无简介").font(.body).textSelection(.enabled)
            }
            Section {
                Picker("作品内容", selection: $showingComments) {
                    Text("章节 · \(session.chapters.count)").tag(false)
                    Text("评论").tag(true)
                }.pickerStyle(.segmented)
                if showingComments, let details {
                    ForEach(details.comments) { comment in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(comment.author.nonEmpty ?? "访客").font(.subheadline.bold())
                                Spacer()
                                Text(comment.date).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(comment.body).textSelection(.enabled)
                        }
                    }
                    switch details.commentState {
                    case "loading": ProgressView("正在读取评论")
                    case "error": Button("评论读取失败，点此重试", action: session.loadComments)
                    case "idle": ProgressView("正在读取评论").onAppear(perform: session.loadComments)
                    default:
                        if details.comments.isEmpty { Text("暂无评论").foregroundStyle(.secondary) }
                        else if details.moreComments { Button("查看更多评论", action: session.loadComments) }
                    }
                } else {
                    ForEach(session.chapters) { chapter in
                        NavigationLink(chapter.name, value: LibraryRoute.comicChapter(book, session.chapters, chapter))
                    }
                }
            }
        }.scrollContentBackground(.hidden).background(ink)
    }

    private func readerBar(_ doc: ComicDocument, count: Int) -> some View {
        let id = ComicLink(url: doc.url, name: "").number(in: "photo")
        let index = session.chapters.firstIndex { $0.id == id }
        let current = min(count, max(1, doc.position?.page ?? 1))
        return VStack(spacing: 5) {
            HStack {
                Menu {
                    if openedFromAlbum { Button("作品目录") { dismiss() } }
                    else if let book = session.book { NavigationLink("作品目录", value: LibraryRoute.comicAlbum(book)) }
                    ForEach(session.chapters) { chapter in
                        Button(chapter.name) { if chapter.id != id { session.visit(chapter.readerURL) } }
                    }
                } label: { Label("选章", systemImage: "list.bullet") }
                Spacer()
                Text("第 \(Int(scrubPage ?? Double(current))) / \(count) 页").monospacedDigit()
                Spacer()
                if let index, session.chapters.indices.contains(index + 1) {
                    Button("下一话") { session.visit(session.chapters[index + 1].readerURL) }
                } else if openedFromAlbum {
                    Button("目录") { dismiss() }
                } else if let book = session.book {
                    NavigationLink("目录", value: LibraryRoute.comicAlbum(book))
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

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
