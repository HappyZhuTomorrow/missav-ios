import Foundation
import Network

/// The page origin and cookies belong to the film's current WebKit session.
struct FilmSource {
    let url: URL
    let page: URL
    let userAgent: String
    let referrerPolicy: String
    let cors: Bool
    let origins: Set<String>
    let cookies: [HTTPCookie]
    let playlists: Set<URL>

    static func sessionCookies(_ cookies: [HTTPCookie], for origins: Set<String>) -> [HTTPCookie] {
        let hosts = origins.compactMap { URL(string: $0)?.host?.lowercased() }
        return cookies.filter { cookie in
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            return (cookie.expiresDate.map { $0 > Date() } ?? true) &&
                hosts.contains { $0 == domain || (cookie.domain.hasPrefix(".") && $0.hasSuffix("." + domain)) }
        }
    }

    static func origin(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return "" }
        parts.user = nil
        parts.password = nil
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) { parts.port = nil }
        return parts.string?.lowercased() ?? ""
    }

    func permits(_ resource: URL) -> Bool {
        guard resource.user == nil, resource.password == nil, let host = resource.host, !host.isEmpty else { return false }
        #if DEBUG
        if url.host == "localhost", resource.scheme == "http", resource.host == "localhost", resource.port == url.port { return true }
        #endif
        return resource.scheme == "https" && origins.contains(Self.origin(resource))
    }

    func request(_ resource: URL, method: String, range: String?) -> URLRequest {
        var request = URLRequest(url: resource)
        request.httpMethod = method
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }

        let origin = Self.origin(page)
        let same = origin == Self.origin(resource)
        let downgrade = page.scheme == "https" && resource.scheme != "https"
        var full = URLComponents(url: page, resolvingAgainstBaseURL: false)
        full?.user = nil
        full?.password = nil
        full?.fragment = nil
        let referer: String?
        switch referrerPolicy {
        case "no-referrer": referer = nil
        case "same-origin": referer = same ? full?.string : nil
        case "origin": referer = origin + "/"
        case "strict-origin": referer = downgrade ? nil : origin + "/"
        case "unsafe-url": referer = full?.string
        case "no-referrer-when-downgrade": referer = downgrade ? nil : full?.string
        case "origin-when-cross-origin": referer = same ? full?.string : origin + "/"
        default: referer = downgrade ? nil : (same ? full?.string : origin + "/")
        }
        request.setValue(referer, forHTTPHeaderField: "Referer")
        if cors && !same { request.setValue(origin, forHTTPHeaderField: "Origin") }
        return request
    }
}

/// AVPlayer reads HTTP resources from a loopback-only listener when the CDN needs
/// the page's request context. Each route names one previously granted media URL.
final class MediaSessionRelay: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class Transfer {
        let peer: NWConnection
        let isHead: Bool
        var response: HTTPURLResponse?
        var manifest = false
        var body = Data()
        var pendingBytes = 0
        var paused = false

        init(_ peer: NWConnection, isHead: Bool) { self.peer = peer; self.isHead = isHead }
    }

    private let source: FilmSource
    private let queue = DispatchQueue(label: "missav.media-session")
    private let token = UUID().uuidString
    private var listener: NWListener?
    private var session: URLSession?
    private var starting: CheckedContinuation<URL, Error>?
    private var routes: [String: URL] = [:]
    private var names: [URL: String] = [:]
    private var playlists: Set<URL>
    private var peers: [ObjectIdentifier: NWConnection] = [:]
    private var transfers: [Int: Transfer] = [:]
    private var peerTasks: [ObjectIdentifier: URLSessionTask] = [:]
    private var port: UInt16 = 0
    struct Failure {
        let reason: String
        var httpStatus: Int? = nil
    }
    private var lastFailure: (time: Date, failure: Failure)?
    var recentFailure: Failure? {
        queue.sync {
            guard let lastFailure, Date().timeIntervalSince(lastFailure.time) < 60 else { return nil }
            return lastFailure.failure
        }
    }
    private let uriPattern = try! NSRegularExpression(pattern: #"(?<![A-Z0-9-])URI="([^"]+)""#)
    private var webCookies: [HTTPCookie]
    typealias ResponseObserver = @Sendable (HTTPURLResponse, String, Bool, Date) -> Void
    private let responseObserver: ResponseObserver?

    init(source: FilmSource, responseObserver: ResponseObserver? = nil) {
        self.source = source
        self.responseObserver = responseObserver
        webCookies = source.cookies
        playlists = source.playlists
    }

    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { reply in
            queue.async {
                do {
                    let parameters = NWParameters.tcp
                    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
                    let listener = try NWListener(using: parameters)
                    self.listener = listener
                    self.starting = reply
                    let config = URLSessionConfiguration.ephemeral
                    config.urlCache = nil
                    config.timeoutIntervalForRequest = 30
                    for cookie in self.webCookies { config.httpCookieStorage?.setCookie(cookie) }
                    let callbacks = OperationQueue()
                    callbacks.maxConcurrentOperationCount = 1
                    callbacks.underlyingQueue = self.queue
                    self.session = URLSession(configuration: config, delegate: self, delegateQueue: callbacks)
                    listener.stateUpdateHandler = { [weak self] state in self?.listenerChanged(state) }
                    listener.newConnectionHandler = { [weak self] peer in self?.accept(peer) }
                    listener.start(queue: self.queue)
                } catch { reply.resume(throwing: error) }
            }
        }
    }

    func updateWebCookies(_ cookies: [HTTPCookie]) {
        let fresh = FilmSource.sessionCookies(cookies, for: source.origins)
        queue.async {
            let previous = self.webCookies
            self.webCookies = fresh
            guard let jar = self.session?.configuration.httpCookieStorage else { return }
            func sameKey(_ a: HTTPCookie, _ b: HTTPCookie) -> Bool {
                a.domain == b.domain && a.path == b.path && a.name == b.name
            }
            for old in previous where !fresh.contains(where: { sameKey($0, old) }) {
                if let stored = jar.cookies?.first(where: { sameKey($0, old) }), stored.value == old.value {
                    jar.deleteCookie(stored)
                }
            }
            for cookie in fresh {
                let old = previous.first { sameKey($0, cookie) }
                if old?.value != cookie.value || old?.expiresDate != cookie.expiresDate { jar.setCookie(cookie) }
            }
        }
    }

    private func listenerChanged(_ state: NWListener.State) {
        guard let reply = starting else { return }
        switch state {
        case .ready:
            starting = nil
            guard let number = listener?.port?.rawValue else { return reply.resume(throwing: URLError(.cannotConnectToHost)) }
            port = number
            do { reply.resume(returning: try localURL(source.url)) } catch { reply.resume(throwing: error) }
        case .failed(let error):
            starting = nil
            reply.resume(throwing: error)
        case .cancelled:
            starting = nil
            reply.resume(throwing: CancellationError())
        default: break
        }
    }

    func stop() {
        queue.async {
            self.starting?.resume(throwing: CancellationError())
            self.starting = nil
            self.listener?.cancel()
            self.session?.invalidateAndCancel()
            self.session = nil
            self.peers.values.forEach { $0.cancel() }
            self.peers.removeAll()
            self.peerTasks.removeAll()
            self.transfers.removeAll()
        }
    }

    private func localURL(_ remote: URL) throws -> URL {
        guard source.permits(remote) else { throw URLError(.unsupportedURL) }
        let route: String
        if let existing = names[remote] { route = existing }
        else {
            guard routes.count < 65536 else { throw URLError(.dataLengthExceedsMaximum) }
            let ext = playlists.contains(remote) ? "m3u8" : remote.pathExtension
            let suffix = !ext.isEmpty && ext.count <= 8 && ext.allSatisfy { $0.isLetter || $0.isNumber } ? "." + ext : ""
            route = "/\(token)/\(routes.count)\(suffix)"
            names[remote] = route
            routes[route] = remote
        }
        return URL(string: "http://127.0.0.1:\(port)\(route)")!
    }

    private func accept(_ peer: NWConnection) {
        guard peers.count < 64 else { return peer.cancel() }
        let id = ObjectIdentifier(peer)
        peers[id] = peer
        peer.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                self?.peers.removeValue(forKey: id)
                self?.peerTasks.removeValue(forKey: id)?.cancel()
            default: break
            }
        }
        peer.start(queue: queue)
        receive(peer, prefix: Data())
    }

    private func receive(_ peer: NWConnection, prefix: Data) {
        peer.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self, let data, error == nil else { return peer.cancel() }
            let header = prefix + data
            guard header.count <= 16384 else { return peer.cancel() }
            if let end = header.range(of: Data([13, 10, 13, 10])),
               let text = String(data: header[..<end.lowerBound], encoding: .utf8) {
                self.request(peer, header: text)
            } else if !done { self.receive(peer, prefix: header) }
            else { peer.cancel() }
        }
    }

    private func request(_ peer: NWConnection, header: String) {
        let lines = header.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, ["GET", "HEAD"].contains(String(first[0])),
              let remote = routes[String(first[1])], let session else { return fail(peer, 404) }
        var fields = [String: String]()
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                fields[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        guard fields["host"] == "127.0.0.1:\(port)" else { return fail(peer, 403) }
        let method = String(first[0])
        let isManifest = playlists.contains(remote) || remote.pathExtension.lowercased() == "m3u8"
        let range = isManifest ? nil : fields["range"]
        let request = source.request(remote, method: method, range: range)
        let task = session.dataTask(with: request)
        transfers[task.taskIdentifier] = Transfer(peer, isHead: method == "HEAD")
        peerTasks[ObjectIdentifier(peer)] = task
        task.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, source.permits(url) else { return completionHandler(nil) }
        completionHandler(source.request(url, method: task.originalRequest?.httpMethod ?? "GET",
                                         range: task.originalRequest?.value(forHTTPHeaderField: "Range")))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let transfer = transfers[dataTask.taskIdentifier], let http = response as? HTTPURLResponse else {
            return completionHandler(.cancel)
        }
        transfer.response = http
        if let responseObserver {
            let url = dataTask.originalRequest?.url
            let playlist = url.map { playlists.contains($0) || $0.pathExtension.lowercased() == "m3u8" } == true ||
                http.mimeType?.lowercased().contains("mpegurl") == true
            let kind = playlist ? (url == source.url ? "入口清单" : "后续清单") : "媒体资源"
            responseObserver(http, kind, playlist, Date())
        }
        guard (200..<300).contains(http.statusCode) else {
            let url = dataTask.originalRequest?.url
            let kind = url.map { playlists.contains($0) || $0.pathExtension.lowercased() == "m3u8" } == true
                ? "播放列表" : (url == source.url ? "影片" : "媒体资源")
            lastFailure = (Date(), Failure(reason: "\(kind)请求返回 HTTP \(http.statusCode)", httpStatus: http.statusCode))
            fail(transfer.peer, (400..<600).contains(http.statusCode) ? http.statusCode : 502)
            return completionHandler(.cancel)
        }
        transfer.manifest = dataTask.originalRequest?.url.map { playlists.contains($0) } == true ||
            http.url?.pathExtension.lowercased() == "m3u8" ||
            http.mimeType?.lowercased().contains("mpegurl") == true
        if !transfer.manifest || transfer.isHead {
            var fields = [String: String]()
            for name in ["Content-Type", "Accept-Ranges", "Content-Range"] {
                fields[name] = http.value(forHTTPHeaderField: name)
            }
            if transfer.manifest { fields["Content-Type"] = "application/vnd.apple.mpegurl" }
            if !transfer.manifest && http.value(forHTTPHeaderField: "Content-Encoding") == nil {
                fields["Content-Length"] = http.value(forHTTPHeaderField: "Content-Length")
            }
            sendHeaders(transfer.peer, code: http.statusCode, fields: fields)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = transfers[dataTask.taskIdentifier], !transfer.isHead else { return }
        if transfer.manifest {
            guard transfer.body.count + data.count <= 4 * 1024 * 1024 else { return dataTask.cancel() }
            transfer.body.append(data)
        } else {
            transfer.pendingBytes += data.count
            if transfer.pendingBytes >= 1024 * 1024 && !transfer.paused { transfer.paused = true; dataTask.suspend() }
            transfer.peer.send(content: data, completion: .contentProcessed { error in
                transfer.pendingBytes -= data.count
                if error != nil { dataTask.cancel(); return }
                if transfer.paused && transfer.pendingBytes < 256 * 1024 { transfer.paused = false; dataTask.resume() }
            })
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let t = transfers.removeValue(forKey: task.taskIdentifier) else { return }
        peerTasks.removeValue(forKey: ObjectIdentifier(t.peer))
        if let response = t.response, !(200..<300).contains(response.statusCode) { return }
        guard error == nil, let response = t.response, let base = response.url else {
            if let e = error as NSError?, !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) {
                lastFailure = (Date(), Failure(reason: "\(e.domain) \(e.code)"))
            }
            if t.response == nil || (t.manifest && !t.isHead) { fail(t.peer, 502) } else { t.peer.cancel() }
            return
        }
        if t.manifest && !t.isHead {
            guard let text = String(data: t.body, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}")),
                  text.hasPrefix("#EXTM3U"),
                  let body = try? rewrite(text, base: base) else {
                lastFailure = (Date(), Failure(reason: "无法读取媒体播放列表"))
                return fail(t.peer, 502)
            }
            sendHeaders(t.peer, code: 200, fields: ["Content-Type": "application/vnd.apple.mpegurl", "Content-Length": String(body.count)])
            t.peer.send(content: body, completion: .idempotent)
        }
        finish(t.peer)
    }

    private func rewrite(_ text: String, base: URL) throws -> Data {
        func address(_ value: String, playlist: Bool) throws -> String {
            guard !value.contains("{$"), let url = URL(string: value, relativeTo: base)?.absoluteURL else { throw URLError(.badURL) }
            if ["skd", "data"].contains(url.scheme) { return value }
            if playlist { playlists.insert(url) }
            return try localURL(url).absoluteString
        }
        var nextIsVariant = false
        let lines = try text.split(whereSeparator: \.isNewline).map { raw -> String in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return line }
            guard line.hasPrefix("#") else {
                defer { nextIsVariant = false }
                return try address(line, playlist: nextIsVariant)
            }
            if line.hasPrefix("#EXT-X-STREAM-INF:") { nextIsVariant = true }
            guard line.contains("URI=\"") else { return line }
            let child = line.hasPrefix("#EXT-X-MEDIA:") || line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF:") ||
                line.hasPrefix("#EXT-X-RENDITION-REPORT:")
            let out = NSMutableString(string: line)
            for match in uriPattern.matches(in: line, range: NSRange(location: 0, length: out.length)).reversed() {
                let range = match.range(at: 1)
                out.replaceCharacters(in: range, with: try address(out.substring(with: range), playlist: child))
            }
            return out as String
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    private func sendHeaders(_ peer: NWConnection, code: Int, fields: [String: String]) {
        let headers = fields.compactMap { key, value in
            value.contains("\r") || value.contains("\n") ? nil : "\(key): \(value)\r\n"
        }.joined()
        let phrase = HTTPURLResponse.localizedString(forStatusCode: code).filter { $0.isASCII && !$0.isNewline }
        peer.send(content: Data("HTTP/1.1 \(code) \(phrase)\r\n\(headers)Connection: close\r\n\r\n".utf8), completion: .idempotent)
    }

    private func fail(_ peer: NWConnection, _ code: Int) {
        sendHeaders(peer, code: code, fields: ["Content-Length": "0"])
        finish(peer)
    }

    private func finish(_ peer: NWConnection) {
        peer.send(content: nil, contentContext: .finalMessage, isComplete: true,
                  completion: .contentProcessed { _ in peer.cancel() })
    }
}
