import SwiftUI

let ink = Color(red: 0.05, green: 0.043, blue: 0.06)
let rose = Color(red: 1.0, green: 0.48, blue: 0.69)

struct HomeView: View {
    @ObservedObject var catalog: Catalog
    let openDetail: (Film) -> Void
    @State private var group: String?
    @State private var position = ScrollPosition(edge: .top)
    @State private var atTop = true

    private var groups: [String] {
        catalog.films.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } }
    }
    private var selection: String? { group.flatMap { groups.contains($0) ? $0 : nil } }
    private var visibleFilms: [Film] {
        catalog.films.filter { selection == nil || $0.group == selection }
    }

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
                    Menu {
                        if groups.count > 1, catalog.state == .ready {
                            Picker("栏目", selection: $group) {
                                Text("全部影片").tag(nil as String?)
                                ForEach(groups, id: \.self) { Text($0).tag(Optional($0)) }
                            }
                        }
                        Button("刷新首页", systemImage: "arrow.clockwise") { catalog.refresh() }
                    } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("首页选项")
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
                if let first = visibleFilms.first {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(selection ?? "首页精选")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        FilmTile(film: first, featured: true, openDetail: openDetail)
                            .id(first.id)
                            .accessibilityIdentifier("hero")
                    }
                    if visibleFilms.count > 1 {
                        HStack(alignment: .firstTextBaseline) {
                            Text(selection == nil ? "浏览影片" : "更多影片").font(.title2.bold())
                            Spacer()
                            Text("\(visibleFilms.count - 1) 部").font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityAddTraits(.isHeader)
                        FilmGrid(films: Array(visibleFilms.dropFirst()), openDetail: openDetail)
                    }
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
