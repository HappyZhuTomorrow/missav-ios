import AVFoundation

/// An in-memory record of one playback explicitly started in diagnostic mode.
@MainActor
final class NativePlaybackTrace {
    let filmKey: String
    private let code: String
    private let started = Date()
    private var items = [Item]()

    init(film: Film) {
        filmKey = film.libraryKey
        code = film.code
    }

    var report: String {
        let title = "\(code) · \(started.formatted(date: .abbreviated, time: .standard))"
        return ([title] + (items.isEmpty ? ["尚未创建 AVPlayerItem"] : items.map(\.report))).joined(separator: "\n")
    }

    func beginItem(route: String, entry: URL?) -> Item {
        let item = Item(route: route, entry: entry)
        if items.count == 8 { items.remove(at: 1) }
        items.append(item)
        return item
    }

    @MainActor
    final class Item {
        private let route: String
        private let started = Date()
        private var events = [(date: Date, message: String)]()

        init(route: String, entry: URL?) {
            self.route = route
            if let entry { note("片源入口 " + label(entry, identifyPath: true)) }
        }

        var report: String {
            let lines = events.sorted { $0.date < $1.date }.map { event in
                let offset = String(format: "%.1f", max(0, event.date.timeIntervalSince(started)))
                return "+\(offset)s " + event.message
            }
            return ([route] + lines).joined(separator: "\n")
        }

        func note(_ message: String, at date: Date = Date(), once: Bool = false) {
            if once && events.contains(where: { $0.message == message }) { return }
            if events.count == 48 { events.remove(at: 4) }
            events.append((date, message))
        }

        func observe(_ item: AVPlayerItem) -> Task<Void, Never> {
            let playlists = item.metrics(forType: AVMetricHLSPlaylistRequestEvent.self)
            let segments = item.metrics(forType: AVMetricHLSMediaSegmentRequestEvent.self)
            let keys = item.metrics(forType: AVMetricContentKeyRequestEvent.self)
            let requests = playlists.chronologicalMerge(with: segments, keys)
            return Task {
                do {
                    for try await (event, _) in requests {
                        guard !Task.isCancelled else { return }
                        switch event {
                        case let playlist as AVMetricHLSPlaylistRequestEvent:
                            record(playlist.isMultivariantPlaylist ? "主清单" : "媒体清单",
                                   resource: playlist.mediaResourceRequestEvent, url: playlist.url, playlist: true)
                        case let segment as AVMetricHLSMediaSegmentRequestEvent:
                            record("分片", resource: segment.mediaResourceRequestEvent, url: segment.url)
                        case let key as AVMetricContentKeyRequestEvent:
                            record("密钥", resource: key.mediaResourceRequestEvent, url: nil)
                        default: break
                        }
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    let cause = error as NSError
                    note("系统诊断流已结束 · \(cause.domain) \(cause.code)")
                }
            }
        }

        private func record(_ kind: String, resource: AVMetricMediaResourceRequestEvent?, url: URL?, playlist: Bool = false) {
            let http = resource?.networkTransactionMetrics?.transactionMetrics
                .compactMap { $0.response as? HTTPURLResponse }.last
            let error = resource?.errorEvent?.error as NSError?
            let failed = error != nil || (http?.statusCode ?? 0) >= 400
            var parts = [kind]
            if let address = http?.url ?? resource?.url ?? url { parts.append(label(address, identifyPath: playlist || failed)) }
            if let http { parts.append(responseStatus(http)) }
            if resource?.wasReadFromCache == true { parts.append("缓存") }
            if let error { parts.append("\(error.domain) \(error.code)") }
            if http == nil && error == nil && resource?.wasReadFromCache != true { parts.append("系统未提供 HTTP 状态") }
            note(parts.joined(separator: " · "), at: resource?.requestEndTime ?? Date(), once: true)
        }

        func recordUpstream(_ response: HTTPURLResponse, kind: String, isPlaylist: Bool, at date: Date) {
            var parts = ["上游" + kind]
            if let url = response.url { parts.append(label(url, identifyPath: isPlaylist || response.statusCode >= 400)) }
            parts.append(responseStatus(response))
            note(parts.joined(separator: " · "), at: date, once: true)
        }

        private func responseStatus(_ response: HTTPURLResponse) -> String {
            let status = "HTTP \(response.statusCode)"
            guard response.statusCode >= 400 else { return status }
            for header in ["x-amz-error-code", "x-ms-error-code", "x-goog-error-code"] {
                if let code = response.value(forHTTPHeaderField: header),
                   code.range(of: #"^[A-Za-z][A-Za-z0-9_]{1,47}$"#, options: .regularExpression) != nil {
                    return status + "（" + code + "）"
                }
            }
            return status
        }

        func recordFailingURLs(_ error: NSError?) {
            var next = error
            for _ in 0..<5 {
                guard let current = next else { return }
                if let url = current.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
                   url.scheme == "http" || url.scheme == "https" {
                    note("系统标记的失败资源 " + label(url, identifyPath: true), once: true)
                }
                next = current.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }

        private func label(_ url: URL, identifyPath: Bool) -> String {
            let host = url.host ?? "未知主机"
            guard identifyPath else { return host }
            // Compare resources within this app process without exporting paths or query parameters.
            let id = UInt32(truncatingIfNeeded: url.path.hashValue)
            return host + String(format: " #%08x", id)
        }
    }
}
