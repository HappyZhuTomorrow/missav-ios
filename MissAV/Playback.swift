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
        super.init(entry: entry, autoplay: true)
        // Only AVPlayer presents media. WebKit may briefly initialize the selected film muted.
        webView.frame.size = CGSize(width: 390, height: 700)
        let scripts: [(String, WKContentWorld)] = [("PlaylistObserver", .page), ("FilmMedia", .defaultClient)]
        for (name, world) in scripts {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
                  let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let script = WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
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
              let slot = message.body as? String, UUID(uuidString: slot) != nil,
              frames[slot] != nil || frames.count < 64 else { return }
        frames[slot] = message.frameInfo
    }

    override func began() {
        guard active else { return }
        reset()
        mode = .loading
        status = "正在读取片源"
        let current = generation
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(40))
            guard let self, !Task.isCancelled, self.generation == current, self.source == nil else { return }
            self.showError("站点未及时返回片源，请稍后重试。")
        }
    }

    private func inspect(stage: String) async -> [String: Any]? {
        var frame: WKFrameInfo?
        for _ in 0..<4 {
            let records = try? await webView.evaluateJavaScript("window.__missavObservedHLS?.() || []", in: frame,
                                                                 contentWorld: .page) as? [[String: Any]]
            guard !Task.isCancelled else { return nil }
            let value = try? await webView.callAsyncJavaScript("return window.missavFilm?.inspect(records, stage)",
                arguments: ["records": records ?? [], "stage": stage], in: frame, contentWorld: .defaultClient) as? [String: Any]
            guard value?["kind"] as? String == "frame" else { return value }
            guard let slot = value?["slot"] as? String, let child = frames[slot] else { return nil }
            frame = child
        }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { loaded() }

    override func loaded() {
        guard active, mode == .loading, source == nil, resolving == nil else { return }
        let current = generation
        resolving = Task { [weak self] in
            var primed = false
            for attempt in 0..<60 {
                guard let self, !Task.isCancelled, self.active, self.generation == current else { return }
                if attempt == 5 { self.status = "正在从当前会话查找 HLS 播放列表" }
                let stage = attempt < 5 ? "passive" : (primed ? "load" : "prepare")
                let value = await self.inspect(stage: stage)
                guard !Task.isCancelled, self.generation == current else { return }
                switch value?["kind"] as? String {
                case "gate":
                    self.showError("站点要求验证。请返回首页完成验证，再重新打开影片。")
                    return
                case "protected":
                    self.showError("此片源需要站点授权的内容许可证，当前无法交给系统播放器。")
                    return
                case "prime":
                    await self.webView.setAllMediaPlaybackSuspended(false)
                    primed = true
                case "media":
                    if let value, let source = await self.makeSource(value),
                       !Task.isCancelled, self.generation == current {
                        self.timeout?.cancel()
                        self.source = source
                        self.webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
                        self.frames.removeAll()
                        let cookies = source.cookies.filter { cookie in
                            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                            let host = source.url.host?.lowercased() ?? ""
                            let urlPath = source.url.path.isEmpty ? "/" : source.url.path
                            let prefix = cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/"
                            return (host == domain || (cookie.domain.hasPrefix(".") && host.hasSuffix("." + domain))) &&
                                (urlPath == cookie.path || urlPath.hasPrefix(prefix)) && (!cookie.isSecure || source.url.scheme == "https")
                        }
                        var options: [String: Any] = [
                            AVURLAssetHTTPCookiesKey: cookies, AVURLAssetHTTPUserAgentKey: source.userAgent
                        ]
                        if source.playlists.contains(source.url) { options[AVURLAssetOverrideMIMETypeKey] = "application/vnd.apple.mpegurl" }
                        self.install(AVURLAsset(url: source.url, options: options), resumeAt: 0)
                        return
                    }
                default: break
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard let self, !Task.isCancelled, self.active, self.generation == current else { return }
            self.showError("在当前会话中未找到可由系统播放器读取的 HLS 播放列表或影片地址。")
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
        let playlists = Set((value["playlists"] as? [String] ?? []).compactMap(URL.init(string:)))
        let result = FilmSource(url: url, page: page, userAgent: userAgent,
                                referrerPolicy: value["policy"] as? String ?? "strict-origin-when-cross-origin",
                                cors: value["cors"] as? Bool ?? false, origins: origins, cookies: cookies, playlists: playlists)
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
        resolving = nil
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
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
