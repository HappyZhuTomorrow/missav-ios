import SwiftUI

struct FilmDetail: View {
    private let original: Film
    let openDetail: (Film) -> Void
    let openCollection: (CatalogLink) -> Void
    @StateObject private var page: Catalog
    @EnvironmentObject private var library: FilmLibrary
    @EnvironmentObject private var previews: CardPreviewSelection
    @State private var playerFilm: Film?
    @State private var recordingPlayback = false
    @State private var diagnosticHistory = [NativePlaybackTrace]()
    @State private var showingSite = false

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
                    EpisodePicker(episodes: page.episodes, current: film, select: openDetail)
                    Divider()
                    if let metadata = page.metadata {
                        if !metadata.actors.isEmpty { metadataRow("演员", links: metadata.actors) }
                        if !metadata.tags.isEmpty { metadataRow("标签", links: metadata.tags) }
                        if !metadata.actors.isEmpty || !metadata.tags.isEmpty { Divider().padding(.vertical, 2) }
                        if page.site == .missav || metadata.hasRelatedSection { relatedSection }
                    }
                    switch page.state {
                    case .ready: EmptyView()
                    case .loading: ProgressView("正在读取影片资料")
                    case .website:
                        Button("重新打开站点验证") { showingSite = true }.buttonStyle(.glass)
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("诊断原生播放", systemImage: "waveform.path.ecg") { startPlayback(recording: true) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.accessibilityLabel("影片选项")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear { page.activate() }
        .onDisappear { page.deactivate() }
        .onChange(of: page.metadata?.title) { _, _ in library.updateMetadata(from: [film]) }
        .onChange(of: page.films) { _, related in library.updateMetadata(from: related) }
        .modifier(CatalogVerification(catalog: page, presented: $showingSite))
        .fullScreenCover(item: $playerFilm) { selected in
            PlayerView(film: selected, episodes: page.episodes,
                       diagnosticHistory: recordingPlayback ? diagnosticHistory : []).preferredColorScheme(.dark)
        }
    }

    private func play() { startPlayback(recording: false) }

    private func startPlayback(recording: Bool) {
        previews.stopAll.send()
        recordingPlayback = recording
        if recording {
            diagnosticHistory = Array(diagnosticHistory.filter { $0.filmKey == film.libraryKey }.suffix(2))
            diagnosticHistory.append(NativePlaybackTrace(film: film))
        }
        playerFilm = film
    }

    @ViewBuilder
    private var relatedSection: some View {
        Text("相关推荐").font(.title3.bold()).accessibilityAddTraits(.isHeader)
        if !page.films.isEmpty {
            FilmGrid(films: page.films, openDetail: openDetail)
        } else if !page.finishedReadingRelated {
            ProgressView("正在载入相关推荐")
        } else {
            Text("暂未读到站点推荐").font(.subheadline).foregroundStyle(.secondary)
            Button("重新读取推荐", action: page.rereadRelated).buttonStyle(.glass)
        }
    }

    private func metadataRow(_ title: String, links: [CatalogLink]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary)
            DetailLinkLayout {
                ForEach(links) { link in
                    Button(link.name) { openCollection(link) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
        }.font(.subheadline)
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
