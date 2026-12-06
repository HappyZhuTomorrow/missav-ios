import SwiftUI
import WebKit

struct SiteView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
class WebSession: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    let entry: URL
    let site: Site
    private(set) var hasCommittedDocument = false
    private(set) var documentRevision = 0
    private(set) var mainDocumentDenied = false
    private var navigation: WKNavigation?
    private let superseded = NSHashTable<WKNavigation>.weakObjects()

    init(entry: URL, allowsMutedPreparation: Bool = false) {
        self.entry = entry
        site = Site.matching(entry) ?? .missav
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        if let url = Bundle.main.url(forResource: "SiteAccess", withExtension: "js"),
           let script = try? String(contentsOf: url, encoding: .utf8) {
            configuration.userContentController.addUserScript(WKUserScript(source: script,
                injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        }
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        if allowsMutedPreparation { configuration.mediaTypesRequiringUserActionForPlayback = .audio }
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
        mainDocumentDenied = false
        began()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let navigation, navigation === self.navigation else { return }
        hasCommittedDocument = true
        documentRevision += 1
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

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse {
            mainDocumentDenied = http.statusCode == 401 || http.statusCode == 403
        }
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
        guard let url = action.request.url, site.allows(url) else { return decisionHandler(.cancel) }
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

    func siteAccessState() async -> String? {
        guard hasCommittedDocument, let url = webView.url, site.allows(url) else { return nil }
        let revision = documentRevision
        let state = try? await evaluate("window.missavSiteAccess('\(site.rawValue)')") as? String
        guard hasCommittedDocument, revision == documentRevision, webView.url == url else { return nil }
        return state
    }

    func documentAccessRestored() { mainDocumentDenied = false }
}
