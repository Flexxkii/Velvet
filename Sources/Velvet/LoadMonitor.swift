import Playback
import SwiftUI
import WebKit

/// Navigation, an empty catalogue and a WebKit evaluation that never returns
/// have no usable playback samples. PlaybackSession owns video stalls instead.
struct LoadMonitor {
    enum Feedback { case cover, spinner }

    enum Route {
        case startup, authentication, catalogue, player

        init?(url: URL?, document: Int) {
            guard let url else {
                guard document == 0 else { return nil }
                self = .startup
                return
            }
            if LoadMonitor.supported(url) {
                self = NetflixURL.isPlayer(url) ? .player : .catalogue
            } else {
                guard NetflixURL.allows(url), url.host == "www.netflix.com",
                      url.pathComponents.contains(where: {
                          ["login", "signin", "loginhelp", "signup", "loginwithcode"].contains($0.lowercased())
                      }) else { return nil }
                self = .authentication
            }
        }

        // A committed catalogue can paint before loading finishes. Leave
        // the progress bar visible without covering the page between probes.
        func feedback(document: Int) -> Feedback? {
            switch self {
            case .startup, .player: .cover
            case .catalogue: document == 0 ? .cover : .spinner
            case .authentication: nil
            }
        }

        // A missing reply could be a system prompt or an authentication
        // challenge. Only a fresh, affirmative blank-page result can opt in.
        func permitsAutomaticRetry(document: Int, loading: Bool, confirmedBlank: Bool) -> Bool {
            self == .catalogue && document > 0 && !loading && confirmedBlank
        }

        func guidance(loading: Bool) -> String {
            let reason = switch self {
            case .startup: "Netflix hasn’t opened yet."
            case .authentication: "Sign-in is taking longer than usual."
            case .player: "The player isn’t responding."
            case .catalogue: loading ? "Netflix stopped loading." : "Netflix hasn’t shown the catalogue."
            }
            return reason + " Check for a macOS Keychain prompt before retrying."
        }
    }

    enum Sample {
        case loading(Double)
        case catalogue
        case player(ContinuousClock.Instant?)
        case blocked
    }

    // A timed-out player can offer manual Retry even after an explicit pause.
    // PlaybackSession keeps the pause when retrying. System locks still win.
    static func deferToPlayer(state: String? = nil, timedOut: Bool, pauseOnStart: Bool = false,
                              transportPaused: Bool = false, playerBlocked: Bool = false) -> Bool {
        !timedOut && (state == "Paused" || state == "Ended" || pauseOnStart || transportPaused || playerBlocked)
    }

    private var since = ContinuousClock.now
    private var progress = 0.0
    private var budget = RetryBudget()
    private var dismissed = false

    mutating func begin(path: String?, now: ContinuousClock.Instant = .now) {
        budget.navigate(to: path)
        dismissed = false
        since = now
        progress = 0
    }

    mutating func dismiss() {
        dismissed = true
        budget.navigate(to: budget.path)
    }

    mutating func observe(_ sample: Sample, limit: Int,
                          now: ContinuousClock.Instant = .now) -> RetryBudget.Decision {
        guard !dismissed else { return .none }
        switch sample {
        case .loading(let value):
            if value.isFinite && value > progress {
                since = now
                progress = value
            }
        case .catalogue:
            break
        case .player(let response):
            if let response { since = max(since, response) }
        case .blocked:
            since = now
        }
        let decision = budget.decide(stalled: now - since >= .seconds(20), limit: limit, now: now)
        if decision == .reload {
            since = now
            progress = 0
        }
        return decision
    }

    static func supported(_ url: URL?) -> Bool {
        guard let url, NetflixURL.allows(url), url.host == "www.netflix.com" else { return false }
        return NetflixURL.isPlayer(url) || Catalogue(url: url) != nil || url.path == "/search" ||
            url.path.hasPrefix("/browse/genre/") || url.path.hasPrefix("/title/")
    }

    // Only classify a blank content area. A login, consent dialog, profile
    // chooser, empty search message or any usable catalogue content wins.
    static let catalogue = #"""
        if (location.origin !== 'https://www.netflix.com' || location.pathname !== expectedPath) return 'other';
        function visible(node) {
            const rect = node.getBoundingClientRect();
            if (!rect.width || !rect.height || rect.bottom <= 0 || rect.top >= innerHeight ||
                rect.right <= 0 || rect.left >= innerWidth || getComputedStyle(node).visibility !== 'visible') return false;
            for (let n = node; n; n = n.parentElement) if (getComputedStyle(n).opacity === '0') return false;
            return true;
        }
        const shown = selector => [...document.querySelectorAll(selector)].some(visible);
        if (shown('dialog[open],input,textarea,select,[contenteditable=true],[role=dialog],[role=alertdialog],[role=alert],.profiles-gate-container,[data-uia=profile-gate-container],[data-uia=profiles-gate],form,[data-uia*=login],[data-uia*=signin]'))
            return 'blocked';
        if (typeof authentication !== 'undefined' && authentication)
            return shown('button,[role=button],iframe,main h1') ? 'ready' : 'blank';
        // Consent and profile choices can be rendered outside the main tree.
        // Persistent navigation buttons alone do not prove the page loaded.
        if ([...document.querySelectorAll('button,[role=button],iframe')].some(node =>
            !node.closest('nav,header,footer') && visible(node))) return 'blocked';
        if (shown('main h1,main h2,[data-uia=title-card],.title-card,.billboard,.lolomoRow img,[data-uia=profile-link],a[href*="/watch/"],video'))
            return 'ready';
        for (const node of document.querySelectorAll('main,[role=main],.mainView,.gallery,.search,h1,h2,p')) {
            if (node.closest('nav,header,footer') || !visible(node)) continue;
            if (node.innerText.trim() && !/^(loading|please wait)[. …]*$/i.test(node.innerText.trim())) return 'ready';
        }
        return 'blank';
        """#
}

/// Never await a web process in the timer that checks whether it is responsive.
/// At most one read can be in flight, and late responses die with this probe.
@MainActor
final class CatalogueProbe {
    private var pending = false
    private(set) var result: String?
    private var requested: ContinuousClock.Instant?
    private var confirmation: (() -> Void)?

    func confirmedBlank(at now: ContinuousClock.Instant) -> Bool {
        guard !pending, result == "blank", let requested else { return false }
        return now - requested < .seconds(2)
    }

    func check(_ view: WKWebView, path: String, authentication: Bool, onBlank: (() -> Void)? = nil) {
        guard !pending else { return }
        pending = true
        confirmation = onBlank
        requested = .now
        result = nil
        view.callAsyncJavaScript(LoadMonitor.catalogue, arguments: ["expectedPath": path, "authentication": authentication],
                                 in: nil, in: .defaultClient) { [weak self] value in
            guard let self else { return }
            pending = false
            if case .success(let status) = value { result = status as? String }
            if confirmedBlank(at: .now) { confirmation?() }
            confirmation = nil
        }
    }
}

struct LoadingOverlay: View {
    @ObservedObject var browser: Browser
    @ObservedObject var session: PlaybackSession
    @ObservedObject var controls: WindowControls
    @ObservedObject var history: WatchHistory
    @State private var monitor = LoadMonitor()
    @State private var feedback: LoadMonitor.Feedback?
    @State private var message: String?
    @State private var dismissed: Page?

    private struct Page: Equatable {
        let url: URL?
        let document: Int
    }

    private struct Watch: Equatable {
        let page: Page
        let loading: Bool
        let suspended: Bool
    }

    private var page: Page { Page(url: browser.url, document: browser.document) }

    private var limit: Int {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "autoRetry") else { return 0 }
        return min(3, max(1, defaults.object(forKey: "retryLimit") as? Int ?? 1))
    }

    private var suspended: Bool {
        browser.accessLocked || browser.library != nil || browser.failure != nil || browser.sheet != nil ||
        browser.fullscreenState != .notInFullscreen || controls.minimized || controls.miniPlayer ||
        controls.showingInfo || session.offline || session.retryMessage != nil ||
        (browser.isPlayer && LoadMonitor.deferToPlayer(state: session.reading.state,
                                                       timedOut: session.playerReadTimedOut))
    }

    // These can change without publishing a SwiftUI update. Check them in
    // the timer and again at the actual retry, not only in the task identity.
    private var blocked: Bool {
        session.system.isLocked ||
            (browser.isPlayer && LoadMonitor.deferToPlayer(timedOut: session.playerReadTimedOut,
                pauseOnStart: session.pauseOnStart, transportPaused: browser.transportPaused,
                playerBlocked: session.playerBlocked))
    }

    private var watch: Watch {
        Watch(page: page, loading: browser.loading, suspended: suspended || dismissed == page)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if !watch.suspended && !blocked {
                if message == nil && !session.reading.playingVideo {
                    if feedback == .cover {
                        loadingCover.allowsHitTesting(false)
                    } else if browser.loading {
                        ProgressView(value: browser.progress).progressViewStyle(.linear)
                            .accessibilityLabel("Loading Netflix").allowsHitTesting(false)
                    } else if feedback == .spinner {
                        ProgressView().controlSize(.small).padding()
                            .accessibilityLabel("Loading Netflix").allowsHitTesting(false)
                    }
                }
                if let message {
                    RetryNotice(message: message, retry: { retry(page) }, dismiss: {
                        monitor.dismiss()
                        dismissed = page
                        self.message = nil
                    })
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: page) { dismissed = nil }
        .task(id: watch) { [watch] in await observe(watch) }
    }

    private var loadingTitle: SavedTitle? {
        guard !history.privateViewing, let path = browser.requestedPath, history.recognized else { return nil }
        let recent = history.titles.first { $0.id == path } ?? history.bookmarks.first { $0.item.id == path }?.item
        if let recent, recent.artwork != nil { return SavedTitle(recent) }
        let library = history.personal
        if let item = library.queue.first(where: { $0.id == path }) ??
            library.favourites.first(where: { $0.id == path }) { return item }
        for collection in library.collections {
            if let item = collection.items.first(where: { $0.id == path }) { return item }
        }
        return recent.map(SavedTitle.init)
    }

    private var loadingCover: some View {
        let title = loadingTitle
        return VStack(spacing: 16) {
            if let url = RecentTitle.imageURL(title?.artwork?.absoluteString) {
                PosterImage(url: url) {
                    Image(systemName: "play.rectangle").font(.largeTitle).foregroundStyle(.secondary)
                }
                .frame(width: 256, height: 144)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            }
            Text(title?.name ?? (browser.isPlayer ? "Opening player…" : "Loading Netflix…"))
                .font(.title2.weight(.semibold))
                .lineLimit(2).multilineTextAlignment(.center)
            if browser.loading && browser.progress > 0 && browser.progress < 1 {
                ProgressView(value: browser.progress).progressViewStyle(.linear)
                    .frame(width: 220).accessibilityLabel("Loading Netflix")
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Loading Netflix")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .environment(\.colorScheme, .dark)
    }

    private func retry(_ target: Page) {
        guard target == page, !suspended, !blocked else { return }
        message = nil
        session.retry(browser)
    }

    private func observe(_ target: Watch) async {
        guard !Task.isCancelled, target == watch else { return }
        feedback = nil
        message = nil
        let url = target.page.url
        guard let route = LoadMonitor.Route(url: url, document: target.page.document) else {
            monitor.begin(path: nil)
            return
        }
        guard !target.suspended else { return }
        let player = route == .player
        let probe = CatalogueProbe()
        func checkPage() {
            if !player, let url {
                probe.check(browser.webView, path: url.path, authentication: route == .authentication)
            }
        }
        let started = ContinuousClock.now
        monitor.begin(path: url?.path ?? "startup", now: started)
        checkPage()
        // Avoid flashing a loading surface for fast history transitions.
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        while !Task.isCancelled, target == watch {
            let now = ContinuousClock.now
            if blocked {
                _ = monitor.observe(.blocked, limit: 0, now: now)
                message = nil
                feedback = nil
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                continue
            }
            if !player, probe.result == "ready" || probe.result == "blocked" {
                feedback = nil
                message = nil
                return
            }
            let sample: LoadMonitor.Sample
            if browser.loading && !(player && session.reading.playingVideo) {
                sample = .loading(browser.progress)
            } else if player {
                sample = .player(session.lastPlayerResponse)
            } else {
                sample = .catalogue
            }
            let waiting = route == .startup || browser.loading || (player ? session.reading.state == nil : probe.result == "blank")
            feedback = waiting && now - started < .seconds(7) ? route.feedback(document: target.page.document) : nil
            let canRetry = controls.window?.isKeyWindow == true && browser.webView.url == url &&
                route.permitsAutomaticRetry(document: browser.document, loading: browser.loading,
                                             confirmedBlank: probe.confirmedBlank(at: now))
            var next = monitor
            let decision = next.observe(sample, limit: canRetry ? limit : 0, now: now)
            if decision != .reload { monitor = next }
            switch decision {
            case .none: message = nil
            case .offer: message = route.guidance(loading: browser.loading)
            case .countdown(let seconds): message = "Netflix hasn’t shown the catalogue. Retrying in \(seconds)s"
            case .reload:
                // A prompt may have appeared since the last polling tick. Only
                // charge the attempt after a final read at the end of the countdown.
                guard let url else { return }
                probe.check(browser.webView, path: url.path, authentication: false) {
                    guard target == watch, !blocked, controls.window?.isKeyWindow == true,
                          browser.webView.url == url,
                          monitor.observe(.catalogue, limit: limit) == .reload else { return }
                    retry(target.page)
                }
            }
            checkPage()
            let interval: Duration = player && !waiting && message == nil ? .seconds(4) : .seconds(1)
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }
}
