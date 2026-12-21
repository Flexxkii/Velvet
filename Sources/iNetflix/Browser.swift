import SwiftUI
import WebKit
import Playback

@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate {
    static let home = Catalogue.home.url
    static let episode = URL(string: "https://www.netflix.com/watch/81236554")!

    let webView: CinemaWebView
    @Published private(set) var url: URL?
    @Published private(set) var loading = false
    @Published private(set) var progress = 0.0
    @Published private(set) var document = 0
    @Published private(set) var fullscreenState = WKWebView.FullscreenState.notInFullscreen
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var failure: String?
    private var retryURL = home

    var isPlayer: Bool { NetflixURL.isPlayer(url) }
    // Element fullscreen moves the web view to a separate WebKit-owned window.
    var canShowInfo: Bool { isPlayer && failure == nil && fullscreenState == .notInFullscreen }

    var title: String {
        if isPlayer { return "Now Watching" }
        if let page = Catalogue(url: url) { return page.name }
        if Catalogue.query(in: url) != nil { return "Search Results" }
        return url?.host ?? "iNetflix"
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = true
        config.websiteDataStore = .default()
        webView = CinemaWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.underPageBackgroundColor = .black
        webView.publisher(for: \.url).removeDuplicates().assign(to: &$url)
        webView.publisher(for: \.isLoading).removeDuplicates().assign(to: &$loading)
        webView.publisher(for: \.fullscreenState).removeDuplicates().assign(to: &$fullscreenState)
        webView.publisher(for: \.estimatedProgress).removeDuplicates().assign(to: &$progress)
        webView.publisher(for: \.canGoBack).removeDuplicates().assign(to: &$canGoBack)
        webView.publisher(for: \.canGoForward).removeDuplicates().assign(to: &$canGoForward)
        load(Self.home)
    }

    func load(_ destination: URL) {
        failure = nil
        webView.load(URLRequest(url: destination))
    }

    func open(_ destination: Catalogue) {
        load(destination.url)
    }

    func back() { webView.goBack() }
    func forward() { webView.goForward() }

    func reload() {
        if failure != nil { load(retryURL) } else { webView.reload() }
    }

    func transport(_ command: TransportCommand) {
        guard isPlayer, failure == nil, let url, webView.url?.path == url.path else { return }
        webView.callAsyncJavaScript(PlayerReadout.transport,
            arguments: ["action": command.rawValue, "expectedPath": url.path],
            in: nil, in: .defaultClient, completionHandler: nil)
    }

    func pauseForMinimize() {
        guard isPlayer, failure == nil, webView.url == url else { return }
        webView.pauseAllMediaPlayback(completionHandler: nil)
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

    private var sidebarVisible = true

    // A new document needs its own sheet. History changes inside the same
    // document are handled by CinemaWindow's URL observation.
    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
        document += 1
        updateCatalogue(sidebarVisible: sidebarVisible)
    }

    func updateCatalogue(sidebarVisible: Bool) {
        self.sidebarVisible = sidebarVisible
        guard webView.url?.host == "www.netflix.com" else { return }
        webView.evaluateJavaScript(CatalogueChrome.script(sidebarVisible: sidebarVisible),
                                   in: nil, in: .defaultClient, completionHandler: nil)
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

final class CinemaWebView: WKWebView {
    weak var controls: WindowControls?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Netflix consumes modified F and M as full screen and mute. Route Mac
        // equivalents first, leaving plain F and M with the player.
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if fullscreenState == .notInFullscreen, let controls {
            if flags == .command && key == "f" {
                controls.focusSearch()
                return true
            }
            if key == "m" && flags == [.command, .shift] && NetflixURL.isPlayer(url) {
                if !event.isARepeat { controls.toggleMiniPlayer() }
                return true
            }
            if key == "m" && flags == .command && !controls.fullScreen {
                window?.performMiniaturize(nil)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct PlayerView: NSViewRepresentable {
    let browser: Browser
    let controls: WindowControls
    func makeNSView(context: Context) -> WKWebView {
        browser.webView.controls = controls
        return browser.webView
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
