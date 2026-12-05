import SwiftUI

let ink = Color(red: 0.05, green: 0.043, blue: 0.06)
let rose = Color(red: 1.0, green: 0.48, blue: 0.69)

struct HomeView: View {
    @ObservedObject var catalog: Catalog
    let openDetail: (Film) -> Void
    @State private var position = ScrollPosition(edge: .top)
    @State private var atTop = true

    var body: some View {
        CatalogSurface(catalog: catalog) { catalogue }
            .background { HomeTabReselection(action: returnToTopOrRefresh).frame(width: 0, height: 0) }
            .navigationTitle("首页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 0) {
                        Text("Miss").foregroundStyle(.primary)
                        Text("AV").foregroundStyle(rose)
                    }
                    .font(.system(size: 22, weight: .heavy, design: .rounded).italic())
                    .accessibilityLabel("MissAV")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("刷新首页", systemImage: "arrow.clockwise") { catalog.refresh() }
                        .disabled(catalog.state == .loading)
                }
            }
    }

    private func returnToTopOrRefresh() {
        if catalog.state == .website {
            let scroll = catalog.webView.scrollView
            let top = -scroll.adjustedContentInset.top
            if scroll.contentOffset.y > top + 1 {
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: true)
            } else { catalog.refresh() }
        } else if catalog.state == .ready && !atTop {
            withAnimation { position.scrollTo(edge: .top) }
        } else {
            catalog.refresh()
        }
    }

    private var catalogue: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("精选").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if let first = catalog.home.featured.first {
                    FilmTile(film: first, featured: true, openDetail: openDetail)
                        .id(first.id).accessibilityIdentifier("hero")
                    if catalog.home.featured.count > 1 {
                        FilmGrid(films: Array(catalog.home.featured.dropFirst()), openDetail: openDetail)
                    }
                } else {
                    Text("站点暂无精选影片").foregroundStyle(.secondary)
                }
                let updates = catalog.link(to: .recent)
                HStack(alignment: .firstTextBaseline) {
                    Text("最近更新").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    NavigationLink("查看全部", value: LibraryRoute.collection(updates))
                        .accessibilityLabel("查看全部最近更新")
                }
                if catalog.home.recent.isEmpty {
                    RecentFilmGrid(url: updates.url, openDetail: openDetail).id(updates.url)
                } else {
                    FilmGrid(films: catalog.home.recent, openDetail: openDetail)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: 1040)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top <= 1
        } action: { _, value in atTop = value }
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.076, blue: 0.115), ink],
                                   startPoint: .topLeading, endPoint: .center).ignoresSafeArea())
    }
}

private struct RecentFilmGrid: View {
    @StateObject private var updates: Catalog
    let openDetail: (Film) -> Void

    init(url: URL, openDetail: @escaping (Film) -> Void) {
        _updates = StateObject(wrappedValue: Catalog(url: url))
        self.openDetail = openDetail
    }

    var body: some View {
        Group {
            switch updates.state {
            case .loading: ProgressView("正在读取最近更新")
            case .ready:
                if updates.films.isEmpty {
                    Text("近期暂无更新").foregroundStyle(.secondary)
                } else {
                    FilmGrid(films: Array(updates.films.prefix(12)), openDetail: openDetail)
                }
            case .website: Text("点「查看全部」打开站点片单。").foregroundStyle(.secondary)
            case .error: Button("重新读取最近更新", action: updates.open)
            }
        }
        .onAppear { updates.activate() }
        .onDisappear { updates.deactivate() }
    }
}

struct Cover: View {
    let film: Film
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.33, green: 0.15, blue: 0.26),
                                    Color(red: 0.12, green: 0.10, blue: 0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.white.opacity(0.22))
            if let url = film.cover {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() }
                    placeholder: { Color.clear }
            }
        }
        .accessibilityHidden(true)
    }
}

struct HeroCard: View {
    let film: Film
    let previewing: Bool
    let tapLabel: String
    var body: some View {
        Color.clear.aspectRatio(1.46, contentMode: .fit)
            .overlay { Cover(film: film); if previewing { ThumbnailPreview(film: film) } }
            .clipped()
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.15),
                                       .init(color: .black.opacity(0.85), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(film.code).lineLimit(1)
                        if let duration = film.duration { Text("·"); Text(duration) }
                    }
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    Text(film.title).font(.title3.bold()).lineLimit(2)
                    Label(tapLabel, systemImage: previewing ? "info.circle" : "film")
                        .font(.subheadline.bold()).padding(.horizontal, 16).frame(minHeight: 42)
                        .glassEffect(.regular.tint(rose.opacity(0.55)).interactive(), in: .capsule)
                }
                .padding(18)
            }
            .foregroundStyle(.white)
            .clipShape(.rect(cornerRadius: 24))
            .contentShape(.rect(cornerRadius: 24))
    }
}

struct FilmCard: View {
    let film: Film
    let previewing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear.aspectRatio(1.63, contentMode: .fit)
                .overlay { Cover(film: film); if previewing { ThumbnailPreview(film: film) } }
                .clipped()
                .overlay(alignment: .topLeading) {
                    if previewing {
                        Text("查看详情").font(.caption2.bold()).padding(5)
                            .background(.black.opacity(0.7), in: .capsule).padding(6)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let duration = film.duration {
                        Text(duration).font(.caption2.monospacedDigit().bold())
                            .padding(.horizontal, 5).padding(.vertical, 3)
                            .background(.black.opacity(0.72), in: .rect(cornerRadius: 5))
                            .padding(7)
                    }
                }
                .clipShape(.rect(cornerRadius: 13))
            Text(film.code).font(.caption2.monospaced().bold()).foregroundStyle(rose)
                .lineLimit(1)
            Text(film.title).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(.rect)
    }
}

struct LoadError: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("载入失败", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("重新载入", action: retry).buttonStyle(.glass)
        }
    }
}
