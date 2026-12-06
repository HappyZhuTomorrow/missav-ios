import AVFoundation
import Combine
import SwiftUI

@MainActor
final class CardPreviewSelection: ObservableObject {
    let stopAll = PassthroughSubject<Void, Never>()
}

struct FilmTile: View {
    let film: Film
    var featured = false
    let openDetail: (Film) -> Void
    @EnvironmentObject private var previews: CardPreviewSelection
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("library.cardPreviews") private var enabled = true
    @State private var isPreviewActive = false

    private var previewing: Bool { enabled && isPreviewActive }
    private var tapLabel: String { enabled && !previewing ? "预览影片" : "查看详情" }

    var body: some View {
        Button {
            if enabled && !previewing {
                setPreviewActive(true)
            } else {
                stop()
                openDetail(film)
            }
        } label: {
            FilmCard(film: film, previewing: previewing, featured: featured, tapLabel: tapLabel)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(([tapLabel, film.title] + film.badges + [film.duration].compactMap { $0 }).joined(separator: "，"))
        .accessibilityAction(named: "查看详情") { stop(); openDetail(film) }
        .contextMenu {
            Button("查看详情", systemImage: "info.circle") { stop(); openDetail(film) }
            FavoriteAction(film: film)
        }
        .onScrollVisibilityChange(threshold: 0.1) { visible in if !visible { stop() } }
        .onReceive(previews.stopAll) { _ in stop() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { stop() } }
        .onChange(of: enabled) { _, value in if !value { stop() } }
        .onDisappear(perform: stop)
    }

    private func stop() {
        if isPreviewActive { setPreviewActive(false) }
    }

    private func setPreviewActive(_ value: Bool) {
        withTransaction(\.scrollContentOffsetAdjustmentBehavior, .disabled) {
            isPreviewActive = value
        }
    }
}

struct VideoLayer: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspect

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ surface: Surface, context: Context) {
        surface.videoLayer.videoGravity = gravity
        surface.videoLayer.player = player
    }
    static func dismantleUIView(_ surface: Surface, coordinator: ()) { surface.videoLayer.player = nil }
}

struct ThumbnailPreview: View {
    let film: Film
    @State private var useExcerpt = false

    var body: some View {
        Group {
            if let url = film.preview, !useExcerpt {
                PreviewClip(url: url) { useExcerpt = true }
            } else {
                FilmExcerpt(film: film)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct PreviewClip: View {
    @State private var player = AVPlayer()
    @State private var item: AVPlayerItem
    @State private var started = false
    let useExcerpt: () -> Void

    init(url: URL, useExcerpt: @escaping () -> Void) {
        _item = State(initialValue: AVPlayerItem(url: url))
        self.useExcerpt = useExcerpt
    }

    var body: some View {
        VideoLayer(player: player, gravity: .resizeAspectFill)
            .overlay { if !started { ProgressView().tint(.white) } }
            .onAppear {
                player.isMuted = true
                player.preventsDisplaySleepDuringVideoPlayback = false
                player.replaceCurrentItem(with: item)
                player.play()
            }
            .onReceive(player.publisher(for: \.timeControlStatus)) { if $0 == .playing { started = true } }
            .onReceive(item.publisher(for: \.status)) { if $0 == .failed { useExcerpt() } }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)) { _ in useExcerpt() }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)) { _ in
                player.seek(to: .zero)
                player.play()
            }
            .task {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                if !started { useExcerpt() }
            }
            .onDisappear { player.pause(); player.replaceCurrentItem(with: nil) }
    }
}

private struct FilmExcerpt: View {
    @StateObject private var session: Playback
    @State private var confirmingSite = false

    init(film: Film) {
        _session = StateObject(wrappedValue: Playback(entry: film.url, excerptLength: 10))
    }

    var body: some View {
        ZStack {
            switch session.mode {
            case .native: VideoLayer(player: session.player, gravity: .resizeAspectFill)
            case .loading: ProgressView().tint(.white)
            case .error:
                Text("预览不可用").font(.caption.bold())
                    .padding(6).background(.black.opacity(0.7), in: .capsule)
            }
        }
        .onAppear {
            session.player.isMuted = true
            session.player.preventsDisplaySleepDuringVideoPlayback = false
            session.start(at: 0, rate: 1, volume: 0)
        }
        .modifier(PlaybackVerification(session: session, presented: $confirmingSite))
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let ended = note.object as? AVPlayerItem, ended === session.player.currentItem else { return }
            session.player.seek(to: .zero)
            session.player.play()
        }
        .onDisappear { session.stop(afterVerification: confirmingSite) }
    }
}
