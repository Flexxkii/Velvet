import SwiftUI
import WebKit
import Playback

@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate {
    static let home = URL(string: "https://www.netflix.com/browse")!
    static let episode = URL(string: "https://www.netflix.com/watch/81236554")!

    let webView: WKWebView
    @Published private(set) var url: URL?
    @Published private(set) var loading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var failure: String?
    private var retryURL = home

    override init() {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = true
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.underPageBackgroundColor = .black
        webView.publisher(for: \.url).removeDuplicates().assign(to: &$url)
        webView.publisher(for: \.isLoading).removeDuplicates().assign(to: &$loading)
        webView.publisher(for: \.canGoBack).removeDuplicates().assign(to: &$canGoBack)
        webView.publisher(for: \.canGoForward).removeDuplicates().assign(to: &$canGoForward)
        load(Self.home)
    }

    func load(_ destination: URL) {
        failure = nil
        webView.load(URLRequest(url: destination))
    }

    func reload() {
        if failure != nil { load(retryURL) } else { webView.reload() }
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Only Netflix can take over the app window. Subframes retain WebKit's normal policy.
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard let destination = action.request.url, NetflixURL.allows(destination) else {
            decisionHandler(.cancel)
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            view.load(action.request)
            return
        }
        retryURL = destination
        decisionHandler(.allow)
    }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame else { decisionHandler(.allow); return }
        guard response.canShowMIMEType, let url = response.response.url, NetflixURL.allows(url) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        if (error as NSError).code != NSURLErrorCancelled { failure = error.localizedDescription }
    }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        webView(view, didFailProvisionalNavigation: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        failure = "The player stopped responding. Reload to continue."
    }
}

struct PlayerView: NSViewRepresentable {
    let browser: Browser
    func makeNSView(context: Context) -> WKWebView { browser.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
