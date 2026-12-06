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
    @Published private(set) var preparingHandoff = false
    @Published private(set) var handoffMessage: String?
    @Published private(set) var webPlaylistReport: String?
    @Published private(set) var webResumeTime: Double?
    @Published private(set) var episodes: [Film] = []
    private var visitedSitePage: SiteRecovery?
    private var webMediaSuspended = false
    let player = AVPlayer()
    private var timeObserver: Any?
    private var pendingSeek: Double?
    private var unconfirmedSeek: Double?
    private var seekSequence = 0
    private var resumeTime = 0.0
    private var wantsPlayback = true
    private var renewals = 0
    private var deniedMediaURL: URL?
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
        webPlaylistReport = nil
        if preparingHandoff, source != nil { cancelSiteHandoff("网页已重新载入，请在当前影片页再试。") }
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

    private func inspect(stage: String, resumeAt seconds: Double = 0) async -> [String: Any]? {
        var frame: WKFrameInfo?
        for _ in 0..<4 {
            var records: [[String: Any]] = []
            if stage != "diagnostics" && stage != "resumeWeb" {
                records = (try? await webView.evaluateJavaScript("window.__missavObservedHLS?.() || []", in: frame,
                                                                  contentWorld: .page) as? [[String: Any]]) ?? []
            }
            guard !Task.isCancelled else { return nil }
            let value = try? await webView.callAsyncJavaScript("return window.missavFilm?.inspect(records, stage, site, seconds)",
                arguments: ["records": records, "stage": stage, "site": site.rawValue, "seconds": seconds],
                in: frame, contentWorld: .defaultClient) as? [String: Any]
            if stage == "diagnostics", value?["kind"] as? String == "diagnostics" {
                let report = try? await webView.evaluateJavaScript("window.__missavPlaylistReport?.() || ''", in: frame,
                                                                    contentWorld: .page) as? String
                return ["report": String((report ?? "").prefix(700))]
            }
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
            if firstVisit && (webResumeTime == nil || !hasCommittedDocument || !site.isSameFilm(webView.url, as: entry)) {
                load(URLRequest(url: entry, cachePolicy: .reloadIgnoringLocalCacheData))
            }
            while active, siteRecovery == recovery, !Task.isCancelled {
                let revision = documentRevision
                if hasCommittedDocument, site.isSameFilm(webView.url, as: entry) {
                    if let target = webResumeTime, !preparingHandoff {
                        let result = await inspect(stage: "resumeWeb", resumeAt: target)
                        guard !Task.isCancelled, active, siteRecovery == recovery else { return false }
                        if hasCommittedDocument, documentRevision == revision, webResumeTime == target,
                           result?["kind"] as? String == "seekRequested" {
                            webResumeTime = nil
                        }
                    }
                    let report = await inspect(stage: "diagnostics")?["report"] as? String
                    guard !Task.isCancelled, active, siteRecovery == recovery else { return false }
                    if hasCommittedDocument, documentRevision == revision {
                        let text = report.map { $0.isEmpty ? "当前影片页尚未观察到播放列表请求。" : $0 }
                        if webPlaylistReport != text { webPlaylistReport = text }
                    }
                }
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
            }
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
                case "unavailablePlaylist":
                    let report = await self.inspect(stage: "diagnostics")?["report"] as? String
                    guard !Task.isCancelled, self.generation == current else { return }
                    if let report, !report.isEmpty { self.lastFailure = report }
                    self.siteRecovery = self.excerptLength == nil ? .webPlayback : nil
                    self.showError(self.playlistFailureMessage(status: value?["status"] as? Int))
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
                        self.installDirect(source, resumeAt: self.resumeTime)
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

    private func installDirect(_ source: FilmSource, resumeAt seconds: Double) {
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
        install(AVURLAsset(url: source.url, options: options), resumeAt: seconds)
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
                    if self.preparingHandoff {
                        guard self.hasCommittedDocument, self.site.isSameFilm(self.webView.url, as: self.entry) else {
                            self.cancelSiteHandoff("网页已离开刚才的影片，请返回影片页后再试。")
                            return
                        }
                        self.setWebMediaSuspended(true)
                        self.handoffMessage = "原生播放器已就绪，正在从网页进度开始播放…"
                    }
                    if !self.preparingHandoff { self.enterNativePlayback() }
                    if seconds.isFinite && seconds > 0.5 {
                        self.performSeek(to: seconds, restoring: true)
                    } else {
                        self.updateTimeline()
                        if self.preparingHandoff && !self.wantsPlayback { self.enterNativePlayback() }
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
                    self.didStartPlaying()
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

    private func enterNativePlayback() {
        webResumeTime = nil
        if preparingHandoff {
            preparingHandoff = false
            handoffMessage = nil
            lastFailure = nil
        }
        siteRecovery = nil
        mode = .native
    }

    private func didStartPlaying() {
        if preparingHandoff {
            guard pendingSeek == nil else { return }
            enterNativePlayback()
        }
        wantsPlayback = true
        if playingSince == nil { playingSince = Date() }
        timeout?.cancel()
        status = "正在播放"
        playing = true
        hasPlayed = true
    }

    private func updateTimeline() {
        guard let item = player.currentItem, item.status == .readyToPlay else { return }
        let measured = item.duration.seconds
        let duration = measured.isFinite && measured > 0 ? measured : 0
        let range = item.seekableTimeRanges.last?.timeRangeValue
        let lower = duration > 0 ? 0 : range?.start.seconds ?? 0
        let upper = duration > 0 ? duration : range?.end.seconds ?? 0
        let clock = player.currentTime().seconds
        if pendingSeek == nil, let target = unconfirmedSeek,
           abs(clock - target) <= 2 || usingSystemControls {
            unconfirmedSeek = nil
        }
        let now = pendingSeek ?? clock
        let next = Timeline(elapsed: now.isFinite ? max(0, now) : 0,
                            start: lower.isFinite ? max(0, lower) : 0,
                            end: upper.isFinite ? max(0, upper) : 0, duration: duration)
        if timeline != next { timeline = next }
        if pendingSeek == nil, unconfirmedSeek == nil, now.isFinite, now > 0 { resumeTime = now }
        if let playingSince, Date().timeIntervalSince(playingSince) >= 30 {
            renewals = 0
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
        unconfirmedSeek = target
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
                if !finished, self.player.timeControlStatus == .playing, item.status == .readyToPlay {
                    self.unconfirmedSeek = nil
                }
                self.updateTimeline()
                if self.preparingHandoff && self.player.timeControlStatus == .playing {
                    self.didStartPlaying()
                } else if self.preparingHandoff && !self.wantsPlayback && finished {
                    self.enterNativePlayback()
                }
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
        webResumeTime = nil
        renewals = 0
        lastFailure = nil
        retryFromSitePage()
    }

    func refreshSitePlayer() {
        guard active, siteRecovery == .webPlayback else { return }
        cancelSiteHandoff()
        handoffMessage = nil
        load(URLRequest(url: entry, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    private func playlistFailureMessage(status: Int?) -> String {
        guard let status, (400...599).contains(status) else { return "网页请求的播放列表未返回可用的 HLS 内容。" }
        if status == 401 || status == 403 { return "站点拒绝提供播放列表（HTTP \(status)）。当前片源无法开始播放。" }
        return "播放列表请求失败（HTTP \(status)）。"
    }

    func startSiteHandoff() {
        guard active, siteRecovery == .webPlayback, !preparingHandoff else { return }
        preparingHandoff = true
        handoffMessage = "正在读取网页播放器的状态…"
        resolving = Task { [weak self] in
            var message = "网页还没有可用的影片播放器。"
            for _ in 0..<12 {
                guard let self, self.preparingHandoff, !Task.isCancelled else { return }
                if self.hasCommittedDocument {
                    guard self.site.isSameFilm(self.webView.url, as: self.entry) else {
                        self.cancelSiteHandoff("当前网页已离开这部影片。请返回影片页后再试。")
                        return
                    }
                    let revision = self.documentRevision
                    let value = await self.inspect(stage: "handoff")
                    guard !Task.isCancelled, self.preparingHandoff else { return }
                    guard self.hasCommittedDocument, revision == self.documentRevision else { continue }
                    var kind = value?["kind"] as? String
                    // A newly selected direct source can be prepared even while the webpage buffers.
                    if kind == "media", let waiting = value?["waiting"] as? String, !waiting.isEmpty,
                       let address = value?["url"] as? String, let denied = self.deniedMediaURL,
                       URL(string: address) == denied { kind = waiting }
                    switch kind {
                    case "media":
                        if let value, let source = await self.makeSource(value), !Task.isCancelled,
                           self.preparingHandoff, self.hasCommittedDocument, revision == self.documentRevision,
                           self.site.isSameFilm(self.webView.url, as: self.entry) {
                            self.source = source
                            self.handoffMessage = "正在准备原生播放器…"
                            let elapsed = value["elapsed"] as? Double ?? self.resumeTime
                            if let paused = value["paused"] as? Bool { self.wantsPlayback = !paused }
                            self.installDirect(source, resumeAt: elapsed)
                            return
                        }
                        message = "当前网页片源无法交给原生播放器，可以继续在网页中观看。"
                    case "gate":
                        self.cancelSiteHandoff("请先在网页内完成站点验证。")
                        return
                    case "protected":
                        self.cancelSiteHandoff("这部影片使用站点的内容许可证，请在网页中观看。")
                        return
                    case "webHTTPError":
                        if let code = value?["status"] as? Int {
                            self.cancelSiteHandoff("网页播放器的媒体请求返回了 HTTP \(code)。")
                            return
                        }
                    case "webError":
                        let reason: String
                        switch value?["code"] as? Int {
                        case 1: reason = "网页播放器已中止加载。"
                        case 2: reason = "网页播放器遇到网络错误。"
                        case 3: reason = "网页播放器无法解码这部影片。"
                        case 4: reason = "网页播放器无法使用当前片源。"
                        default: reason = "网页播放器报告了媒体错误。"
                        }
                        self.cancelSiteHandoff(reason)
                        return
                    case "buffering": message = "网页播放器仍在加载影片，画面开始播放后可以切换。"
                    case "waitingForPlay": message = "请先点网页内的播放键，等影片开始播放后再切换。"
                    case "webOnly": message = "网页已加载影片，但没有可交给原生播放器的地址。可以继续在网页中观看。"
                    case "unavailablePlaylist":
                        self.cancelSiteHandoff(self.playlistFailureMessage(status: value?["status"] as? Int))
                        return
                    default: break
                    }
                }
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            }
            self?.cancelSiteHandoff(message)
        }
    }

    func cancelSiteHandoff(_ message: String? = nil) {
        guard preparingHandoff else { return }
        preparingHandoff = false
        resolving?.cancel()
        resolving = nil
        removeItem()
        source = nil
        if active, siteRecovery == .webPlayback { setWebMediaSuspended(false) }
        handoffMessage = message
    }

    private func retryFromSitePage() {
        let recovery = siteRecovery
        siteRecovery = nil
        guard let recovery, visitedSitePage == recovery, hasCommittedDocument, site.isSameFilm(webView.url, as: entry) else {
            reloadSource()
            return
        }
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
                  item.status == .unknown || self.preparingHandoff ||
                      (self.wantsPlayback && self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate) else { return }
            let now = item.currentTime().seconds
            if now > start + 0.25 || self.bufferedEnd(for: item, at: start) > buffered + 0.25 {
                self.armTimeout(for: item)
            } else {
                self.recover(item, detail: "缓冲连续 30 秒没有进展")
            }
        }
    }

    private func playbackErrors(_ item: AVPlayerItem, error: NSError?) -> [NSError] {
        var errors = [NSError]()
        for first in [error, item.error as NSError?].compactMap({ $0 }) {
            var next: NSError? = first
            for _ in 0..<5 {
                guard let current = next, !errors.contains(where: { $0 === current }) else { break }
                errors.append(current)
                next = current.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return errors
    }

    private func nativeFailure(_ item: AVPlayerItem, errors: [NSError], detail: String?, source: FilmSource) -> String {
        var reasons: [String] = []
        func append(_ text: String) {
            if !reasons.contains(text) { reasons.append(text) }
        }
        func resource(_ url: URL?) -> String {
            guard let url, let host = url.host, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return "" }
            let playlist = source.playlists.contains(url) || url.pathExtension.lowercased() == "m3u8"
            return "（\(host) · " + (playlist ? "播放列表" : "媒体资源") + "）"
        }
        for current in errors {
            var text = "\(current.domain) \(current.code)"
            if current.domain == NSURLErrorDomain && current.code == NSURLErrorNoPermissionsToReadFile {
                text += "（无权读取资源）"
            } else if current.domain == NSURLErrorDomain || current.domain == AVFoundationErrorDomain {
                text += "（" + NSError(domain: current.domain, code: current.code).localizedDescription + "）"
            }
            append(text + resource(current.userInfo[NSURLErrorFailingURLErrorKey] as? URL))
        }
        for event in (item.errorLog()?.events ?? []).suffix(3) {
            var text = "播放器日志 \(event.errorDomain) \(event.errorStatusCode)"
            if let raw = event.uri { text += resource(URL(string: raw)) }
            if let comment = event.errorComment?.trimmingCharacters(in: .whitespacesAndNewlines),
               !comment.isEmpty, comment.count <= 180,
               comment.range(of: #"(?i)[/?=&@\\\r\n]|cookie|authorization|token|[a-z0-9_-]{28,}"#,
                             options: .regularExpression) == nil {
                text += " " + comment
            }
            append(text)
        }
        if let detail { append(detail) }
        if reasons.isEmpty { return "AVPlayer 未提供错误码。" }
        return reasons.joined(separator: " → ")
    }

    private func recover(_ item: AVPlayerItem, error: NSError? = nil, detail: String? = nil) {
        guard active, player.currentItem === item, let source else { return }
        let now = item.currentTime().seconds
        resumeTime = pendingSeek ?? unconfirmedSeek ?? (now.isFinite && now > 0 ? now : resumeTime)
        let errors = playbackErrors(item, error: error)
        let log = item.errorLog()?.events.last
        let upstream = relay?.recentFailure
        let coreMediaForbidden = errors.contains { $0.domain == "CoreMediaErrorDomain" && $0.code == -12660 } ||
            (log?.errorDomain == "CoreMediaErrorDomain" && log?.errorStatusCode == -12660)
        let httpStatus = upstream?.httpStatus ?? (coreMediaForbidden ? 403 : log?.errorStatusCode)
        let diagnostic = nativeFailure(item, errors: errors, detail: detail, source: source)
        if httpStatus == 401 || httpStatus == 403 { deniedMediaURL = source.url }
        if preparingHandoff {
            let reason: String
            if let httpStatus, httpStatus == 401 || httpStatus == 403 {
                reason = "站点拒绝原生播放请求（HTTP \(httpStatus)）。"
            } else {
                reason = "原生播放器未能载入当前片源。"
            }
            cancelSiteHandoff(reason + "\n" + diagnostic)
            return
        }
        lastFailure = upstream?.reason ?? diagnostic
        if let httpStatus, httpStatus == 401 || httpStatus == 403 {
            if excerptLength == nil {
                webResumeTime = hasPlayed || resumeTime > 0 ? resumeTime : nil
                siteRecovery = .webPlayback
            }
            let reason = "原生播放器的媒体请求被拒绝（HTTP \(httpStatus)）。"
            lastFailure = upstream?.reason
            showError(reason)
            handoffMessage = [reason, upstream?.reason, diagnostic].compactMap { $0 }.joined(separator: "\n")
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
        unconfirmedSeek = nil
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
        preparingHandoff = false
        handoffMessage = nil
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
        cancelSiteHandoff()
        if siteRecovery != nil { setWebMediaSuspended(true) }
        if stopAfterVerification { stop() }
    }

    func stop(afterVerification: Bool = false) {
        // A full-height verification sheet can temporarily hide its presenting view.
        stopAfterVerification = afterVerification
        guard !afterVerification, active else { return }
        active = false
        webResumeTime = nil
        deniedMediaURL = nil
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
