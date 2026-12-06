import SwiftUI
import WebKit

enum Site {
    static let home: URL = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MISSAV_FIXTURE"] == "1" {
            return URL(string: "http://localhost:8931/cn/")!
        }
        #endif
        return URL(string: "https://missav.ws/cn")!
    }()

    static func allows(_ url: URL) -> Bool {
        #if DEBUG
        if home.host == "localhost", url.scheme == "http",
           url.host == home.host, url.port == home.port { return true }
        #endif
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return ["missav.ws", "missav.ai"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

struct SiteView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
class WebSession: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    let entry: URL
    private(set) var hasCommittedDocument = false
    private var navigation: WKNavigation?
    private let superseded = NSHashTable<WKNavigation>.weakObjects()

    init(entry: URL, autoplay: Bool = false) {
        self.entry = entry
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        if autoplay { configuration.mediaTypesRequiringUserActionForPlayback = [] }
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.underPageBackgroundColor = .black
    }

    func load(_ request: URLRequest) {
        if let navigation { superseded.add(navigation) }
        hasCommittedDocument = false
        navigation = webView.load(request)
    }

    func open() { load(URLRequest(url: entry)) }
    func began() {}
    func committed() {}
    func loaded() {}
    func failed(_ description: String) {}

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let navigation, !superseded.contains(navigation) else { return }
        if let previous = self.navigation, previous !== navigation { superseded.add(previous) }
        self.navigation = navigation
        hasCommittedDocument = false
        began()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let navigation, navigation === self.navigation else { return }
        hasCommittedDocument = true
        committed()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation, navigation === self.navigation else { return }
        self.navigation = nil
        loaded()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { report(error, for: navigation) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { report(error, for: navigation) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        navigation = nil
        hasCommittedDocument = false
        failed("网页进程已退出，请重新载入。")
    }

    private func report(_ error: Error, for request: WKNavigation?) {
        guard let request, request === navigation else { return }
        navigation = nil
        let problem = error as NSError
        if (problem.domain == "WebKitErrorDomain" && problem.code == 102) ||
            (problem.domain == NSURLErrorDomain && problem.code == NSURLErrorCancelled) {
            interrupted()
        } else {
            navigationFailed(problem)
        }
    }

    func interrupted() {}
    func navigationFailed(_ error: NSError) { failed(error.localizedDescription) }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
        guard let url = action.request.url, Site.allows(url) else { return decisionHandler(.cancel) }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            load(action.request)
        } else {
            decisionHandler(.allow)
        }
    }

    func evaluate(_ script: String) async throws -> Any? {
        try await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
    }
}
