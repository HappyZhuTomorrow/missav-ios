import Foundation
import Combine
import WebKit

struct Film: Identifiable, Hashable, Decodable {
    let url: URL
    let title: String
    let cover: URL?
    let duration: String?
    let group: String

    var id: URL { url }
    var code: String { url.lastPathComponent.uppercased() }
}

@MainActor
final class Catalog: WebSession, ObservableObject {
    enum State: Equatable { case loading, ready, website, error(String) }
    @Published private(set) var state: State = .loading
    @Published private(set) var films: [Film] = []
    private var reading: Task<Void, Never>?
    private var active = false
    private let extractor = Bundle.main.url(forResource: "Catalog", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    init() { super.init(entry: Site.home) }

    func activate() {
        active = true
        if webView.url == nil { open() }
        else if !webView.isLoading && state != .ready { loaded() }
    }

    func deactivate() {
        active = false
        reading?.cancel()
    }

    override func began() {
        reading?.cancel()
        state = .loading
    }

    override func failed(_ description: String) {
        reading?.cancel()
        state = .error(description)
    }

    override func loaded() {
        reading?.cancel()
        guard active else { return }
        guard let extractor else { return failed("缺少影片列表解析文件。") }
        reading = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self else { return }
                if let raw = try? await self.evaluate(extractor) as? String,
                   let result = try? JSONDecoder().decode([Film].self, from: Data(raw.utf8)),
                   !Task.isCancelled {
                    let films = result.filter { Site.allows($0.url) }
                    if !films.isEmpty {
                        self.films = films
                        self.state = .ready
                        return
                    }
                }
                guard !Task.isCancelled else { return }
                attempt += 1
                if attempt >= 3 { self.state = .website }
                try? await Task.sleep(for: .seconds(attempt >= 3 ? 2 : 0.4))
            }
        }
    }
}
