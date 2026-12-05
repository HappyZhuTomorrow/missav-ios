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

    func open() { webView.load(URLRequest(url: entry)) }
    func began() {}
    func loaded() {}
    func failed(_ description: String) {}

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { began() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { report(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { report(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed("网页进程已退出，请重新载入。") }

    private func report(_ error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        failed(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
        guard let url = action.request.url, Site.allows(url) else { return decisionHandler(.cancel) }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            webView.load(action.request)
        } else {
            decisionHandler(.allow)
        }
    }

    func evaluate(_ script: String) async throws -> Any? {
        try await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
    }
}
