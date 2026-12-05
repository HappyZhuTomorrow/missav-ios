import AVKit
import SwiftUI
import WebKit

@MainActor
final class Playback: WebSession, ObservableObject {
    enum Mode: Equatable { case loading, native, website, error(String) }
    @Published private(set) var mode: Mode = .loading
    @Published private(set) var status = "准备播放"
    let player = AVPlayer()
    private var resolving: Task<Void, Never>?
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var prefersWeb = false
    private var isActive = false

    func start() {
        isActive = true
        open()
    }

    override func began() {
        clearPlayer()
        mode = prefersWeb ? .website : .loading
    }

    override func loaded() {
        guard isActive, !prefersWeb else { return }
        resolving?.cancel()
        resolving = Task { [weak self] in
            let script = """
            (() => {
              const videos = [...document.querySelectorAll('video')].filter(v =>
                !v.closest('a[href], .thumbnail, [class*="preview"], [class*="trailer"]'));
              const area = v => v.clientWidth * v.clientHeight;
              const main = videos.find(v => v.matches('video#player, #player video, .plyr video, .video-js video'))
                || videos.sort((a, b) => area(b) - area(a))[0];
              if (!main) return '';
              const sources = [main.currentSrc, main.src, ...Array.from(main.querySelectorAll('source'), s => s.src)];
              return sources.find(s => /^https?:/.test(s) && !/(?:preview|trailer)[.-]/i.test(s)) || '';
            })()
            """
            for _ in 0..<8 {
                guard let self, !Task.isCancelled else { return }
                if let value = try? await self.evaluate(script) as? String,
                   let url = URL(string: value), ["https", "http"].contains(url.scheme),
                   !Task.isCancelled {
                    self.prepare(url)
                    // A CDN may require the original page's playback context.
                    try? await Task.sleep(for: .seconds(10))
                    if !Task.isCancelled && self.mode == .loading { self.showWebsite() }
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if !Task.isCancelled { self?.showWebsite(manual: false) }
        }
    }

    private func prepare(_ url: URL) {
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.isActive, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
                    self.mode = .native
                    self.player.play()
                case .failed: self.showWebsite()
                default: break
                }
            }
        }
        playbackObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self else { return }
                switch player.timeControlStatus {
                case .playing: self.status = "正在播放"
                case .paused: self.status = "已暂停"
                case .waitingToPlayAtSpecifiedRate: self.status = "正在缓冲"
                @unknown default: self.status = "准备播放"
                }
            }
        }
    }

    func showWebsite(manual: Bool = true) {
        prefersWeb = manual
        clearPlayer()
        webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        mode = .website
    }

    override func failed(_ description: String) {
        guard mode != .native else { return }
        clearPlayer()
        mode = .error(description)
    }

    private func clearPlayer() {
        resolving?.cancel()
        itemObservation = nil
        playbackObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func stop() {
        isActive = false
        clearPlayer()
        webView.stopLoading()
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
    }
}

struct MovieSurface: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}
