import SwiftUI

struct FilmDetail: View {
    private let original: Film
    let openDetail: (Film) -> Void
    let openCollection: (CatalogLink) -> Void
    @StateObject private var page: Catalog
    @EnvironmentObject private var library: FilmLibrary
    @EnvironmentObject private var previews: CardPreviewSelection
    @State private var showingPlayer = false
    @State private var showingSite = false
    @State private var relatedSourceIndex = 0

    private var film: Film {
        var result = original
        if let title = page.metadata?.title { result.title = title }
        return result
    }

    init(film: Film, openDetail: @escaping (Film) -> Void, openCollection: @escaping (CatalogLink) -> Void) {
        self.original = film
        self.openDetail = openDetail
        self.openCollection = openCollection
        _page = StateObject(wrappedValue: Catalog(url: film.url, page: .detail))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: play) {
                    Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                        .overlay { Cover(film: film) }.clipped()
                        .overlay {
                            Image(systemName: "play.fill").font(.title)
                                .frame(width: 60, height: 60)
                                .background(.black.opacity(0.65), in: .circle)
                        }
                        .overlay(alignment: .bottom) { FilmCoverMetadata(film: film) }
                }
                .buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel("播放影片")
                VStack(alignment: .leading, spacing: 14) {
                    Text(film.title).font(.title2.bold()).textSelection(.enabled)
                    Text(film.code).font(.subheadline.monospaced().bold()).foregroundStyle(rose)
                    let resume = library.resumeTime(for: film)
                    HStack {
                        Button(action: play) {
                            Label(resume > 0 ? "从 \(PlayerPreferences.clock(resume)) 继续" : "播放影片", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(.glassProminent)
                        Button { library.toggle(film) } label: {
                            Label(library.contains(film) ? "已收藏" : "收藏", systemImage: library.contains(film) ? "heart.fill" : "heart")
                        }.buttonStyle(.glass)
                    }.controlSize(.large)
                    Divider()
                    if let metadata = page.metadata {
                        metadataRow("演员", links: metadata.actors)
                        metadataRow("标签", links: metadata.tags)
                        Divider().padding(.vertical, 2)
                        relatedSection(metadata)
                    }
                    switch page.state {
                    case .ready: EmptyView()
                    case .loading: ProgressView("正在读取影片资料")
                    case .website:
                        Button("前往站点完成验证") { showingSite = true }.buttonStyle(.glass)
                    case .error(let message):
                        Text(message).font(.subheadline).foregroundStyle(.secondary)
                        Button("重新读取资料", action: page.open).buttonStyle(.glass)
                    }
                }.padding(16)
            }.frame(maxWidth: 800)
        }
        .background {
            if !showingSite {
                SiteView(webView: page.webView).overlay(ink).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .navigationTitle("影片详情").navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { page.activate() }
        .onDisappear { page.deactivate() }
        .onChange(of: page.state) { _, state in if state == .ready { showingSite = false } }
        .onChange(of: page.metadata?.title) { _, _ in library.updateMetadata(from: [film]) }
        .onChange(of: page.films) { _, related in library.updateMetadata(from: related) }
        .sheet(isPresented: $showingSite) {
            NavigationStack {
                SiteView(webView: page.webView).navigationTitle("站点验证").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showingSite = false } } }
            }
        }
        .fullScreenCover(isPresented: $showingPlayer) { PlayerView(film: film).preferredColorScheme(.dark) }
    }

    private func play() {
        previews.active.removeAll()
        showingPlayer = true
    }

    @ViewBuilder
    private func relatedSection(_ metadata: FilmMetadata) -> some View {
        Text("相关推荐").font(.title3.bold()).accessibilityAddTraits(.isHeader)
        if !page.films.isEmpty {
            FilmGrid(films: page.films, openDetail: openDetail)
        } else if !page.canUseRelatedFallback {
            ProgressView("正在载入相关推荐")
        } else {
            let sources = metadata.actors + metadata.tags
            if sources.indices.contains(relatedSourceIndex) {
                let source = sources[relatedSourceIndex]
                let label = (relatedSourceIndex < metadata.actors.count ? "同演员 · " : "同标签 · ") + source.name
                RelatedListing(source: source, label: label, currentKey: original.libraryKey, openDetail: openDetail) {
                    relatedSourceIndex += 1
                }
                .id(source.url)
            } else {
                Text("暂无相关推荐").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func metadataRow(_ title: String, links: [CatalogLink]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary)
            if links.isEmpty {
                Text("未提供").foregroundStyle(.secondary)
            } else {
                DetailLinkLayout {
                    ForEach(links) { link in
                        Button(link.name) { openCollection(link) }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
            }
        }.font(.subheadline)
    }
}

private struct RelatedListing: View {
    @StateObject private var catalog: Catalog
    @EnvironmentObject private var library: FilmLibrary
    @State private var showingSite = false
    let label: String
    let currentKey: String
    let openDetail: (Film) -> Void
    let exhausted: () -> Void

    init(source: CatalogLink, label: String, currentKey: String, openDetail: @escaping (Film) -> Void,
         exhausted: @escaping () -> Void) {
        _catalog = StateObject(wrappedValue: Catalog(url: source.url))
        self.label = label
        self.currentKey = currentKey
        self.openDetail = openDetail
        self.exhausted = exhausted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch catalog.state {
            case .loading:
                ProgressView("正在载入相关推荐")
            case .ready:
                let films = catalog.films.filter { $0.libraryKey != currentKey }
                if !films.isEmpty {
                    Text(label).font(.subheadline).foregroundStyle(.secondary)
                    FilmGrid(films: films, openDetail: openDetail)
                } else if catalog.cursor == nil {
                    ProgressView().onAppear(perform: exhausted)
                } else if catalog.continuation == .idle {
                    ProgressView("正在载入相关推荐").task(id: catalog.cursor) { catalog.loadMore() }
                }
                CatalogContinuation(catalog: catalog)
            case .website:
                Button("前往站点完成验证") { showingSite = true }.buttonStyle(.glass)
            case .error(let message):
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                Button("重新载入相关推荐", action: catalog.open).buttonStyle(.glass)
            }
        }
        .onAppear { catalog.activate() }
        .onDisappear { catalog.deactivate() }
        .onChange(of: catalog.films) { _, films in library.updateMetadata(from: films) }
        .onChange(of: catalog.state) { _, state in if state == .ready { showingSite = false } }
        .sheet(isPresented: $showingSite) {
            NavigationStack {
                SiteView(webView: catalog.webView).navigationTitle("站点验证").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showingSite = false } } }
            }
        }
    }
}

/// Wrap chips to their intrinsic widths, keeping long names within the available line.
private struct DetailLinkLayout: Layout {
    private func positions(width: CGFloat, views: Subviews) -> (points: [CGPoint], height: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        var points: [CGPoint] = []
        for view in views {
            let size = view.sizeThatFits(ProposedViewSize(width: min(width, view.sizeThatFits(.unspecified).width), height: nil))
            if x > 0 && x + size.width > width { x = 0; y += lineHeight + 6; lineHeight = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + 6
            lineHeight = max(lineHeight, size.height)
        }
        return (points, y + lineHeight)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(.unspecified).width + 6 }
        return CGSize(width: width, height: positions(width: width, views: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = positions(width: bounds.width, views: subviews)
        for (view, p) in zip(subviews, layout.points) {
            let width = min(bounds.width, view.sizeThatFits(.unspecified).width)
            view.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: width, height: nil))
        }
    }
}
