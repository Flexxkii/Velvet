import Combine
import Playback
import SwiftUI
import WebKit

/// The original window can browse while WebKit owns the player in another
/// Space. This view shares the Netflix sign-in, never the player's navigation.
@MainActor
final class FullScreenCatalogue: NSObject, ObservableObject, WKNavigationDelegate {
    enum Route: Equatable {
        case browse, watch(URL), unavailable

        init(_ url: URL?) {
            guard let url, NetflixURL.allows(url), url.host == "www.netflix.com" else {
                self = .unavailable
                return
            }
            if NetflixURL.isPlayer(url), let target = NetflixURL.sharedLink(url.absoluteString) {
                self = .watch(target)
            } else if Catalogue(url: url) != nil || url.path == "/search" ||
                        url.path.hasPrefix("/browse/genre/") || url.path.hasPrefix("/browse/m/") ||
                        url.path.wholeMatch(of: /\/title\/[0-9]{1,16}/) != nil {
                self = .browse
            } else {
                self = .unavailable
            }
        }
    }

    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loading = true
    @Published private(set) var failure: String?
    @Published var selection: URL?
    private var observation: AnyCancellable?
    @Published private(set) var webView: WKWebView?
    private var page = Catalogue.home.url
    @Published private var ready = false
    private var stopped = false

    // The content controller retains handlers for the lifetime of the web view.
    @MainActor private final class WatchRequest: NSObject, WKScriptMessageHandler {
        weak var catalogue: FullScreenCatalogue?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let catalogue, !catalogue.stopped, let view = catalogue.webView,
                  view === message.webView, message.frameInfo.isMainFrame,
                  Route(view.url) == .browse, let address = message.body as? String,
                  case .watch(let target) = Route(URL(string: address)) else { return }
            catalogue.intercept(.watch(target))
        }
    }

    static func configuration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.preferences.isElementFullscreenEnabled = false
        // Netflix immediately retries a rejected preview play() in a loop.
        // Keep the request pending for this browse-only document. WebKit's
        // playback suspension also covers autoplay and media in subframes.
        configuration.userContentController.addUserScript(WKUserScript(source: """
            HTMLMediaElement.prototype.play = function() { return new Promise(() => {}); };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        // A watch entry created by the site's router bypasses navigation policy.
        // Stop it before the search page and its Back/Forward history are lost.
        configuration.userContentController.addUserScript(WKUserScript(source: #"""
            (() => {
                const requests = window.webkit?.messageHandlers?.watchRequest;
                if (!requests || location.origin !== 'https://www.netflix.com') return;
                function requestWatch(address) {
                    if (address == null) return false;
                    const target = new URL(address, location.href);
                    if (target.origin !== location.origin || target.username || target.password ||
                        !/^\/watch\/[0-9]{1,16}$/.test(target.pathname)) return false;
                    requests.postMessage(target.href);
                    return true;
                }
                window.addEventListener('click', event => {
                    const link = event.target.closest?.('a[href]');
                    if (!link || !requestWatch(link.href)) return;
                    event.preventDefault();
                    event.stopImmediatePropagation();
                }, true);
                for (const name of ['pushState', 'replaceState']) {
                    const original = history[name];
                    history[name] = function(...args) {
                        if (!requestWatch(args[2])) return original.apply(this, args);
                    };
                }
            })();
            """#, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        // Profile changes belong to the primary window, where Velvet can
        // verify the profile before loading its library.
        configuration.userContentController.addUserScript(WKUserScript(source: """
            const gates = ':is(.profiles-gate-container, [data-uia*="profile-gate"], [data-uia*="profiles-gate"])';
            const accounts = '.account-menu-item, .account-dropdown-button, [data-uia="account-menu"], ' +
                '[data-uia*="profile-switch"], [data-uia="profile-link"], .sub-menu-item.profile, [data-uia="profile"], ' +
                ':is(nav, header, .pinning-header) [aria-haspopup]:has(img, .profile-icon)';
            for (const type of ['pointerdown', 'click', 'keydown']) {
                window.addEventListener(type, event => {
                    if (!event.target.closest?.(accounts + ', ' + gates)) return;
                    event.preventDefault();
                    event.stopImmediatePropagation();
                }, true);
            }
            const style = new CSSStyleSheet();
            style.replaceSync(`
                ${accounts}, ${gates} > * { display: none !important }
                ${gates}::after {
                    content: "Exit full screen to choose a Netflix profile.";
                    display: block; color: white; text-align: center; padding: 48px; font-size: 18px;
                }
            `);
            document.adoptedStyleSheets = [...document.adoptedStyleSheets, style];
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        return configuration
    }

    func startIfVisible(in window: NSWindow?) {
        guard !stopped, webView == nil, window?.occlusionState.contains(.visible) == true else { return }
        let view = WKWebView(frame: .zero, configuration: Self.configuration())
        start(view) { view, url in view.load(URLRequest(url: url)) }
    }

    func start(_ view: WKWebView, load: @escaping @MainActor (WKWebView, URL) -> Void) {
        guard !stopped, webView == nil else { return }
        let requests = WatchRequest()
        requests.catalogue = self
        view.configuration.userContentController.add(requests, contentWorld: .page, name: "watchRequest")
        view.underPageBackgroundColor = .black
        view.navigationDelegate = self
        view.publisher(for: \.canGoBack).assign(to: &$canGoBack)
        view.publisher(for: \.canGoForward).assign(to: &$canGoForward)
        view.publisher(for: \.isLoading).assign(to: &$loading)
        // Remember in-page searches and genre links as well as sidebar choices.
        observation = view.publisher(for: \.url).compactMap { $0 }.removeDuplicates()
            .sink { [weak self] url in
                guard let self, !self.stopped else { return }
                if Route(url) == .browse {
                    self.page = url
                    return
                }
                DispatchQueue.main.async { [weak self] in
                    let route = Route(url)
                    guard let self, !self.stopped, self.webView?.url == url else { return }
                    // A router that bypasses our hook must not leave a watch URL
                    // in the Back list. Replace this entry rather than appending.
                    if case .watch = route {
                        self.webView?.callAsyncJavaScript("""
                            if (location.href === current) location.replace(previous);
                            """, arguments: ["current": url.absoluteString, "previous": self.page.absoluteString],
                            in: nil, in: .defaultClient, completionHandler: nil)
                    }
                    self.intercept(route)
                }
            }
        webView = view
        view.setAllMediaPlaybackSuspended(true) { [weak self] in
            guard let self, !self.stopped, let view = self.webView else { return }
            self.ready = true
            load(view, self.page)
        }
    }

    func stop() {
        stopped = true
        ready = false
        observation = nil
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        selection = nil
    }

    func open(_ page: Catalogue) {
        self.page = page.url
        loadPage()
    }

    private func loadPage() {
        guard ready, !stopped else { return }
        selection = nil
        failure = nil
        webView?.load(URLRequest(url: page))
    }

    func acceptsNavigation(hasSheet: Bool) -> Bool {
        guard ready, !stopped, selection == nil, !hasSheet,
              let window = webView?.window else { return false }
        return window.isKeyWindow && window.attachedSheet == nil
    }

    func back() {
        guard canGoBack, selection == nil, !stopped else { return }
        webView?.goBack()
    }

    func forward() {
        guard canGoForward, selection == nil, !stopped else { return }
        webView?.goForward()
    }

    func reload() {
        guard ready, !stopped, selection == nil else { return }
        if failure != nil { loadPage() } else { webView?.reload() }
    }

    func resolve(_ destination: URL, confirmed: Bool, play: (URL) -> Void = { _ in }) {
        guard !stopped, selection == destination else { return }
        selection = nil
        if confirmed { play(destination) }
    }

    private func intercept(_ route: Route) {
        switch route {
        case .watch(let url):
            if selection == nil { selection = url }
        case .unavailable: failure = "Exit full screen to use this part of Netflix."
        case .browse: break
        }
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        let route = Route(action.request.url)
        if route == .browse, action.targetFrame != nil {
            failure = nil
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            intercept(route)
        }
    }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame else { decisionHandler(.allow); return }
        let route = Route(response.response.url)
        guard route == .browse, response.canShowMIMEType else {
            decisionHandler(.cancel)
            intercept(route == .browse ? .unavailable : route)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        selection = nil
        failure = Browser.message(for: error)
    }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        webView(view, didFailProvisionalNavigation: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        selection = nil
        failure = "Reload the catalogue to keep browsing."
    }
}

private struct CataloguePage: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct FullScreenBrowse: View {
    @ObservedObject var catalogue: FullScreenCatalogue
    @ObservedObject var browser: Browser
    let window: NSWindow?

    var body: some View {
        ZStack {
            Color.black
            if let view = catalogue.webView {
                CataloguePage(webView: view)
                    .accessibilityHidden(catalogue.failure != nil)
                    .allowsHitTesting(catalogue.failure == nil)
            }
            if let failure = catalogue.failure {
                ContentUnavailableView {
                    Label("Catalogue unavailable", systemImage: "rectangle.stack")
                } description: {
                    Text(failure)
                } actions: {
                    Button("Browse Netflix") { catalogue.open(.home) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).velvetBackground()
            } else if catalogue.webView == nil {
                ProgressView("Loading Netflix…").colorScheme(.dark)
            }
        }
        .overlay(alignment: .top) {
            if catalogue.loading, catalogue.failure == nil { ProgressView().progressViewStyle(.linear) }
        }
        .focusedSceneObject(catalogue)
        .onAppear { catalogue.startIfVisible(in: window) }
        .onChange(of: browser.requestedPath) { catalogue.selection = nil }
        .onChange(of: browser.document) { catalogue.selection = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: window)) { _ in
            catalogue.startIfVisible(in: window)
        }
        .alert("Play this title instead?", isPresented: Binding(
            // Both buttons resolve the selection, including Escape. SwiftUI can
            // dismiss the alert binding before running its button's action.
            get: { catalogue.selection != nil }, set: { _ in }
        ), presenting: catalogue.selection) { destination in
            Button("Keep Watching", role: .cancel) { catalogue.resolve(destination, confirmed: false) }
            Button("Exit Full Screen and Play") {
                catalogue.resolve(destination, confirmed: true) { browser.exitPlayerFullscreen(playing: $0) }
            }
        } message: { _ in
            Text("This will replace the video in the fullscreen player.")
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("Back", systemImage: "chevron.left", action: catalogue.back)
                    .disabled(!catalogue.canGoBack).help("Back")
                Button("Forward", systemImage: "chevron.right", action: catalogue.forward)
                    .disabled(!catalogue.canGoForward).help("Forward")
            }
            ToolbarItemGroup {
                Button("Browse Netflix", systemImage: "house") { catalogue.open(.home) }.help("Browse Netflix")
                Button("Reload Catalogue", systemImage: "arrow.clockwise", action: catalogue.reload)
                    .help("Reload Catalogue")
                Button("Episodes", systemImage: "rectangle.stack") { browser.sheet = .episodes }
                    .disabled(!browser.canShowEpisodes).help("Episodes")
                Button("Return to Player", systemImage: "play.rectangle") {
                    browser.webView.window?.makeKeyAndOrderFront(nil)
                }.help("Return to the fullscreen player")
                Button("Exit Full Screen") { browser.exitPlayerFullscreen() }
            }
        }
        .disabled(browser.fullscreenState != .inFullscreen)
    }
}
