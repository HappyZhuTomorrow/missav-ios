import SwiftUI

struct ComicBrowser: View {
    @EnvironmentObject private var library: FilmLibrary
    @StateObject private var session: ComicSession
    @State private var jumpPage = 1
    @State private var showPages = false
    let title: String
    let isHome: Bool

    init(_ url: URL, title: String, bookmark: ComicBookmark? = nil, isHome: Bool = false) {
        _session = StateObject(wrappedValue: ComicSession(url: url, bookmark: bookmark))
        self.title = title
        self.isHome = isHome
    }

    var body: some View {
        ZStack {
            // Keep the same WebKit document mounted while switching to the native catalog or back to verification.
            let native = session.document?.kind == .listing || session.document?.kind == .album
            SiteView(webView: session.webView)
                .opacity(native ? 0 : 1).allowsHitTesting(!native).accessibilityHidden(native)
            if let error = session.failure {
                LoadError(message: error) { session.visit(session.webView.url ?? session.entry) }.background(ink)
            } else if let doc = session.document {
                if doc.kind == .listing { listing(doc) }
                if doc.kind == .album, let book = session.book { album(book) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let doc = session.document, doc.kind == .reader, let count = doc.count, count > 0 {
                readerBar(doc, count: count)
            }
        }
        .navigationTitle(session.document?.kind == .album ? session.book?.name ?? title : title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(session.canGoBack)
        .toolbar {
            if session.canGoBack {
                ToolbarItem(placement: .topBarLeading) {
                    Button("返回", systemImage: "chevron.backward") { session.webView.goBack() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("刷新", systemImage: "arrow.clockwise") {
                    if session.webView.url != nil { session.webView.reload() } else { session.open() }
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

    private func listing(_ doc: ComicDocument) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if isHome, doc.url.path == session.entry.path, library.remembersHistory, let last = library.comicHistory.first {
                    NavigationLink(value: LibraryRoute.comic(last.chapter.readerURL, last)) {
                        VStack(alignment: .leading) {
                            Label("继续阅读", systemImage: "bookmark").font(.headline)
                            Text(last.book.name).lineLimit(1)
                            Text(last.label).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.bordered)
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
