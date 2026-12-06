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
            .onAppear { catalog.activate() }
            .onDisappear { catalog.deactivate() }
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
                    Button("刷新推荐", systemImage: "arrow.clockwise", action: refreshRecommendations)
                }
            }
    }

    private func returnToTopOrRefresh() {
        if catalog.state == .website {
            let scroll = catalog.webView.scrollView
            let top = -scroll.adjustedContentInset.top
            if scroll.contentOffset.y > top + 1 {
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: true)
            } else { refreshRecommendations() }
        } else if catalog.state == .ready && !atTop {
            withAnimation { position.scrollTo(edge: .top) }
        } else {
            refreshRecommendations()
        }
    }

    private func refreshRecommendations() {
        position.scrollTo(edge: .top)
        atTop = true
        catalog.refresh()
    }

    private var catalogue: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("推荐给你").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if catalog.state == .loading || catalog.isRetrying {
                    ProgressView("正在更新推荐")
                } else if case .error(let message) = catalog.state {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                        Button("重新载入", action: refreshRecommendations).buttonStyle(.glass)
                    }
                }
                if let first = catalog.films.first {
                    FilmTile(film: first, featured: true, openDetail: openDetail)
                        .id(first.id).accessibilityIdentifier("hero")
                    FilmGrid(films: Array(catalog.films.dropFirst()), openDetail: openDetail)
                } else {
                    Text("站点暂无推荐影片").foregroundStyle(.secondary)
                }
                CatalogContinuation(catalog: catalog)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: 1040)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .refreshable { refreshRecommendations() }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top <= 1
        } action: { _, value in atTop = value }
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.076, blue: 0.115), ink],
                                   startPoint: .topLeading, endPoint: .center).ignoresSafeArea())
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

struct FilmCoverMetadata: View {
    let film: Film

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(film.badges, id: \.self) { badge in
                    Text(badge)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.indigo.opacity(0.9), in: .rect(cornerRadius: 5))
                }
            }
            Spacer(minLength: 0)
            if let duration = film.duration {
                Text(duration).monospacedDigit()
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.76), in: .rect(cornerRadius: 5))
                    .fixedSize()
            }
        }
        .font(.caption.weight(.medium)).foregroundStyle(.white)
        .padding(5).allowsHitTesting(false)
    }
}

struct FilmCard: View {
    let film: Film
    let previewing: Bool
    let featured: Bool
    let tapLabel: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear.aspectRatio(16.0 / 9, contentMode: .fit)
                .overlay { Cover(film: film); if previewing { ThumbnailPreview(film: film) } }
                .clipped()
                .overlay(alignment: .topLeading) {
                    if previewing || featured {
                        Text(tapLabel).font(.caption2.bold()).foregroundStyle(.white).padding(5)
                            .background(.black.opacity(0.7), in: .capsule).padding(6)
                    }
                }
                .overlay(alignment: .bottom) { FilmCoverMetadata(film: film) }
                .clipShape(.rect(cornerRadius: featured ? 12 : 6))
            Text(film.title)
                .font(featured ? .title3.weight(.semibold) : .subheadline)
                .multilineTextAlignment(.leading).lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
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
