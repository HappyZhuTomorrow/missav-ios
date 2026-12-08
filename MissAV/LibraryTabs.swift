import SwiftUI

private enum LibraryTab: Hashable {
    case home, discover, favorites, mine, search
}

private struct SubmittedSearch {
    let keyword: String
    let results: Catalog
}

struct LibraryTabs: View {
    @AppStorage("library.site") private var site: Site = .missav
    @StateObject private var library = FilmLibrary()

    var body: some View {
        Group {
            if site == .jmcomic { SiteTabs(site: $site, catalog: nil) }
            else { VideoSiteTabs(site: $site) }
        }.id(site).environmentObject(library)
    }
}

private struct VideoSiteTabs: View {
    @Binding var site: Site
    @StateObject private var catalog: Catalog
    init(site: Binding<Site>) {
        _site = site
        _catalog = StateObject(wrappedValue: Catalog(url: site.wrappedValue.home, page: .home))
    }
    var body: some View { SiteTabs(site: $site, catalog: catalog) }
}

private struct SiteTabs: View {
    @Binding var site: Site
    let catalog: Catalog?
    @EnvironmentObject private var library: FilmLibrary
    @Environment(\.horizontalSizeClass) private var contentSizeClass
    @State private var tab = LibraryTab.home
    @StateObject private var previews = CardPreviewSelection()
    @State private var query = ""
    @State private var submitted: SubmittedSearch?
    @State private var queryBeforeDetail: String?

    @State private var comicSearch: String?

    var body: some View {
        TabView(selection: $tab) {
            Tab("首页", systemImage: "house", value: .home) {
                tabPage { open in
                    if let catalog { HomeView(catalog: catalog, site: $site, openDetail: open) }
                    else {
                        ComicBrowser(site.home, title: "首页", homeSite: $site)
                    }
                }
            }
            Tab("发现", systemImage: "safari", value: .discover) {
                tabPage { open in
                    if site == .hanime1 { HanimeDiscoverView(openDetail: open) }
                    else if let catalog { DiscoverView(catalog: catalog) }
                    else { ComicDiscoverView() }
                }
            }
            Tab("收藏", systemImage: "heart", value: .favorites) {
                tabPage { open in FavoritesView(openDetail: open) }
            }
            Tab("我的", systemImage: "person.crop.circle", value: .mine) {
                tabPage { open in MineView(openDetail: open) }
            }
            Tab(value: .search, role: .search) {
                tabPage { open in
                    Group {
                        if let catalog {
                            FilmSearchView(catalog: catalog, query: query, submitted: submitted, search: performSearch) { film in
                                queryBeforeDetail = query
                                open(film)
                            }
                        } else if let comicSearch {
                            ComicBrowser(site.searchURL(for: comicSearch), title: "搜索").id(comicSearch)
                        } else {
                            ContentUnavailableView("搜索漫画", systemImage: "magnifyingglass",
                                                   description: Text("输入作品名或作者搜索禁漫天堂。"))
                        }
                    }
                    .toolbar(.visible, for: .tabBar)
                    .onAppear {
                        if let previous = queryBeforeDetail {
                            query = previous
                            queryBeforeDetail = nil
                        }
                    }
                }
                .searchable(text: $query, prompt: site == .jmcomic ? "搜索禁漫天堂" : site == .hanime1 ? "搜索 Hanime1 片名" : "片名或番号")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(of: .search) { performSearch(query) }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(\.horizontalSizeClass, .compact)
        .tint(rose)
        .environmentObject(previews)
        .onChange(of: tab) { previews.stopAll.send() }
        .onChange(of: query) { _, value in
            if queryBeforeDetail == nil && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                submitted = nil
                comicSearch = nil
            }
        }
    }

    private func performSearch(_ value: String) {
        let keyword = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        query = keyword
        guard let catalog else {
            comicSearch = keyword
            library.recordSearch(keyword)
            return
        }
        let terms = library.searchScript.terms(for: keyword)
        let results = Catalog(url: catalog.searchURL(for: terms.first),
                              fallbackSearchURL: terms.fallback.map { catalog.searchURL(for: $0) })
        submitted = SubmittedSearch(keyword: keyword, results: results)
        library.recordSearch(keyword)
    }

    private func tabPage<Content: View>(@ViewBuilder _ content: @escaping (@escaping (Film) -> Void) -> Content) -> some View {
        LibraryPage(content: content).environment(\.horizontalSizeClass, contentSizeClass)
    }
}

enum LibraryRoute: Hashable {
    case comicAlbum(ComicLink)
    case comicChapter(ComicLink, [ComicLink], ComicLink)
    case comicCategory(CatalogLink)
    case comic(URL, ComicBookmark?)
    case detail(Film)
    case collection(CatalogLink)
    case directory(CatalogLink, CatalogPage)
}

private struct LibraryPage<Content: View>: View {
    let content: (@escaping (Film) -> Void) -> Content
    @EnvironmentObject private var library: FilmLibrary
    @EnvironmentObject private var previews: CardPreviewSelection
    @State private var path: [LibraryRoute] = []

    private func push(_ route: LibraryRoute) {
        path.append(route)
    }

    var body: some View {
        NavigationStack(path: $path) {
            content { push(.detail($0)) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ink.ignoresSafeArea())
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .comicAlbum(let book):
                        ComicBrowser(book.url, title: book.name, book: book)
                    case .comicChapter(let book, let chapters, let chapter):
                        ComicBrowser(chapter.readerURL, title: chapter.name, book: book, chapters: chapters)
                    case .comicCategory(let category):
                        ComicBrowser(category.url, title: category.name)
                    case .comic(let url, let bookmark):
                        ComicBrowser(url, title: bookmark?.book.name ?? "漫画", bookmark: bookmark)
                    case .detail(let film):
                        FilmDetail(film: film, openDetail: { push(.detail($0)) }, openCollection: { push(.collection($0)) })
                    case .collection(let link):
                        RemoteListing(url: link.url, script: library.searchScript, openDetail: { push(.detail($0)) })
                            .navigationTitle(link.name).navigationBarTitleDisplayMode(.inline)
                            .toolbar(.hidden, for: .tabBar)
                    case .directory(let link, let page):
                        DirectoryListing(link: link, page: page)
                    }
                }
        }
        .onChange(of: path) { previews.stopAll.send() }
    }
}

struct FavoriteAction: View {
    @EnvironmentObject private var library: FilmLibrary
    let film: Film
    var body: some View {
        Button(library.contains(film) ? "取消收藏" : "收藏影片",
               systemImage: library.contains(film) ? "heart.slash" : "heart") { library.toggle(film) }
    }
}

struct FilmGrid: View {
    let films: [Film]
    var tracksPages = false
    let openDetail: (Film) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 147, maximum: 330), spacing: 14, alignment: .topLeading)], alignment: .leading, spacing: 20) {
            ForEach(films) { film in
                FilmTile(film: film, openDetail: openDetail)
            }
        }
        .scrollTargetLayout(isEnabled: tracksPages)
    }
}

struct CatalogSurface<Content: View>: View {
    @ObservedObject var catalog: Catalog
    @EnvironmentObject private var library: FilmLibrary
    @State private var showingSite = false
    var loadingLabel = "正在载入影片"
    @ViewBuilder let content: () -> Content

    var body: some View {
        let hasPreviousRecommendations = catalog.isHomePage && !catalog.films.isEmpty
        ZStack {
            if catalog.isHomePage && !showingSite {
                SiteView(webView: catalog.webView)
                    .opacity(0.01).allowsHitTesting(false).accessibilityHidden(true)
            }
            switch catalog.state {
            case .website:
                Button("重新打开站点验证") { showingSite = true }.buttonStyle(.glass)
            case .loading where !hasPreviousRecommendations:
                ink.overlay { ProgressView(loadingLabel) }
            case .error(let message) where !hasPreviousRecommendations:
                if catalog.isRetrying { ProgressView("正在重新连接") }
                else { LoadError(message: message, retry: catalog.open) }
            default:
                content().frame(maxWidth: .infinity, maxHeight: .infinity).background(ink)
            }
        }
        .overlay(alignment: .bottom) {
            if catalog.continuation == .verify && !showingSite {
                Button("重新打开站点验证") { showingSite = true }.buttonStyle(.glass)
            }
        }
        .modifier(CatalogVerification(catalog: catalog, presented: $showingSite))
        .onChange(of: catalog.films, initial: true) { _, films in library.updateMetadata(from: films) }
    }
}

private struct RemoteListing: View {
    @StateObject private var catalog: Catalog
    let openDetail: (Film) -> Void

    init(url: URL, script: SearchScript, openDetail: @escaping (Film) -> Void) {
        let urls = script.collectionURLs(for: url)
        _catalog = StateObject(wrappedValue: Catalog(url: urls.first, fallbackSearchURL: urls.fallback))
        self.openDetail = openDetail
    }

    var body: some View { ListingResults(catalog: catalog, openDetail: openDetail) }
}

private struct ListingResults: View {
    @ObservedObject var catalog: Catalog
    var browsesGenres = false
    let openDetail: (Film) -> Void

    var body: some View {
        CatalogSurface(catalog: catalog) {
            CatalogResultsScroll(catalog: catalog) {
                if browsesGenres, let controls = catalog.controls, let genres = controls.genres, !genres.isEmpty {
                    Menu {
                        ForEach(genres) { genre in
                            Button { catalog.selectGenre(genre) } label: {
                                if genre.name == controls.selectedGenre { Label(genre.name, systemImage: "checkmark") }
                                else { Text(genre.name) }
                            }
                        }
                    } label: {
                        Label("分类 · " + (controls.selectedGenre ?? "全部"), systemImage: "line.3.horizontal.decrease")
                    }.buttonStyle(.bordered).frame(maxWidth: .infinity, alignment: .leading)
                }
                if catalog.films.isEmpty && catalog.cursor == nil {
                    ContentUnavailableView("没有找到影片", systemImage: "magnifyingglass", description: Text("试试其他片名或番号。"))
                } else {
                    FilmGrid(films: catalog.films, tracksPages: true, openDetail: openDetail)
                }
            }
        }
        .onAppear { catalog.activate() }
        .onDisappear { catalog.deactivate() }
    }
}

private struct HanimeDiscoverView: View {
    @StateObject private var catalog = Catalog(url: Site.hanime1.home.appending(component: "search"))
    let openDetail: (Film) -> Void

    var body: some View {
        ListingResults(catalog: catalog, browsesGenres: true, openDetail: openDetail)
            .navigationTitle("发现")
    }
}

struct CatalogContinuation: View {
    @ObservedObject var catalog: Catalog

    var body: some View {
        if let cursor = catalog.cursor {
            Group {
                switch catalog.continuation {
                case .idle:
                    Color.clear.frame(height: 36).accessibilityHidden(true)
                        .onScrollVisibilityChange(threshold: 0.05) { visible in
                            if visible { catalog.activate(); catalog.loadMore() }
                        }
                        .id(cursor)
                case .loading:
                    ProgressView("正在载入更多").frame(minHeight: 44)
                case .failed(let message):
                    if catalog.isRetrying { ProgressView("正在重新连接") }
                    else {
                        VStack(spacing: 6) {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                            Button("重试", action: { catalog.loadMore(retrying: true) }).buttonStyle(.glass)
                        }
                    }
                case .verify:
                    ProgressView("等待站点验证")
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct CatalogVerification: ViewModifier {
    @ObservedObject var catalog: Catalog
    @Binding var presented: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: catalog.requiresVerification, initial: true) { _, required in
                presented = required
            }
            .sheet(isPresented: $presented) {
                NavigationStack {
                    SiteView(webView: catalog.webView)
                        .navigationTitle("站点验证").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { presented = false } } }
                }
                .onAppear { catalog.activate(.verification) }
                .onDisappear { catalog.deactivate(.verification) }
            }
    }
}

private struct DiscoverView: View {
    @ObservedObject var catalog: Catalog

    var body: some View {
        List {
            Section {
                NavigationLink(value: LibraryRoute.collection(catalog.link(to: .recent))) {
                    Label("最近更新", systemImage: "clock.arrow.circlepath")
                }
            }
            Section("热门榜单") {
                chart(.today, icon: "flame")
                chart(.week, icon: "calendar")
                chart(.month, icon: "chart.bar")
            }
            Section("分类浏览") {
                NavigationLink(value: LibraryRoute.directory(catalog.link(to: .actors), .actors)) {
                    Label("演员", systemImage: "person.2")
                }
                NavigationLink(value: LibraryRoute.directory(catalog.link(to: .tags), .tags)) {
                    Label("标签", systemImage: "tag")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("发现")
    }

    private func chart(_ channel: BrowseChannel, icon: String) -> some View {
        NavigationLink(value: LibraryRoute.collection(catalog.link(to: channel))) {
            Label(channel.title, systemImage: icon)
        }
    }
}

private struct DirectoryListing: View {
    let link: CatalogLink
    let page: CatalogPage
    @StateObject private var catalog: Catalog

    init(link: CatalogLink, page: CatalogPage) {
        self.link = link
        self.page = page
        _catalog = StateObject(wrappedValue: Catalog(url: link.url, page: page))
    }

    var body: some View {
        CatalogSurface(catalog: catalog, loadingLabel: "正在读取" + link.name + "目录") {
            CatalogResultsScroll(catalog: catalog, maxWidth: 820) {
                if catalog.directory.isEmpty && catalog.cursor == nil {
                    ContentUnavailableView("暂无" + link.name, systemImage: page == .actors ? "person.2" : "tag")
                } else if page == .actors {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 18) {
                        ForEach(catalog.directory) { actor in
                            NavigationLink(value: LibraryRoute.collection(actor)) {
                                ActorCard(actor: actor)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(actor.name)
                            .id(actor.id)
                        }
                    }.scrollTargetLayout()
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(catalog.directory) { entry in
                            NavigationLink(value: LibraryRoute.collection(entry)) {
                                HStack {
                                    Text(entry.name)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 48).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .bottom) { Divider() }
                            .id(entry.id)
                        }
                    }.scrollTargetLayout()
                }
            }
        }
        .navigationTitle(link.name).navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { catalog.activate() }
        .onDisappear { catalog.deactivate() }
    }
}

private struct ActorCard: View {
    let actor: CatalogLink

    var body: some View {
        VStack(spacing: 8) {
            Circle()
                .fill(.secondary.opacity(0.12))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    AsyncImage(url: actor.portrait) { phase in
                        if let photo = phase.image {
                            photo.resizable().scaledToFill()
                        } else {
                            Image(systemName: "person.fill")
                                .font(.largeTitle).foregroundStyle(.secondary)
                        }
                    }
                }
                .clipShape(Circle())
                .frame(maxWidth: 160)
                .accessibilityHidden(true)
            Text(actor.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }.contentShape(.rect)
    }
}

private struct FavoritesView: View {
    @EnvironmentObject private var library: FilmLibrary
    let openDetail: (Film) -> Void

    var body: some View {
        Group {
            if library.favorites.isEmpty && library.comicFavorites.isEmpty {
                ContentUnavailableView("还没有收藏", systemImage: "heart",
                                       description: Text("在影片播放页点爱心，或在漫画目录点收藏。"))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !library.comicFavorites.isEmpty {
                            Text("漫画").font(.headline)
                            ForEach(library.comicFavorites) { book in
                                NavigationLink(value: LibraryRoute.comicAlbum(book)) {
                                    Label(book.name, systemImage: "book")
                                }.buttonStyle(.plain)
                            }
                        }
                        if !library.favorites.isEmpty {
                            if !library.comicFavorites.isEmpty { Text("影片").font(.headline) }
                            FilmGrid(films: library.favorites, openDetail: openDetail)
                        }
                    }.padding(18).frame(maxWidth: 1040)
                }
            }
        }
        .navigationTitle("收藏")
    }
}

private struct MineView: View {
    @EnvironmentObject private var library: FilmLibrary
    @AppStorage("player.rate") private var rate = 1.0
    @AppStorage("library.cardPreviews") private var cardPreviews = true
    @State private var confirmClear = false
    let openDetail: (Film) -> Void

    var body: some View {
        List {
            Section {
                Toggle("轻点卡片预览", isOn: $cardPreviews)
            } header: {
                Text("浏览偏好")
            } footer: {
                Text("可同时轻点多张封面静音预览，再点同一张查看详情。")
            }
            Section("播放偏好") {
                Picker("默认倍速", selection: $rate) {
                    ForEach(PlayerPreferences.rates, id: \.self) { Text(PlayerPreferences.rateLabel($0)).tag($0) }
                }
                Toggle("记录观看与阅读进度", isOn: $library.remembersHistory)
            }
            Section("搜索偏好") {
                Picker("搜索用字", selection: $library.searchScript) {
                    ForEach(SearchScript.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.navigationLink)
            }
            Section {
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            }
            if !library.comicHistory.isEmpty {
                Section("阅读记录") {
                    ForEach(library.comicHistory) { mark in
                        NavigationLink(value: LibraryRoute.comic(mark.chapter.readerURL, mark)) {
                            VStack(alignment: .leading) {
                                Text(mark.book.name)
                                Text(mark.label).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section {
                if library.history.isEmpty {
                    Text("暂无观看记录").foregroundStyle(.secondary)
                } else {
                    ForEach(library.history) { entry in
                        Button { openDetail(entry.film) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(entry.film.title).lineLimit(2).foregroundStyle(.primary)
                                Text(entry.film.code + " · " + PlayerPreferences.clock(entry.seconds))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }
            } header: {
                HStack {
                    Text("观看记录")
                    Spacer()
                    if !library.history.isEmpty || !library.comicHistory.isEmpty { Button("清空") { confirmClear = true } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("我的")
        .confirmationDialog("清空本机观看与阅读记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空记录", role: .destructive) { library.clearHistory() }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct FilmSearchView: View {
    @ObservedObject var catalog: Catalog
    let query: String
    let submitted: SubmittedSearch?
    @EnvironmentObject private var library: FilmLibrary
    @State private var confirmClear = false
    let search: (String) -> Void
    let openDetail: (Film) -> Void
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [Film] {
        let terms = library.searchScript.terms(for: term)
        let first = localMatches(terms.first)
        if first.isEmpty, let fallback = terms.fallback { return localMatches(fallback) }
        return first
    }

    private func localMatches(_ keyword: String) -> [Film] {
        var seen = Set<String>()
        return (catalog.films + library.favorites + library.history.map(\.film)).filter {
            $0.site == catalog.site &&
                ($0.title.localizedCaseInsensitiveContains(keyword) || $0.code.localizedCaseInsensitiveContains(keyword)) &&
                seen.insert($0.libraryKey).inserted
        }
    }

    var body: some View {
        ZStack {
            if term.isEmpty {
                if library.searchHistory.isEmpty {
                    ContentUnavailableView("搜索影片", systemImage: "magnifyingglass", description: Text("输入片名或番号搜索全站。"))
                } else {
                    historyList
                }
            } else if let submitted, submitted.keyword == term {
                ListingResults(catalog: submitted.results, openDetail: openDetail)
                    .id(ObjectIdentifier(submitted.results))
            } else if !matches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("本机匹配").font(.headline)
                            Spacer()
                            Button("搜索全站") { search(term) }
                        }
                        FilmGrid(films: matches, openDetail: openDetail)
                    }.padding(18).frame(maxWidth: 1040)
                }
            } else {
                ContentUnavailableView {
                    Label("搜索「" + term + "」", systemImage: "magnifyingglass")
                } actions: { Button("搜索全站") { search(term) }.buttonStyle(.glass) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("搜索")
        .scrollDismissesKeyboard(.interactively)
        .confirmationDialog("清空本机搜索历史？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空搜索历史", role: .destructive) { library.clearSearchHistory() }
            Button("取消", role: .cancel) {}
        }
    }

    private var historyList: some View {
        List {
            Section {
                ForEach(library.searchHistory, id: \.self) { item in
                    Button { search(item) } label: {
                        Label(item, systemImage: "clock.arrow.circlepath")
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("删除", role: .destructive) { library.removeSearch(item) }
                    }
                }
            } header: {
                HStack {
                    Text("搜索历史")
                    Spacer()
                    Button("清空") { confirmClear = true }
                }
            }
        }.scrollContentBackground(.hidden)
    }
}
