import AVKit
import SwiftUI
import WebKit

@MainActor
final class Playback: WebSession, ObservableObject, WKScriptMessageHandler {
    enum Mode: Equatable { case loading, native, inline, website, error(String) }

    struct Transport {
        var available = false
        var playing = false
        var time = 0.0
        var duration = 0.0
        var seekable = false
    }

    @Published private(set) var mode: Mode = .loading
    @Published private(set) var status = "准备播放"
    @Published private(set) var transport = Transport()
    let player = AVPlayer()

    private var resolving: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var active = false
    private var manualWebsite = false
    private var generation = 0

    init(entry: URL) {
        super.init(entry: entry, autoplay: true)
        if let url = Bundle.main.url(forResource: "FilmMedia", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            let script = WKUserScript(source: source, injectionTime: .atDocumentEnd,
                                      forMainFrameOnly: true, in: .defaultClient)
            webView.configuration.userContentController.addUserScript(script)
        }
    }

    func start() {
        guard !active else { return }
        active = true
        webView.configuration.userContentController.add(self, contentWorld: .defaultClient, name: "filmState")
        open()
    }

    override func began() {
        generation += 1
        resolving?.cancel()
        clearNative()
        transport = Transport()
        status = "准备播放"
        mode = manualWebsite ? .website : .loading
        webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
    }

    override func loaded() {
        guard active, !manualWebsite else { return }
        resolving?.cancel()
        let current = generation
        resolving = Task { [weak self] in
            for attempt in 0..<36 {
                guard let self, self.isCurrent(current), !Task.isCancelled else { return }
                let result = try? await self.evaluate("window.missavFilm?.inspect()") as? [String: Any]
                guard self.isCurrent(current), !Task.isCancelled else { return }
                switch result?["kind"] as? String {
                case "gate":
                    self.mode = .error("请打开原网页完成站点验证，再切回 App 播放器。")
                    return
                case "video", "frame":
                    if let value = result?["url"] as? String, let url = URL(string: value),
                       ["https", "http"].contains(url.scheme) {
                        await self.prepareNative(url, generation: current)
                        return
                    }
                    if self.mode != .inline {
                        _ = await self.useInline(generation: current)
                    }
                    if result?["kind"] as? String == "frame" || (self.mode == .inline && attempt >= 12) { return }
                default: break
                }
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard let self, self.isCurrent(current), self.mode == .loading else { return }
            self.mode = .error("没有找到可播放的视频。可以重新载入，或打开原网页。")
        }
    }

    private func isCurrent(_ value: Int) -> Bool { active && !manualWebsite && generation == value }

    private func prepareNative(_ url: URL, generation current: Int) async {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        guard isCurrent(current), !Task.isCancelled else { return }
        let host = url.host?.lowercased() ?? ""
        let path = url.path.isEmpty ? "/" : url.path
        let applicable = cookies.filter { cookie in
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            let hostMatches = host == domain || (cookie.domain.hasPrefix(".") && host.hasSuffix("." + domain))
            let pathMatches = path == cookie.path || path.hasPrefix(cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/")
            return hostMatches && pathMatches && (!cookie.isSecure || url.scheme == "https") &&
                (cookie.expiresDate.map { $0 > Date() } ?? true)
        }
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: applicable])
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.isCurrent(current), self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    guard self.mode != .native else { return }
                    self.timeout?.cancel()
                    let position = self.transport.time
                    self.webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
                    self.mode = .native
                    if position > 0.5 { self.player.seek(to: CMTime(seconds: position, preferredTimescale: 600)) }
                    self.player.play()
                case .failed: self.fallBackToInline(current)
                default: break
                }
            }
        }
        playbackObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, self.mode == .native else { return }
                switch player.timeControlStatus {
                case .playing: self.status = "正在播放"
                case .paused: self.status = "已暂停"
                case .waitingToPlayAtSpecifiedRate: self.status = "正在缓冲"
                @unknown default: self.status = "准备播放"
                }
            }
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, !Task.isCancelled, self.isCurrent(current), item.status == .unknown else { return }
            self.fallBackToInline(current)
        }
    }

    private func fallBackToInline(_ current: Int) {
        let previousPosition = player.currentTime().seconds
        clearNative()
        Task {
            guard isCurrent(current) else { return }
            await webView.setAllMediaPlaybackSuspended(false)
            guard isCurrent(current) else { return }
            if await useInline(generation: current) {
                if previousPosition.isFinite && previousPosition > 1 {
                    seek(to: previousPosition)
                }
            } else if isCurrent(current) {
                mode = .error("当前片源无法在 App 播放器中打开。")
            }
        }
    }

    private func useInline(generation current: Int) async -> Bool {
        let focused = (try? await evaluate("window.missavFilm?.focus()") as? Bool) == true
        guard isCurrent(current), focused else { return false }
        mode = .inline
        return true
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard active, !manualWebsite, mode == .inline || mode == .loading,
              message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
        if body["lost"] as? Bool == true {
            transport = Transport()
            if mode == .inline { mode = .loading; loaded() }
            return
        }
        transport = Transport(available: body["controls"] as? Bool ?? false,
                              playing: body["playing"] as? Bool ?? false,
                              time: body["time"] as? Double ?? 0,
                              duration: body["duration"] as? Double ?? 0,
                              seekable: body["seekable"] as? Bool ?? false)
    }

    func togglePlayback() {
        guard mode == .inline else { return }
        resolving?.cancel()
        clearNative()
        Task { _ = try? await evaluate("window.missavFilm?.toggle()") }
    }

    func seek(to seconds: Double) {
        guard mode == .inline, seconds.isFinite else { return }
        resolving?.cancel()
        clearNative()
        Task { _ = try? await evaluate("window.missavFilm?.seek(\(max(0, seconds)))") }
    }

    func showWebsite() {
        manualWebsite = true
        generation += 1
        resolving?.cancel()
        clearNative()
        mode = .website
        Task {
            _ = try? await evaluate("window.missavFilm?.restore()")
            guard manualWebsite && active else { return }
            await webView.setAllMediaPlaybackSuspended(false)
            if webView.url == nil { open() }
        }
    }

    func useAppPlayer() {
        manualWebsite = false
        open()
    }

    override func failed(_ description: String) {
        guard mode != .native else { return }
        resolving?.cancel()
        clearNative()
        mode = .error(description)
    }

    private func clearNative() {
        timeout?.cancel()
        itemObservation = nil
        playbackObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func stop() {
        active = false
        generation += 1
        resolving?.cancel()
        clearNative()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "filmState", contentWorld: .defaultClient)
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
