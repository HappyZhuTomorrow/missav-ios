import AVKit
import SwiftUI
import WebKit

@MainActor
final class Playback: WebSession, ObservableObject, WKScriptMessageHandler {
    enum Mode: Equatable { case loading, native, error(String) }
    @Published private(set) var mode: Mode = .loading
    @Published private(set) var status = "正在读取片源"
    let player = AVPlayer()

    private var active = false
    private var generation = 0
    private var frames = [String: WKFrameInfo]()
    private var resolving: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var relay: MediaSessionRelay?
    private var source: FilmSource?
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var failureObserver: NSObjectProtocol?

    init(entry: URL) {
        super.init(entry: entry)
        // This off-screen document only resolves media metadata in the user's site session.
        webView.frame.size = CGSize(width: 390, height: 700)
        if let url = Bundle.main.url(forResource: "FilmMedia", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            let script = WKUserScript(source: source, injectionTime: .atDocumentEnd,
                                      forMainFrameOnly: false, in: .defaultClient)
            webView.configuration.userContentController.addUserScript(script)
        }
    }

    func start() {
        guard !active else { return }
        active = true
        webView.configuration.userContentController.add(self, contentWorld: .defaultClient, name: "filmFrame")
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        open()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard active, mode == .loading, !message.frameInfo.isMainFrame,
              let location = message.body as? String, let url = URL(string: location),
              ["https", "http"].contains(url.scheme), frames.count < 64 else { return }
        frames[location.components(separatedBy: "#")[0]] = message.frameInfo
    }

    override func began() {
        guard active else { return }
        reset()
        mode = .loading
        status = "正在读取片源"
        let current = generation
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard let self, !Task.isCancelled, self.generation == current, self.source == nil else { return }
            self.showError("站点未及时返回片源，请稍后重试。")
        }
    }

    private func inspect() async -> [String: Any]? {
        var frame: WKFrameInfo?
        for _ in 0..<4 {
            let value = try? await webView.evaluateJavaScript("window.missavFilm?.inspect()", in: frame,
                                                               contentWorld: .defaultClient) as? [String: Any]
            guard value?["kind"] as? String == "frame" else { return value }
            guard let key = value?["url"] as? String, let child = frames[key.components(separatedBy: "#")[0]] else { return nil }
            frame = child
        }
        return nil
    }

    override func loaded() {
        guard active, source == nil else { return }
        resolving?.cancel()
        let current = generation
        resolving = Task { [weak self] in
            for _ in 0..<36 {
                guard let self, !Task.isCancelled, self.active, self.generation == current else { return }
                let value = await self.inspect()
                guard !Task.isCancelled, self.generation == current else { return }
                switch value?["kind"] as? String {
                case "gate":
                    self.showError("站点要求验证。请返回首页完成验证，再重新打开影片。")
                    return
                case "protected":
                    self.showError("此片源需要站点授权的内容许可证，当前无法交给系统播放器。")
                    return
                case "browserOnly":
                    self.showError("此片源只提供浏览器媒体流，无法交给系统播放器。")
                    return
                case "media":
                    if let value, let source = await self.makeSource(value),
                       !Task.isCancelled, self.generation == current {
                        self.timeout?.cancel()
                        self.source = source
                        self.frames.removeAll()
                        let cookies = source.cookies.filter { cookie in
                            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                            let host = source.url.host?.lowercased() ?? ""
                            let urlPath = source.url.path.isEmpty ? "/" : source.url.path
                            let prefix = cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/"
                            return (host == domain || (cookie.domain.hasPrefix(".") && host.hasSuffix("." + domain))) &&
                                (urlPath == cookie.path || urlPath.hasPrefix(prefix)) && (!cookie.isSecure || source.url.scheme == "https")
                        }
                        self.install(AVURLAsset(url: source.url, options: [
                            AVURLAssetHTTPCookiesKey: cookies, AVURLAssetHTTPUserAgentKey: source.userAgent
                        ]), resumeAt: 0)
                        return
                    }
                default: break
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard let self, !Task.isCancelled, self.active, self.generation == current else { return }
            self.showError("站点未提供可由系统播放器读取的影片地址。")
        }
    }

    private func makeSource(_ value: [String: Any]) async -> FilmSource? {
        guard let address = value["url"] as? String, let url = URL(string: address),
              let document = value["page"] as? String, let page = URL(string: document),
              let userAgent = value["userAgent"] as? String, !userAgent.isEmpty else { return nil }
        let origins = Set((value["origins"] as? [String] ?? []).compactMap(URL.init(string:)).map(FilmSource.origin))
            .union([FilmSource.origin(url), FilmSource.origin(page)])
        let hosts = origins.compactMap { URL(string: $0)?.host?.lowercased() }
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies().filter { cookie in
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            return (cookie.expiresDate.map { $0 > Date() } ?? true) &&
                hosts.contains { $0 == domain || (cookie.domain.hasPrefix(".") && $0.hasSuffix("." + domain)) }
        }
        let result = FilmSource(url: url, page: page, userAgent: userAgent,
                                referrerPolicy: value["policy"] as? String ?? "strict-origin-when-cross-origin",
                                cors: value["cors"] as? Bool ?? false, origins: origins, cookies: cookies)
        return result.permits(url) ? result : nil
    }

    private func install(_ asset: AVURLAsset, resumeAt seconds: Double) {
        removeItem()
        status = "正在缓冲"
        let item = AVPlayerItem(asset: asset)
        failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                                                   object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.recover(item) }
        }
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.active, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.mode = .native
                    if seconds.isFinite && seconds > 0.5 { self.player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) }
                    self.player.play()
                case .failed: self.recover(item)
                default: break
                }
            }
        }
        playbackObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                switch player.timeControlStatus {
                case .playing: self.timeout?.cancel(); self.status = "正在播放"
                case .paused: self.status = "已暂停"
                case .waitingToPlayAtSpecifiedRate: self.status = "正在缓冲"; self.armTimeout(for: item)
                @unknown default: break
                }
            }
        }
        player.replaceCurrentItem(with: item)
        armTimeout(for: item)
    }

    private func armTimeout(for item: AVPlayerItem) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(16))
            guard let self, !Task.isCancelled, self.player.currentItem === item,
                  item.status == .unknown || self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
            self.recover(item)
        }
    }

    private func recover(_ item: AVPlayerItem) {
        guard active, player.currentItem === item, let source else { return }
        guard relay == nil else { return showError("系统播放器无法读取此片源。站点可能已更新授权，或该片源不支持原生播放。") }
        let position = player.currentTime().seconds
        removeItem()
        mode = .loading
        status = "正在使用站点会话连接片源"
        let next = MediaSessionRelay(source: source)
        relay = next
        let current = generation
        resolving = Task { [weak self] in
            do {
                let local = try await next.start()
                guard let self, self.active, !Task.isCancelled, self.generation == current, self.relay === next else {
                    next.stop()
                    return
                }
                self.install(AVURLAsset(url: local), resumeAt: position)
            } catch {
                guard let self, self.active, self.generation == current else { return }
                self.showError("无法建立媒体会话，请重新载入影片。")
            }
        }
    }

    override func failed(_ description: String) {
        if active && source == nil { showError(description) }
    }

    private func removeItem() {
        timeout?.cancel()
        itemObservation = nil
        playbackObservation = nil
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func reset() {
        generation += 1
        resolving?.cancel()
        removeItem()
        relay?.stop()
        relay = nil
        source = nil
        frames.removeAll()
    }

    private func showError(_ message: String) {
        reset()
        mode = .error(message)
    }

    func stop() {
        active = false
        reset()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "filmFrame", contentWorld: .defaultClient)
        webView.stopLoading()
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
