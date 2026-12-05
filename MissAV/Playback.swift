import AVKit
import SwiftUI
import WebKit

@MainActor
final class Playback: WebSession, ObservableObject, WKScriptMessageHandler {
    enum Mode: Equatable { case loading, native, website, error(String) }
    @Published private(set) var mode: Mode = .loading
    @Published private(set) var status = "准备播放"
    @Published private(set) var webPlaying = false
    let player = AVPlayer()
    private var resolving: Task<Void, Never>?
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var prefersWeb = false
    private var isActive = false

    private static let mainVideo = """
    const videos = [...document.querySelectorAll('video')].filter(v =>
      !v.closest('a[href], .thumbnail, [class*="preview"], [class*="trailer"]'));
    const area = v => v.clientWidth * v.clientHeight;
    const main = videos.find(v => v.matches('video#player, #player video, .plyr video, .video-js video'))
      || videos.sort((a, b) => area(b) - area(a))[0];
    """

    init(entry: URL) { super.init(entry: entry, autoplay: true) }
    func start() {
        guard !isActive else { return }
        isActive = true
        webView.configuration.userContentController.add(self, contentWorld: .defaultClient, name: "mediaState")
        open()
    }

    override func began() {
        clearPlayer()
        webPlaying = false
        mode = prefersWeb ? .website : .loading
    }

    override func loaded() {
        guard isActive else { return }
        if prefersWeb { attachWebPlayback(); return }
        resolving?.cancel()
        resolving = Task { [weak self] in
            let script = """
            (() => {
              \(Self.mainVideo)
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
        mode = .website
        webView.setAllMediaPlaybackSuspended(false) { [weak self] in self?.attachWebPlayback() }
    }

    private func attachWebPlayback() {
        guard isActive, mode == .website else { return }
        // The tap on the native card expresses play intent. Keep the site's controls available.
        let script = """
        (() => {
          const primaryVideo = () => {
            \(Self.mainVideo)
            return main;
          };
          if (!window.missavMediaObserver) {
            let last = false;
            const observe = e => {
              const v = e.target;
              if (!(v instanceof HTMLVideoElement) || v !== primaryVideo()) return;
              const playing = !v.paused && !v.ended && v.readyState >= 2 && v.currentTime > 0.25;
              if (playing === last) return;
              last = playing;
              window.webkit.messageHandlers.mediaState.postMessage(playing);
            };
            for (const event of ["timeupdate", "pause", "ended", "waiting"]) {
              document.addEventListener(event, observe, true);
            }
            window.missavMediaObserver = true;
          }
          const main = primaryVideo();
          if (!main || document.querySelector('dialog[open], [role="dialog"][aria-modal="true"]')) return;
          main.scrollIntoView({block: 'center', behavior: 'instant'});
          if (main.currentSrc || main.src || main.srcObject) main.play().catch(() => {});
        })()
        """
        Task { [weak self] in _ = try? await self?.evaluate(script) }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, mode == .website, let playing = message.body as? Bool else { return }
        webPlaying = playing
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
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "mediaState", contentWorld: .defaultClient)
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
