import SwiftUI

private enum LibraryTab: Hashable {
    case home, discover, favorites, mine, search
}

private struct SubmittedSearch {
    let keyword: String
    let results: Catalog
}

struct LibraryTabs: View {
    @StateObject private var catalog = Catalog(page: .home)
    @StateObject private var library = FilmLibrary()
    @Environment(\.horizontalSizeClass) private var contentSizeClass
    @State private var tab = LibraryTab.home
    @StateObject private var previews = CardPreviewSelection()
    @State private var query = ""
    @State private var submitted: SubmittedSearch?

    var body: some View {
        TabView(selection: $tab) {
            Tab("首页", systemImage: "house", value: .home) {
                tabPage { open in HomeView(catalog: catalog, openDetail: open) }
            }
            Tab("发现", systemImage: "safari", value: .discover) {
                tabPage { _ in DiscoverView(catalog: catalog) }
            }
            Tab("收藏", systemImage: "heart", value: .favorites) {
                tabPage { open in FavoritesView(openDetail: open) }
            }
            Tab("我的", systemImage: "person.crop.circle", value: .mine) {
                tabPage { open in MineView(openDetail: open) }
            }
            Tab(value: .search, role: .search) {
                tabPage { open in FilmSearchView(catalog: catalog, query: $query, submitted: $submitted, openDetail: open) }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(\.horizontalSizeClass, .compact)
        .tint(rose)
        .environmentObject(library)
        .environmentObject(previews)
        .onAppear { catalog.activate() }
        .onChange(of: tab) { previews.active.removeAll() }
    }

    private func tabPage<Content: View>(@ViewBuilder _ content: @escaping (@escaping (Film) -> Void) -> Content) -> some View {
        LibraryPage(content: content).environment(\.horizontalSizeClass, contentSizeClass)
    }
}

enum LibraryRoute: Hashable {
    case detail(Film)
    case collection(CatalogLink)
    case directory(CatalogLink, CatalogPage)
}

private struct LibraryPage<Content: View>: View {
    let content: (@escaping (Film) -> Void) -> Content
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
                    case .detail(let film):
                        FilmDetail(film: film, openDetail: { push(.detail($0)) }, openCollection: { push(.collection($0)) })
                    case .collection(let link):
                        RemoteListing(url: link.url, openDetail: { push(.detail($0)) })
                            .navigationTitle(link.name).navigationBarTitleDisplayMode(.inline)
                            .toolbar(.hidden, for: .tabBar)
                    case .directory(let link, let page):
                        DirectoryListing(link: link, page: page)
                    }
                }
        }
        .onChange(of: path) { previews.active.removeAll() }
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
    let openDetail: (Film) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 147, maximum: 330), spacing: 14, alignment: .topLeading)], alignment: .leading, spacing: 20) {
            ForEach(films) { film in
                FilmTile(film: film, openDetail: openDetail)
            }
        }
    }
}

struct CatalogSurface<Content: View>: View {
    @ObservedObject var catalog: Catalog
    @EnvironmentObject private var library: FilmLibrary
    var loadingLabel = "正在载入影片"
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            if catalog.isRecommendationFeed && catalog.continuation != .verify {
                SiteView(webView: catalog.webView)
                    .opacity(catalog.state == .website ? 1 : 0.01)
                    .allowsHitTesting(catalog.state == .website)
                    .accessibilityHidden(catalog.state != .website)
            }
            switch catalog.state {
            case .ready: content().frame(maxWidth: .infinity, maxHeight: .infinity).background(ink)
            case .loading: ink.overlay { ProgressView(loadingLabel) }
            case .error(let message): LoadError(message: message, retry: catalog.open)
            case .website:
                if !catalog.isRecommendationFeed { SiteView(webView: catalog.webView) }
            }
        }
        .onChange(of: catalog.films, initial: true) { _, films in library.updateMetadata(from: films) }
    }
}

private struct RemoteListing: View {
    @StateObject private var catalog: Catalog
    let openDetail: (Film) -> Void

    init(url: URL, openDetail: @escaping (Film) -> Void) {
        _catalog = StateObject(wrappedValue: Catalog(url: url))
        self.openDetail = openDetail
    }

    var body: some View { ListingResults(catalog: catalog, openDetail: openDetail) }
}

private struct ListingResults: View {
    @ObservedObject var catalog: Catalog
    let openDetail: (Film) -> Void

    var body: some View {
        CatalogSurface(catalog: catalog) {
            if catalog.films.isEmpty && catalog.cursor == nil {
                ContentUnavailableView("没有找到影片", systemImage: "magnifyingglass", description: Text("试试其他片名或番号。"))
            } else {
                ScrollView {
                    VStack(spacing: 22) {
                        FilmGrid(films: catalog.films, openDetail: openDetail)
                        CatalogContinuation(catalog: catalog)
                    }.padding(18).frame(maxWidth: 1040)
                }
            }
        }
        .onAppear { catalog.activate() }
        .onDisappear { catalog.deactivate() }
    }
}

struct CatalogContinuation: View {
    @ObservedObject var catalog: Catalog
    @State private var showingSite = false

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
                    VStack(spacing: 6) {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                        Button("重试", action: { catalog.loadMore(retrying: true) }).buttonStyle(.glass)
                    }
                case .verify:
                    Button("完成站点验证以继续浏览") { showingSite = true }.buttonStyle(.glass)
                }
            }
            .frame(maxWidth: .infinity)
            .onChange(of: catalog.continuation) { _, status in
                if status != .verify { showingSite = false }
            }
            .sheet(isPresented: $showingSite) {
                NavigationStack {
                    SiteView(webView: catalog.webView)
                        .navigationTitle("站点验证").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showingSite = false } } }
                }
            }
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
            if catalog.directory.isEmpty && catalog.cursor == nil {
                ContentUnavailableView("暂无" + link.name, systemImage: page == .actors ? "person.2" : "tag")
            } else if page == .actors {
                ScrollView {
                    VStack(spacing: 14) {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 18) {
                            ForEach(catalog.directory) { actor in
                                NavigationLink(value: LibraryRoute.collection(actor)) {
                                    ActorCard(actor: actor)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(actor.name)
                            }
                        }
                        CatalogContinuation(catalog: catalog)
                    }.padding(16).frame(maxWidth: 820)
                }
            } else {
                List {
                    ForEach(catalog.directory) { entry in
                        NavigationLink(value: LibraryRoute.collection(entry)) {
                            Text(entry.name)
                        }
                    }
                    if catalog.cursor != nil {
                        CatalogContinuation(catalog: catalog)
                            .listRowBackground(Color.clear)
                    }
                }.scrollContentBackground(.hidden)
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
            if library.favorites.isEmpty {
                ContentUnavailableView("还没有收藏", systemImage: "heart",
                                       description: Text("在播放页点爱心，或长按影片卡片收藏。"))
            } else {
                ScrollView { FilmGrid(films: library.favorites, openDetail: openDetail).padding(18).frame(maxWidth: 1040) }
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
                Toggle("记录观看进度", isOn: $library.remembersHistory)
            }
            Section {
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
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
                    if !library.history.isEmpty { Button("清空") { confirmClear = true } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("我的")
        .confirmationDialog("清空本机观看记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空观看记录", role: .destructive) { library.clearHistory() }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct FilmSearchView: View {
    @ObservedObject var catalog: Catalog
    @Binding var query: String
    @Binding var submitted: SubmittedSearch?
    @EnvironmentObject private var library: FilmLibrary
    @FocusState private var editing: Bool
    @State private var confirmClear = false
    let openDetail: (Film) -> Void
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [Film] {
        var seen = Set<String>()
        return (catalog.films + library.favorites + library.history.map(\.film)).filter {
            ($0.title.localizedCaseInsensitiveContains(term) || $0.code.localizedCaseInsensitiveContains(term)) &&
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
                ListingResults(catalog: submitted.results, openDetail: showDetail)
                    .id(ObjectIdentifier(submitted.results))
            } else if !matches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("本机匹配").font(.headline)
                            Spacer()
                            Button("搜索全站", action: submit)
                        }
                        FilmGrid(films: matches, openDetail: showDetail)
                    }.padding(18).frame(maxWidth: 1040)
                }
            } else {
                ContentUnavailableView {
                    Label("搜索「" + term + "」", systemImage: "magnifyingglass")
                } actions: { Button("搜索全站", action: submit).buttonStyle(.glass) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) { searchField }
        .navigationTitle("搜索")
        .scrollDismissesKeyboard(.interactively)
        .onDisappear { editing = false }
        .onChange(of: term) { _, value in if value.isEmpty { submitted = nil } }
        .confirmationDialog("清空本机搜索历史？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空搜索历史", role: .destructive) { library.clearSearchHistory() }
            Button("取消", role: .cancel) {}
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("片名或番号", text: $query)
                .focused($editing)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search).onSubmit(submit)
            if !query.isEmpty {
                Button {
                    query = ""
                    editing = true
                } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 36, height: 44)
                }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清除输入")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 46)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var historyList: some View {
        List {
            Section {
                ForEach(library.searchHistory, id: \.self) { item in
                    Button { search(for: item) } label: {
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

    private func submit() { search(for: term) }

    private func search(for value: String) {
        let keyword = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        query = keyword
        submitted = SubmittedSearch(keyword: keyword, results: Catalog(url: catalog.searchURL(for: keyword)))
        library.recordSearch(keyword)
        editing = false
    }

    private func showDetail(_ film: Film) {
        editing = false
        openDetail(film)
    }
}
