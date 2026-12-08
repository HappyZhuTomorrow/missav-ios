import SwiftUI
import WebKit

struct LibrarySearchTab: View {
    let homeCatalog: Catalog?
    @EnvironmentObject private var library: FilmLibrary
    @AppStorage("library.searchScope") private var scope = "all"
    @State private var query = ""
    @State private var submitted: String?
    @State private var restoreQuery: String?
    @State private var clearHistory = false

    private var selected: Site? { Site(rawValue: scope) }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var directBook: ComicLink? {
        directBook(for: term)
    }

    private func directBook(for term: String) -> ComicLink? {
        guard selected == .jmcomic, !term.isEmpty, term.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = Int(term), number > 0 else { return nil }
        return ComicLink(url: Site.jmcomic.home.appending(component: "album").appending(component: String(number)),
                         name: "JM\(number)")
    }

    var body: some View {
        LibraryPage { push in
            VStack(spacing: 0) {
                SiteScopePicker(title: "搜索范围", selection: Binding(get: { selected }, set: { scope = $0?.rawValue ?? "all" }))
                Group {
                    if term.isEmpty { recent { submit($0, push: push) } }
                    else if let directBook {
                        Button { submit(term, push: push) } label: {
                            Label("打开漫画 \(directBook.name)", systemImage: "book")
                        }.buttonStyle(.glassProminent)
                    } else if submitted == term {
                        if let selected {
                            SiteSearchResults(site: selected, keyword: term, script: library.searchScript,
                                              homeCatalog: homeCatalog, openDetail: { open(.detail($0), push: push) })
                                .id(SearchKey(site: selected, term: term, script: library.searchScript))
                        } else {
                            AllSiteResults(keyword: term, script: library.searchScript, homeCatalog: homeCatalog,
                                           open: { open($0, push: push) })
                                .id(SearchKey(site: nil, term: term, script: library.searchScript))
                        }
                    } else { suggestions(push: push) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("搜索").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: selected == .jmcomic ? "漫画名、作者或数字 ID" : "搜索作品名或编号")
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .onSubmit(of: .search) { submit(query, push: push) }
            .onAppear { if let restoreQuery { query = restoreQuery; self.restoreQuery = nil } }
            .scrollDismissesKeyboard(.interactively)
            .confirmationDialog("清空本机搜索历史？", isPresented: $clearHistory, titleVisibility: .visible) {
                Button("清空搜索历史", role: .destructive) { library.clearSearchHistory() }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func open(_ route: LibraryRoute, push: (LibraryRoute) -> Void) {
        restoreQuery = query
        push(route)
    }

    private func submit(_ input: String, push: (LibraryRoute) -> Void) {
        let keyword = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        query = keyword
        library.recordSearch(keyword)
        if let book = directBook(for: keyword) { open(.comicAlbum(book), push: push) }
        else { submitted = keyword }
    }

    @ViewBuilder private func recent(search: @escaping (String) -> Void) -> some View {
        if library.searchHistory.isEmpty {
            ContentUnavailableView("搜索作品", systemImage: "magnifyingglass")
        } else {
            List {
                Section {
                    ForEach(library.searchHistory, id: \.self) { word in
                        Button { search(word) } label: { Label(word, systemImage: "clock.arrow.circlepath") }
                            .buttonStyle(.plain)
                            .swipeActions { Button("删除", role: .destructive) { library.removeSearch(word) } }
                    }
                } header: {
                    HStack { Text("搜索历史"); Spacer(); Button("清空") { clearHistory = true } }
                }
            }.scrollContentBackground(.hidden)
        }
    }

    private func suggestions(push: @escaping (LibraryRoute) -> Void) -> some View {
        let forms = library.searchScript.terms(for: term)
        let keywords = [term, forms.first, forms.fallback].compactMap { $0 }
        func matches(_ text: String) -> Bool { keywords.contains { text.localizedCaseInsensitiveContains($0) } }
        var filmIDs = Set<String>(), bookIDs = Set<String>()
        let films = ((homeCatalog?.films ?? []) + library.history.map(\.film) + library.favorites).filter {
            (selected == nil || $0.site == selected) && matches($0.title + " " + $0.code) && filmIDs.insert($0.libraryKey).inserted
        }
        let books = (library.comicHistory.map(\.book) + library.comicFavorites).filter {
            (selected == nil || selected == .jmcomic) && matches($0.name + " JM" + $0.id) && bookIDs.insert($0.id).inserted
        }
        return List {
            Button { submit(term, push: push) } label: {
                Label("搜索「\(term)」", systemImage: "magnifyingglass")
            }
            if !books.isEmpty || !films.isEmpty {
                Section("本机匹配") {
                    ForEach(books) { book in
                        Button { open(.comicAlbum(book), push: push) } label: { Label(book.name, systemImage: "book") }
                    }
                    ForEach(films) { film in
                        Button { open(.detail(film), push: push) } label: { Label(film.title, systemImage: "film") }
                    }
                }.buttonStyle(.plain)
            }
        }.scrollContentBackground(.hidden)
    }
}

private struct SearchKey: Hashable {
    let site: Site?
    let term: String
    let script: SearchScript
}

@MainActor
private struct SearchAddresses {
    let first: URL
    let fallback: URL?

    init(site: Site, keyword: String, script: SearchScript, home: Catalog?) {
        let terms = script.terms(for: keyword)
        func address(_ word: String) -> URL {
            if let home, home.site == site { return home.searchURL(for: word) }
            return site.searchURL(for: word)
        }
        first = address(terms.first)
        fallback = terms.fallback.map(address)
    }
}

struct SiteSearchResults: View {
    let site: Site
    let keyword: String
    let script: SearchScript
    var homeCatalog: Catalog? = nil
    let openDetail: (Film) -> Void

    var body: some View {
        let addresses = SearchAddresses(site: site, keyword: keyword, script: script, home: homeCatalog)
        if site == .jmcomic {
            ComicBrowser(addresses.first, title: "搜索", fallback: addresses.fallback)
        } else {
            VideoSearchResults(addresses: addresses, openDetail: openDetail).navigationTitle(site.title)
        }
    }
}

private struct VideoSearchResults: View {
    @StateObject private var catalog: Catalog
    let openDetail: (Film) -> Void

    init(addresses: SearchAddresses, openDetail: @escaping (Film) -> Void) {
        _catalog = StateObject(wrappedValue: Catalog(url: addresses.first, fallbackSearchURL: addresses.fallback))
        self.openDetail = openDetail
    }

    var body: some View { ListingResults(catalog: catalog, openDetail: openDetail) }
}

private struct AllSiteResults: View {
    let keyword: String
    let script: SearchScript
    let homeCatalog: Catalog?
    let open: (LibraryRoute) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ForEach(Site.allCases, id: \.self) { site in
                    let urls = SearchAddresses(site: site, keyword: keyword, script: script, home: homeCatalog)
                    let more = { open(.searchResults(site, keyword)) }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(site.title).font(.title3.bold())
                            Spacer()
                            Button("查看全部", action: more).font(.subheadline)
                                .accessibilityLabel("查看全部" + site.title + "结果")
                        }
                        if site == .jmcomic {
                            ComicSearchPreview(urls: urls, open: open)
                        } else {
                            VideoSearchPreview(urls: urls, open: open)
                        }
                    }
                }
            }.padding().frame(maxWidth: 900).frame(maxWidth: .infinity)
        }
    }
}

private struct VideoSearchPreview: View {
    @StateObject private var catalog: Catalog
    @State private var verifying = false
    let open: (LibraryRoute) -> Void

    init(urls: SearchAddresses, open: @escaping (LibraryRoute) -> Void) {
        _catalog = StateObject(wrappedValue: Catalog(url: urls.first, fallbackSearchURL: urls.fallback))
        self.open = open
    }

    var body: some View {
        Group {
            switch catalog.state {
            case .loading: ProgressView()
            case .website: Button("打开站点验证") { verifying = true }
            case .error(let message): LoadError(message: message, retry: catalog.open)
            case .ready:
                if catalog.films.isEmpty { Text("没有找到影片").foregroundStyle(.secondary) }
                else { FilmGrid(films: Array(catalog.films.prefix(4))) { open(.detail($0)) } }
            }
        }.onAppear { catalog.activate() }.onDisappear { catalog.deactivate() }
        .onChange(of: catalog.requiresVerification) { _, needed in if !needed { verifying = false } }
        .sheet(isPresented: $verifying) {
            SearchVerificationSheet(webView: catalog.webView)
                .onAppear { catalog.activate(.verification) }
                .onDisappear { catalog.deactivate(.verification) }
        }
    }
}

private struct ComicSearchPreview: View {
    @EnvironmentObject private var library: FilmLibrary
    @StateObject private var session: ComicSession
    @State private var verifying = false
    let open: (LibraryRoute) -> Void

    init(urls: SearchAddresses, open: @escaping (LibraryRoute) -> Void) {
        _session = StateObject(wrappedValue: ComicSession(url: urls.first, book: nil, chapters: [], fallback: urls.fallback))
        self.open = open
    }

    var body: some View {
        Group {
            if let message = session.failure ?? session.ageMessage { LoadError(message: message, retry: session.retry) }
            else {
                switch session.document?.kind {
                case .verification: Button("打开站点验证") { verifying = true }
                case .empty: Text("没有找到漫画").foregroundStyle(.secondary)
                case .listing:
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 200), alignment: .top)]) {
                        ForEach(Array((session.document?.books ?? []).prefix(4))) { book in
                            Button { open(.comicAlbum(book)) } label: {
                                VStack(alignment: .leading) {
                                    ComicCover(url: book.cover)
                                    Text(book.name).font(.subheadline).lineLimit(2)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                default: ProgressView()
                }
            }
        }.onAppear { session.activate(library) }.onDisappear { if !verifying { session.deactivate() } }
        .onChange(of: session.showingVerification) { _, needed in if !needed { verifying = false } }
        .sheet(isPresented: $verifying) { SearchVerificationSheet(webView: session.webView) }
    }
}

private struct SearchVerificationSheet: View {
    let webView: WKWebView
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SiteView(webView: webView).navigationTitle("站点验证").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
    }
}
