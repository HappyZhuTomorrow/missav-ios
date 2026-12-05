import SwiftUI

struct PlayerView: View {
    let film: Film
    @StateObject private var session: Playback

    init(film: Film) {
        self.film = film
        _session = StateObject(wrappedValue: Playback(entry: film.url))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SiteView(webView: session.webView)
                .opacity(session.mode == .website ? 1 : 0)
                .allowsHitTesting(session.mode == .website)
                .accessibilityHidden(session.mode != .website)
            switch session.mode {
            case .native:
                GeometryReader { proxy in
                    if proxy.size.width > proxy.size.height * 1.4 {
                        MovieSurface(player: session.player)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                MovieSurface(player: session.player)
                                    .aspectRatio(16 / 9, contentMode: .fit)
                                    .frame(maxWidth: .infinity)
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text(film.code).font(.caption.monospaced().bold()).foregroundStyle(.tint)
                                        Spacer()
                                        Label(session.status, systemImage: "waveform")
                                            .font(.caption).foregroundStyle(.secondary)
                                            .accessibilityIdentifier("playbackStatus")
                                    }
                                    Text(film.title).font(.title2.bold())
                                    if let duration = film.duration {
                                        Label(duration, systemImage: "clock").font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                    }
                }
            case .loading:
                ProgressView("正在打开影片")
            case .error(let message):
                LoadError(message: message, retry: session.open)
            case .website:
                EmptyView()
            }
        }
        .navigationTitle(session.mode == .website ? (session.webPlaying ? "网页播放中" : "网页播放器") : "影片")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if session.mode != .website {
                        Button("使用网页播放器", systemImage: "safari") { session.showWebsite() }
                    }
                    Button("重新载入影片", systemImage: "arrow.clockwise") { session.open() }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("播放选项")
            }
        }
        .onAppear { session.start() }
        .onDisappear { session.stop() }
    }
}
