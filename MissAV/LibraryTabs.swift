import SwiftUI

private enum LibraryTab: Hashable {
    case home, discover, favorites, mine, search
}

struct LibraryTabs: View {
    @StateObject private var catalog = Catalog()
    @StateObject private var library = FilmLibrary()
    @Environment(\.horizontalSizeClass) private var contentSizeClass
    @State private var tab = LibraryTab.home
    @StateObject private var previews = CardPreviewSelection()
    @State private var query = ""
    @State private var submitted = ""

    var body: some View {
        TabView(selection: $tab) {
            Tab("首页", systemImage: "house", value: .home) {
                tabPage { open in HomeView(catalog: catalog, openDetail: open) }
            }
            Tab("发现", systemImage: "safari", value: .discover) {
                tabPage { open in DiscoverView(catalog: catalog, showHome: { tab = .home }, openDetail: open) }
            }
            Tab("收藏", systemImage: "heart", value: .favorites) {
                tabPage { open in FavoritesView(openDetail: open) }
            }
            Tab("我的", systemImage: "person.crop.circle", value: .mine) {
                tabPage { open in MineView(openDetail: open) }
            }
            Tab(value: .search, role: .search) {
                tabPage { open in FilmSearchView(catalog: catalog, query: $query, submitted: $submitted, openDetail: open) }
                    .searchable(text: $query, prompt: "片名或番号")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(of: .search) {
                        submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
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

private enum LibraryRoute: Hashable {
    case detail(Film)
    case collection(CatalogLink)
}

private struct LibraryPage<Content: View>: View {
    let content: (@escaping (Film) -> Void) -> Content
    @EnvironmentObject private var previews: CardPreviewSelection
    @State private var path: [LibraryRoute] = []

    private func push(_ route: LibraryRoute) {
        previews.active.removeAll()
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
                    }
                }
        }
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
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 147, maximum: 330), spacing: 14)], alignment: .leading, spacing: 20) {
            ForEach(films) { film in
                FilmTile(film: film, openDetail: openDetail)
            }
        }
    }
}

struct CatalogSurface<Content: View>: View {
    @ObservedObject var catalog: Catalog
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            switch catalog.state {
            case .ready: content().frame(maxWidth: .infinity, maxHeight: .infinity).background(ink)
            case .loading: ink.overlay { ProgressView("正在载入影片") }
            case .error(let message): LoadError(message: message, retry: catalog.open)
            case .website: SiteView(webView: catalog.webView)
            }
        }
    }
}

private struct RemoteListing: View {
    @StateObject private var catalog: Catalog
    let openDetail: (Film) -> Void

    init(url: URL, openDetail: @escaping (Film) -> Void) {
        _catalog = StateObject(wrappedValue: Catalog(url: url))
        self.openDetail = openDetail
    }

    var body: some View {
        CatalogSurface(catalog: catalog) {
            if catalog.films.isEmpty {
                ContentUnavailableView("没有找到影片", systemImage: "magnifyingglass", description: Text("试试其他片名或番号。"))
            } else {
                ScrollView {
                    VStack(spacing: 22) {
                        FilmGrid(films: catalog.films, openDetail: openDetail)
                        HStack {
                            if let previous = catalog.previousPage {
                                Button("上一页") { catalog.navigate(to: previous) }.buttonStyle(.glass)
                            }
                            if let next = catalog.nextPage {
                                Button("下一页") { catalog.navigate(to: next) }.buttonStyle(.glass)
                            }
                        }
                    }.padding(18).frame(maxWidth: 1040)
                }
            }
        }
        .onAppear { catalog.activate() }
        .onDisappear { catalog.deactivate() }
    }
}

private struct DiscoverView: View {
    @ObservedObject var catalog: Catalog
    let showHome: () -> Void
    let openDetail: (Film) -> Void
    @State private var shuffled: [Film] = []
    @State private var section: String?
    @State private var feed: CatalogLink?
    private var groups: [String] { Array(Set(catalog.films.map(\.group))).sorted() }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    Button("随心发现") { feed = nil; section = nil }
                    ForEach(groups, id: \.self) { name in
                        Button(name) { feed = nil; section = name }
                    }
                    if !catalog.feeds.isEmpty {
                        Section("站点频道") {
                            ForEach(catalog.feeds) { item in Button(item.name) { feed = item } }
                        }
                    }
                } label: { Label(feed?.name ?? section ?? "随心发现", systemImage: "line.3.horizontal.decrease") }
                .buttonStyle(.glass)
                Spacer()
                if feed == nil {
                    Button("换一批", systemImage: "shuffle") { shuffled = catalog.films.shuffled() }
                        .disabled(catalog.films.count < 2)
                }
            }
            .font(.subheadline.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 8)
            if let feed {
                RemoteListing(url: feed.url, openDetail: openDetail).id(feed.url)
            } else {
                switch catalog.state {
                case .loading:
                    ProgressView("正在载入影片").frame(maxHeight: .infinity)
                case .error(let message):
                    LoadError(message: message, retry: catalog.open)
                case .website:
                    ContentUnavailableView {
                        Label("站点需要验证", systemImage: "globe")
                    } actions: {
                        Button("前往首页", action: showHome).buttonStyle(.glass)
                    }
                case .ready:
                    ScrollView {
                        let films = shuffled.filter { section == nil || $0.group == section }
                        FilmGrid(films: Array(films.prefix(24)), openDetail: openDetail).padding(18).frame(maxWidth: 1040)
                    }
                }
            }
        }
        .navigationTitle("发现")
        .onChange(of: catalog.films, initial: true) { _, films in shuffled = films.shuffled() }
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
    @Binding var submitted: String
    @EnvironmentObject private var library: FilmLibrary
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
        VStack(spacing: 0) {
            if term.isEmpty {
                ContentUnavailableView("搜索影片", systemImage: "magnifyingglass", description: Text("输入片名或番号搜索全站。"))
            } else if submitted == term {
                let url = catalog.searchURL(for: term)
                RemoteListing(url: url, openDetail: openDetail).id(url)
            } else if !matches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("本机匹配").font(.headline)
                            Spacer()
                            Button("搜索全站", action: submit)
                        }
                        FilmGrid(films: matches, openDetail: openDetail)
                    }.padding(18).frame(maxWidth: 1040)
                }
            } else {
                ContentUnavailableView {
                    Label("搜索「" + term + "」", systemImage: "magnifyingglass")
                } actions: { Button("搜索全站", action: submit).buttonStyle(.glass) }
            }
            Spacer(minLength: 0)
        }
        .navigationTitle("搜索")
        .onChange(of: term) { _, value in if value.isEmpty { submitted = "" } }
    }

    private func submit() {
        guard !term.isEmpty else { return }
        submitted = term
    }
}
