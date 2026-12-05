import SwiftUI

private let ink = Color(red: 0.05, green: 0.043, blue: 0.06)
private let rose = Color(red: 1.0, green: 0.48, blue: 0.69)

struct HomeView: View {
    @StateObject private var catalog = Catalog()
    @State private var group: String?
    @State private var path: [Film] = []

    private var groups: [String] {
        catalog.films.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } }
    }
    private var selection: String? { group.flatMap { groups.contains($0) ? $0 : nil } }
    private var visibleFilms: [Film] {
        catalog.films.filter { selection == nil || $0.group == selection }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                SiteView(webView: catalog.webView)
                    .opacity(catalog.state == .website ? 1 : 0)
                    .allowsHitTesting(catalog.state == .website)
                    .accessibilityHidden(catalog.state != .website)
                switch catalog.state {
                case .ready:
                    catalogue
                case .loading:
                    ink.ignoresSafeArea()
                    ProgressView("正在载入首页")
                case .error(let message):
                    ink.ignoresSafeArea()
                    LoadError(message: message, retry: catalog.open)
                case .website:
                    EmptyView()
                }
            }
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
                        Button("刷新首页", systemImage: "arrow.clockwise") { catalog.open() }
                    } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("首页选项")
                }
            }
            .navigationDestination(for: Film.self) { PlayerView(film: $0) }
            .onAppear { catalog.activate() }
            .onDisappear { catalog.deactivate() }
        }
        .tint(rose)
    }

    private var catalogue: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let first = visibleFilms.first {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(selection ?? "首页精选")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Button { path.append(first) } label: { HeroCard(film: first) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("播放，" + first.title)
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
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 330), spacing: 14)],
                                  alignment: .leading, spacing: 22) {
                            ForEach(visibleFilms.dropFirst()) { film in
                                Button { path.append(film) } label: { FilmCard(film: film) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("播放，" + film.title)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: 1040)
            .frame(maxWidth: .infinity)
        }
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.076, blue: 0.115), ink],
                                   startPoint: .topLeading, endPoint: .center).ignoresSafeArea())
    }
}

private struct Cover: View {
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

private struct HeroCard: View {
    let film: Film
    var body: some View {
        Color.clear.aspectRatio(1.46, contentMode: .fit)
            .overlay { Cover(film: film) }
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
                    Label("播放", systemImage: "play.fill")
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

private struct FilmCard: View {
    let film: Film
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear.aspectRatio(1.63, contentMode: .fit)
                .overlay { Cover(film: film) }
                .clipped()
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
