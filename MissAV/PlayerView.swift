import SwiftUI

struct PlayerView: View {
    let film: Film
    @StateObject private var session: Playback

    init(film: Film) {
        self.film = film
        _session = StateObject(wrappedValue: Playback(entry: film.url))
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height * 1.4
            VStack(spacing: 0) {
                ZStack {
                    Color.black
                    switch session.mode {
                    case .native:
                        MovieSurface(player: session.player)
                    case .loading:
                        ProgressView(session.status)
                    case .error(let message):
                        VStack(spacing: 12) {
                            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("重新载入影片", action: session.open).buttonStyle(.glass)
                        }
                        .padding()
                    }
                }
                .frame(height: wide ? nil : min(proxy.size.width * 9 / 16, proxy.size.height * 0.55))
                if !wide {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(film.code).font(.caption.monospaced().bold()).foregroundStyle(.tint)
                                Spacer()
                                if session.mode == .native {
                                    Text(session.status).font(.caption).foregroundStyle(.secondary)
                                        .accessibilityIdentifier("playbackStatus")
                                }
                            }
                            Text(film.title).font(.title2.bold())
                            if let duration = film.duration {
                                Label(duration, systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(20)
                        .frame(maxWidth: 900)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("影片")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("重新载入影片", systemImage: "arrow.clockwise", action: session.open)
            }
        }
        .onAppear { session.start() }
        .onDisappear { session.stop() }
    }
}
