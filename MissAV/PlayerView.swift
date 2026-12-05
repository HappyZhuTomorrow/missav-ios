import SwiftUI

struct PlayerView: View {
    let film: Film
    @StateObject private var session: Playback
    @State private var expanded = false

    init(film: Film) {
        self.film = film
        _session = StateObject(wrappedValue: Playback(entry: film.url))
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height * 1.4
            let fill = expanded || wide || session.mode == .website
            VStack(spacing: 0) {
                screen
                    .frame(maxWidth: .infinity)
                    .frame(height: fill ? nil : min(proxy.size.width * 9 / 16, proxy.size.height * 0.55))
                    .frame(maxHeight: fill ? .infinity : nil)
                if session.mode == .inline {
                    InlineControls(session: session, expanded: $expanded)
                }
                if !fill {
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
        .navigationTitle(session.mode == .website ? "原网页" : "影片")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(expanded ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(expanded)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if session.mode == .website {
                        Button("切回 App 播放器", systemImage: "play.rectangle") { session.useAppPlayer() }
                    } else {
                        Button("打开原网页", systemImage: "safari") { session.showWebsite() }
                    }
                    Button("重新载入影片", systemImage: "arrow.clockwise") { session.open() }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("播放选项")
            }
        }
        .onChange(of: session.mode) { _, mode in if mode != .inline { expanded = false } }
        .onAppear { session.start() }
        .onDisappear { session.stop() }
    }

    private var screen: some View {
        let visibleWeb = session.mode == .inline || session.mode == .website
        return ZStack {
            // Keep the same web view attached when switching presentation or entering full screen.
            SiteView(webView: session.webView)
                .allowsHitTesting(visibleWeb)
                .accessibilityHidden(!visibleWeb)
            switch session.mode {
            case .native:
                Color.black
                MovieSurface(player: session.player)
            case .loading:
                Color.black
                ProgressView("正在打开影片")
            case .error(let message):
                Color.black
                VStack(spacing: 14) {
                    Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack {
                        Button("重新载入") { session.useAppPlayer() }
                        Button("打开原网页") { session.showWebsite() }
                    }
                    .buttonStyle(.glass)
                }
                .padding()
            case .inline, .website:
                EmptyView()
            }
        }
        .clipped()
    }
}

private struct InlineControls: View {
    @ObservedObject var session: Playback
    @Binding var expanded: Bool
    @State private var scrubTime: Double?

    private func clock(_ value: Double) -> String {
        let seconds = Int(max(0, value.rounded(.down)))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        let media = session.transport
        HStack(spacing: 12) {
            if media.available {
                Button(action: session.togglePlayback) {
                    Image(systemName: media.playing ? "pause.fill" : "play.fill")
                        .frame(width: 22, height: 30)
                }
                .buttonStyle(.glass)
                .accessibilityLabel(media.playing ? "暂停" : "播放")
                Text(clock(scrubTime ?? media.time))
                    .font(.caption.monospacedDigit())
                if media.duration > 0 {
                    Slider(value: Binding(get: { min(media.duration, scrubTime ?? media.time) },
                                          set: { scrubTime = $0 }),
                           in: 0...media.duration, onEditingChanged: { editing in
                        if !editing, let value = scrubTime {
                            session.seek(to: value)
                            scrubTime = nil
                        }
                    })
                    .disabled(!media.seekable)
                    .accessibilityLabel("播放进度")
                    Text(clock(media.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    Spacer()
                }
            } else {
                Spacer()
            }
            Button { expanded.toggle() } label: {
                Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 22, height: 30)
            }
            .buttonStyle(.glass)
            .accessibilityLabel(expanded ? "退出全屏" : "全屏播放")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
