import AVKit
import SwiftUI
import WebKit

@MainActor
final class Playback: WebSession, ObservableObject, WKScriptMessageHandler, WKHTTPCookieStoreObserver {
    enum Mode: Equatable { case loading, native, error(String) }
    @Published private(set) var mode: Mode = .loading
    @Published private(set) var status = "正在读取片源"
    struct Timeline: Equatable {
        var elapsed = 0.0
        var start = 0.0
        var end = 0.0
        var duration = 0.0
        var canSeek: Bool { end > start }
    }
    @Published private(set) var timeline = Timeline()
    @Published private(set) var playing = false
    @Published private(set) var hasPlayed = false
    enum SiteRecovery: Equatable { case verification, webPlayback }
    @Published private(set) var siteRecovery: SiteRecovery?
    @Published private(set) var episodes: [Film] = []
    private var visitedSitePage: SiteRecovery?
    private var webMediaSuspended = false
    let player = AVPlayer()
    private var timeObserver: Any?
    private var pendingSeek: Double?
    private var seekSequence = 0
    private var resumeTime = 0.0
    private var wantsPlayback = true
    private var renewals = 0
    private var refreshedAfterDenial = false
    private var cookieSync: Task<Void, Never>?
    private var playingSince: Date?
    private var lastFailure: String?

    private var active = false
    private var stopAfterVerification = false
    private var generation = 0
    private var frames = [String: WKFrameInfo]()
    private var resolving: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var relay: MediaSessionRelay?
    private var source: FilmSource?
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var failureObserver: NSObjectProtocol?

    private let excerptLength: Double?
    private let readsEpisodes: Bool
    var usingSystemControls = false

    init(entry: URL, excerptLength: Double? = nil, readsEpisodes: Bool = false) {
        self.excerptLength = excerptLength
        self.readsEpisodes = readsEpisodes && Site.matching(entry) == .hanime1
        super.init(entry: entry, allowsMutedPreparation: true)
        webView.frame.size = CGSize(width: 390, height: 700)
        let scripts: [(String, WKContentWorld)] = [("PlaylistObserver", .page), ("FilmMedia", .defaultClient)]
        for (name, world) in scripts {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
                  let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let script = WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
            webView.configuration.userContentController.addUserScript(script)
        }
        if self.readsEpisodes, let url = Bundle.main.url(forResource: "HanimeCatalog", withExtension: "js"),
           let catalog = try? String(contentsOf: url, encoding: .utf8) {
            let script = WKUserScript(source: "(\(catalog))('observeEpisodes')", injectionTime: .atDocumentEnd,
                                      forMainFrameOnly: true, in: .defaultClient)
            webView.configuration.userContentController.addUserScript(script)
        }
    }

    func start(at seconds: Double, rate: Double, volume: Double) {
        stopAfterVerification = false
        guard !active else { return }
        active = true
        webView.configuration.websiteDataStore.httpCookieStore.add(self)
        mode = .loading
        resumeTime = seconds
        setRate(rate)
        setVolume(volume)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.4, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateTimeline() }
        }
        webView.configuration.userContentController.add(self, contentWorld: .defaultClient, name: "filmFrame")
        if readsEpisodes {
            webView.configuration.userContentController.add(self, contentWorld: .defaultClient, name: "hanimeEpisodes")
        }
        setWebMediaSuspended(true)
        open()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "hanimeEpisodes" {
            guard active, readsEpisodes, message.frameInfo.isMainFrame,
                  site.isSameFilm(message.frameInfo.request.url, as: entry), let raw = message.body as? String,
                  let list = try? JSONDecoder().decode([Film].self, from: Data(raw.utf8)) else { return }
            let valid = list.filter { site.filmID(for: $0.url) != nil }
            if episodes != valid { episodes = valid }
            return
        }
        guard active, mode == .loading || siteRecovery != nil, !message.frameInfo.isMainFrame,
              let slot = message.body as? String, UUID(uuidString: slot) != nil,
              frames[slot] != nil || frames.count < 64 else { return }
        frames[slot] = message.frameInfo
    }

    override func began() {
        guard active, source == nil, mode == .loading else { return }
        reset()
        status = renewals == 0 ? "正在读取片源" : "正在刷新片源，准备从 \(PlayerPreferences.clock(resumeTime)) 继续"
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
            let value = try? await webView.callAsyncJavaScript("return window.missavFilm?.inspect(records, stage, site)",
                arguments: ["records": records ?? [], "stage": stage, "site": site.rawValue],
                in: frame, contentWorld: .defaultClient) as? [String: Any]
            guard value?["kind"] as? String == "frame" else { return value }
            guard let slot = value?["slot"] as? String, let child = frames[slot] else { return nil }
            frame = child
        }
        return nil
    }

    override func committed() {
        loaded()
    }

    override func loaded() {
        guard active, mode == .loading, source == nil, resolving == nil else { return }
        if mainDocumentDenied {
            siteRecovery = .verification
            showError("站点未允许访问这部影片。可前往影片页确认后重试。")
            return
        }
        resolveFilm()
    }

    func presentSitePage() async -> Bool {
        guard active, let recovery = siteRecovery, !Task.isCancelled else { return false }
        setWebMediaSuspended(false)
        let firstVisit = visitedSitePage != recovery
        visitedSitePage = recovery
        if recovery == .webPlayback {
            // Initialize the site's player in the foreground after the failed media load.
            // Reopening the sheet keeps any source the user selected there.
            if firstVisit { refreshSitePlayer() }
            return false
        }
        while active && siteRecovery == recovery && !Task.isCancelled {
            if hasCommittedDocument {
                let inspectedRevision = documentRevision
                let state = await inspect(stage: "checkAccess")?["kind"] as? String
                guard !Task.isCancelled, active, siteRecovery == recovery else { return false }
                if state == "player" || state == "sitePage",
                   hasCommittedDocument, inspectedRevision == documentRevision, let url = webView.url, site.allows(url) {
                    documentAccessRestored()
                    retryFromSitePage()
                    return true
                }
            }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return false }
        }
        return false
    }

    private func resolveFilm() {
        let current = generation
        resolving = Task { [weak self] in
            var primed = false
            for attempt in 0..<60 {
                guard let self, !Task.isCancelled, self.active, self.generation == current else { return }
                if attempt == 5 { self.status = "正在查找影片播放地址" }
                let stage = attempt < 5 ? "passive" : (primed ? "load" : "prepare")
                let value = await self.inspect(stage: stage)
                guard !Task.isCancelled, self.generation == current else { return }
                switch value?["kind"] as? String {
                case "gate":
                    self.siteRecovery = .verification
                    self.showError("站点要求验证。完成后可从上次进度继续。")
                    return
                case "protected":
                    self.siteRecovery = nil
                    self.showError("此片源需要站点授权的内容许可证，当前无法交给系统播放器。")
                    return
                case "prime":
                    await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
                        self.setWebMediaSuspended(false) { ready.resume() }
                    }
                    primed = true
                case "media":
                    if (self.site == .hanime1 || self.visitedSitePage != nil) && !self.site.isSameFilm(self.webView.url, as: self.entry) {
                        self.showError("站点打开了其他页面，请重新载入这部影片。")
                        return
                    }
                    if let value, let source = await self.makeSource(value),
                       !Task.isCancelled, self.generation == current {
                        self.timeout?.cancel()
                        self.source = source
                        self.setWebMediaSuspended(true)
                        self.frames.removeAll()
                        if self.renewals > 0 {
                            self.connectRelay(source)
                            return
                        }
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
                        self.install(AVURLAsset(url: source.url, options: options), resumeAt: self.resumeTime)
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
        let cookies = FilmSource.sessionCookies(await webView.configuration.websiteDataStore.httpCookieStore.allCookies(), for: origins)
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
        if let excerptLength {
            item.forwardPlaybackEndTime = CMTime(seconds: excerptLength, preferredTimescale: 600)
            item.preferredForwardBufferDuration = 2
        }
        failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                                                   object: item, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
            Task { @MainActor in self?.recover(item, error: error) }
        }
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.active, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.siteRecovery = nil
                    self.mode = .native
                    if seconds.isFinite && seconds > 0.5 {
                        self.performSeek(to: seconds, restoring: true)
                    } else {
                        self.updateTimeline()
                    }
                    if self.wantsPlayback { self.player.play() }
                case .failed: self.recover(item)
                default: break
                }
            }
        }
        playbackObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                switch player.timeControlStatus {
                case .playing:
                    self.wantsPlayback = true
                    if self.playingSince == nil { self.playingSince = Date() }
                    self.timeout?.cancel()
                    self.status = "正在播放"
                    self.playing = true
                    self.hasPlayed = true
                case .paused:
                    if self.usingSystemControls, item.status == .readyToPlay, self.playing {
                        self.wantsPlayback = false
                    }
                    self.playingSince = nil
                    self.status = "已暂停"
                    self.playing = false
                case .waitingToPlayAtSpecifiedRate:
                    self.playingSince = nil
                    self.status = "正在缓冲"
                    self.playing = self.wantsPlayback
                    self.armTimeout(for: item)
                @unknown default: break
                }
            }
        }
        player.replaceCurrentItem(with: item)
        armTimeout(for: item)
    }

    private func updateTimeline() {
        guard let item = player.currentItem, item.status == .readyToPlay else { return }
        let measured = item.duration.seconds
        let duration = measured.isFinite && measured > 0 ? measured : 0
        let range = item.seekableTimeRanges.last?.timeRangeValue
        let lower = duration > 0 ? 0 : range?.start.seconds ?? 0
        let upper = duration > 0 ? duration : range?.end.seconds ?? 0
        let now = pendingSeek ?? player.currentTime().seconds
        let next = Timeline(elapsed: now.isFinite ? max(0, now) : 0,
                            start: lower.isFinite ? max(0, lower) : 0,
                            end: upper.isFinite ? max(0, upper) : 0, duration: duration)
        if timeline != next { timeline = next }
        if pendingSeek == nil, now.isFinite, now > 0 { resumeTime = now }
        if let playingSince, Date().timeIntervalSince(playingSince) >= 30 {
            renewals = 0
            refreshedAfterDenial = false
            lastFailure = nil
        }
    }

    func seek(to seconds: Double) {
        guard mode == .native, seconds.isFinite, timeline.canSeek else { return }
        performSeek(to: min(timeline.end, max(timeline.start, seconds)))
    }

    private func performSeek(to target: Double, restoring: Bool = false) {
        guard let item = player.currentItem else { return }
        seekSequence += 1
        let request = seekSequence
        resumeTime = target
        pendingSeek = target
        updateTimeline()
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero,
                    toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.seekSequence == request, self.player.currentItem === item else { return }
                if restoring && !finished {
                    self.recover(item, detail: "播放器未能恢复进度")
                    return
                }
                self.pendingSeek = nil
                self.updateTimeline()
            }
        }
    }

    func skip(_ offset: Int) {
        let current = player.currentTime().seconds
        seek(to: (pendingSeek ?? (current.isFinite ? current : timeline.elapsed)) + Double(offset))
    }

    func togglePlayback() {
        guard mode == .native else { return }
        if player.timeControlStatus != .paused {
            wantsPlayback = false
            player.pause()
        } else {
            wantsPlayback = true
            if timeline.duration > 0 && timeline.elapsed >= timeline.duration - 0.3 { seek(to: 0) }
            player.play()
        }
    }

    func setRate(_ value: Double) {
        let rate = Float(PlayerPreferences.rates.contains(value) ? value : 1)
        let running = player.timeControlStatus == .playing
        player.defaultRate = rate
        if running { player.rate = rate }
    }

    func setVolume(_ value: Double) {
        player.volume = Float(min(1, max(0, value)))
    }

    func reloadFilm() {
        renewals = 0
        refreshedAfterDenial = false
        lastFailure = nil
        retryFromSitePage()
    }

    func refreshSitePlayer() {
        guard active, siteRecovery == .webPlayback else { return }
        load(URLRequest(url: entry, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    private func retryFromSitePage() {
        let recovery = siteRecovery
        siteRecovery = nil
        guard let recovery, visitedSitePage == recovery, hasCommittedDocument, site.isSameFilm(webView.url, as: entry) else {
            reloadSource()
            return
        }
        // Keep the working website player available if the native handoff gets another denial.
        if recovery == .webPlayback { refreshedAfterDenial = true }
        reset()
        status = "正在读取当前网页的片源"
        mode = .loading
        resolveFilm()
    }

    private func reloadSource() {
        visitedSitePage = nil
        reset()
        mode = .loading
        load(URLRequest(url: entry, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    private func bufferedEnd(for item: AVPlayerItem, at position: Double) -> Double {
        item.loadedTimeRanges.map(\.timeRangeValue).filter {
            $0.start.seconds <= position + 1 && $0.end.seconds >= position
        }.map { $0.end.seconds }.max() ?? position
    }

    private func armTimeout(for item: AVPlayerItem) {
        timeout?.cancel()
        let position = item.currentTime().seconds
        let start = position.isFinite ? position : 0
        let buffered = bufferedEnd(for: item, at: start)
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard let self, !Task.isCancelled, self.player.currentItem === item,
                  item.status == .unknown || (self.wantsPlayback && self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate) else { return }
            let now = item.currentTime().seconds
            if now > start + 0.25 || self.bufferedEnd(for: item, at: start) > buffered + 0.25 {
                self.armTimeout(for: item)
            } else {
                self.recover(item, detail: "缓冲连续 30 秒没有进展")
            }
        }
    }

    private func recover(_ item: AVPlayerItem, error: NSError? = nil, detail: String? = nil) {
        guard active, player.currentItem === item, let source else { return }
        let now = item.currentTime().seconds
        resumeTime = pendingSeek ?? (now.isFinite && now > 0 ? now : resumeTime)
        let cause = error ?? (item.error as NSError?)
        let log = item.errorLog()?.events.last
        let upstream = relay?.recentFailure
        let httpStatus = upstream?.httpStatus ?? log?.errorStatusCode
        lastFailure = upstream?.reason ?? cause.map { "\($0.domain) \($0.code)" }
            ?? log.map { "\($0.errorDomain) \($0.errorStatusCode)" } ?? detail ?? lastFailure
        if httpStatus == 401 || httpStatus == 403 {
            if upstream == nil, let httpStatus { lastFailure = "媒体请求返回 HTTP \(httpStatus)" }
            if refreshedAfterDenial {
                siteRecovery = excerptLength == nil ? .webPlayback : nil
                showError("站点仍拒绝原生播放器的媒体请求。")
            } else {
                refreshedAfterDenial = true
                renewals += 1
                reloadSource()
            }
        } else if relay == nil {
            connectRelay(source)
        } else if renewals < 2 {
            renewals += 1
            reloadSource()
        } else {
            showError("刷新片源后仍无法继续播放，请稍后重试。")
        }
    }

    private func connectRelay(_ source: FilmSource) {
        removeItem()
        mode = .loading
        status = "正在使用站点会话连接片源"
        let next = MediaSessionRelay(source: source)
        relay = next
        cookiesDidChange(in: webView.configuration.websiteDataStore.httpCookieStore)
        let current = generation
        resolving = Task { [weak self] in
            do {
                let local = try await next.start()
                guard let self, self.active, !Task.isCancelled, self.generation == current, self.relay === next else {
                    next.stop()
                    return
                }
                self.install(AVURLAsset(url: local), resumeAt: self.resumeTime)
            } catch {
                guard let self, self.active, self.generation == current else { return }
                self.showError("无法建立媒体会话，请重新载入影片。")
            }
        }
    }

    func cookiesDidChange(in store: WKHTTPCookieStore) {
        cookieSync?.cancel()
        guard let relay else { return }
        cookieSync = Task { [weak self] in
            let cookies = await store.allCookies()
            guard !Task.isCancelled, self?.relay === relay else { return }
            relay.updateWebCookies(cookies)
        }
    }

    override func failed(_ description: String) {
        if active && mode == .loading && source == nil { showError(description) }
    }

    private func removeItem() {
        timeout?.cancel()
        seekSequence += 1
        pendingSeek = nil
        playingSince = nil
        playing = false
        itemObservation = nil
        playbackObservation = nil
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func setWebMediaSuspended(_ suspended: Bool, completion: (@MainActor @Sendable () -> Void)? = nil) {
        // WebKit counts suspension requests, including repeated requests to suspend.
        guard suspended != webMediaSuspended else {
            completion?()
            return
        }
        webMediaSuspended = suspended
        webView.setAllMediaPlaybackSuspended(suspended, completionHandler: completion)
    }

    private func reset() {
        generation += 1
        cookieSync?.cancel()
        resolving?.cancel()
        resolving = nil
        setWebMediaSuspended(true)
        removeItem()
        relay?.stop()
        relay = nil
        source = nil
        frames.removeAll()
    }

    private func showError(_ message: String) {
        if siteRecovery == nil, visitedSitePage == .webPlayback { siteRecovery = .webPlayback }
        let position = hasPlayed ? "上次进度 \(PlayerPreferences.clock(resumeTime))。" : ""
        let detail = lastFailure.map { "（\($0)）" } ?? ""
        reset()
        mode = .error(position + message + detail)
    }

    func verificationSheetClosed() {
        if siteRecovery != nil { setWebMediaSuspended(true) }
        if stopAfterVerification { stop() }
    }

    func stop(afterVerification: Bool = false) {
        // A full-height verification sheet can temporarily hide its presenting view.
        stopAfterVerification = afterVerification
        guard !afterVerification, active else { return }
        active = false
        visitedSitePage = nil
        siteRecovery = nil
        webView.configuration.websiteDataStore.httpCookieStore.remove(self)
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        reset()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "filmFrame", contentWorld: .defaultClient)
        if readsEpisodes {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "hanimeEpisodes", contentWorld: .defaultClient)
        }
        webView.stopLoading()
    }
}
