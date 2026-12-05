import SwiftUI

private enum LibraryTab: Hashable {
    case home, discover, favorites, mine, search
}

struct LibraryTabs: View {
    @StateObject private var catalog = Catalog()
    @StateObject private var library = FilmLibrary()
    @Environment(\.horizontalSizeClass) private var contentSizeClass
    @State private var tab = LibraryTab.home
    @State private var nowPlaying: Film?
    @State private var query = ""
    @State private var submitted = ""

    var body: some View {
        TabView(selection: $tab) {
            Tab("首页", systemImage: "house", value: .home) {
                tabPage { HomeView(catalog: catalog, play: play) }
            }
            Tab("发现", systemImage: "safari", value: .discover) {
                tabPage { DiscoverView(catalog: catalog, showHome: { tab = .home }, play: play) }
            }
            Tab("收藏", systemImage: "heart", value: .favorites) {
                tabPage { FavoritesView(play: play) }
            }
            Tab("我的", systemImage: "person.crop.circle", value: .mine) {
                tabPage { MineView(play: play) }
            }
            Tab(value: .search, role: .search) {
                tabPage { FilmSearchView(catalog: catalog, query: $query, submitted: $submitted, play: play) }
                    .searchable(text: $query, prompt: "片名或番号")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(of: .search) {
                        submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .environment(\.horizontalSizeClass, .compact)
        .tint(rose)
        .environmentObject(library)
        .onAppear { catalog.activate() }
        .fullScreenCover(item: $nowPlaying) { film in
            PlayerView(film: film)
                .environmentObject(library)
                .tint(rose)
                .preferredColorScheme(.dark)
        }
    }

    private func play(_ film: Film) { nowPlaying = film }

    private func tabPage<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ink.ignoresSafeArea())
        }
        // The bar uses the system compact placement; pages retain the device's actual layout.
        .environment(\.horizontalSizeClass, contentSizeClass)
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
    let play: (Film) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 147, maximum: 330), spacing: 14)], alignment: .leading, spacing: 20) {
            ForEach(films) { film in
                Button { play(film) } label: { FilmCard(film: film) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放，" + film.title)
                    .contextMenu { FavoriteAction(film: film) }
            }
        }
    }
}

struct CatalogSurface<Content: View>: View {
    @ObservedObject var catalog: Catalog
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            SiteView(webView: catalog.webView)
                .opacity(catalog.state == .website ? 1 : 0)
                .allowsHitTesting(catalog.state == .website)
                .accessibilityHidden(catalog.state != .website)
            switch catalog.state {
            case .ready: content().frame(maxWidth: .infinity, maxHeight: .infinity).background(ink)
            case .loading: ink.overlay { ProgressView("正在载入影片") }
            case .error(let message): LoadError(message: message, retry: catalog.open)
            case .website: EmptyView()
            }
        }
    }
}

private struct RemoteListing: View {
    @StateObject private var catalog: Catalog
    let play: (Film) -> Void

    init(url: URL, play: @escaping (Film) -> Void) {
        _catalog = StateObject(wrappedValue: Catalog(url: url))
        self.play = play
    }

    var body: some View {
        CatalogSurface(catalog: catalog) {
            if catalog.films.isEmpty {
                ContentUnavailableView("没有找到影片", systemImage: "magnifyingglass", description: Text("试试其他片名或番号。"))
            } else {
                ScrollView {
                    VStack(spacing: 22) {
                        FilmGrid(films: catalog.films, play: play)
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
    let play: (Film) -> Void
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
                RemoteListing(url: feed.url, play: play).id(feed.url)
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
                        FilmGrid(films: Array(films.prefix(24)), play: play).padding(18).frame(maxWidth: 1040)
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
    let play: (Film) -> Void

    var body: some View {
        Group {
            if library.favorites.isEmpty {
                ContentUnavailableView("还没有收藏", systemImage: "heart",
                                       description: Text("在播放页点爱心，或长按影片卡片收藏。"))
            } else {
                ScrollView { FilmGrid(films: library.favorites, play: play).padding(18).frame(maxWidth: 1040) }
            }
        }
        .navigationTitle("收藏")
    }
}

private struct MineView: View {
    @EnvironmentObject private var library: FilmLibrary
    @AppStorage("player.rate") private var rate = 1.0
    @State private var confirmClear = false
    let play: (Film) -> Void

    var body: some View {
        List {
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
                        Button { play(entry.film) } label: {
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
    let play: (Film) -> Void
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
                RemoteListing(url: url, play: play).id(url)
            } else if !matches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("本机匹配").font(.headline)
                            Spacer()
                            Button("搜索全站", action: submit)
                        }
                        FilmGrid(films: matches, play: play)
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
