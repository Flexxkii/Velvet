import Playback
import Testing
import WebKit
@testable import Velvet

@MainActor
struct LoadMonitorTests {
    @Test func slowProgressResetsTheTimerAndDismissalCancelsRecovery() {
        let start = ContinuousClock.now
        var monitor = LoadMonitor()
        monitor.begin(path: "/browse", now: start)
        #expect(monitor.observe(.loading(0.1), limit: 1, now: start) == .none)
        #expect(monitor.observe(.loading(0.4), limit: 1, now: start + .seconds(19)) == .none)
        #expect(monitor.observe(.loading(0.4), limit: 1, now: start + .seconds(38)) == .none)
        #expect(monitor.observe(.loading(0.4), limit: 1, now: start + .seconds(39)) == .countdown(5))
        #expect(monitor.observe(.loading(0.5), limit: 1, now: start + .seconds(44)) == .none)
        #expect(monitor.observe(.loading(0.5), limit: 1, now: start + .seconds(64)) == .countdown(5))
        monitor.dismiss()
        #expect(monitor.observe(.loading(0.5), limit: 1, now: start + .seconds(69)) == .none)
    }

    @Test func blankCatalogueRequiresOptInAndHonoursCapAcrossDocuments() {
        let start = ContinuousClock.now
        var monitor = LoadMonitor()
        monitor.begin(path: "/browse", now: start)
        #expect(monitor.observe(.catalogue, limit: 0, now: start + .seconds(20)) == .offer)
        #expect(monitor.observe(.catalogue, limit: 1, now: start + .seconds(21)) == .countdown(5))
        #expect(monitor.observe(.catalogue, limit: 1, now: start + .seconds(26)) == .reload)
        monitor.begin(path: "/browse", now: start + .seconds(27))
        #expect(monitor.observe(.catalogue, limit: 1, now: start + .seconds(47)) == .offer)
        monitor.begin(path: "/latest", now: start + .seconds(48))
        #expect(monitor.observe(.catalogue, limit: 1, now: start + .seconds(68)) == .countdown(5))
    }

    @Test func playerTimerTracksWebKitRepliesInsteadOfMediaTimeAndHonoursBlocks() {
        let start = ContinuousClock.now
        var monitor = LoadMonitor()
        monitor.begin(path: "/watch/42", now: start)
        #expect(monitor.observe(.player(nil), limit: 1, now: start + .seconds(20)) == .countdown(5))
        let reply = start + .seconds(24)
        #expect(monitor.observe(.player(reply), limit: 1, now: start + .seconds(25)) == .none)
        #expect(monitor.observe(.player(reply), limit: 1, now: start + .seconds(44)) == .countdown(5))
        #expect(monitor.observe(.blocked, limit: 1, now: start + .seconds(49)) == .none)
        #expect(monitor.observe(.player(reply), limit: 1, now: start + .seconds(54)) == .none)
        var budget = RetryBudget()
        budget.navigate(to: "/watch/42")
        let charged = budget.charge(limit: 1)
        #expect(charged)
        #expect(budget.decide(stalled: true, limit: 1) == .offer)
        let exceeded = budget.charge(limit: 1)
        #expect(!exceeded)
    }

    @Test func excludesSignInAndOtherOrigins() {
        for suffix in ["/browse", "/watch/123", "/search?q=foo", "/latest", "/browse/my-list"] {
            #expect(LoadMonitor.supported(URL(string: "https://www.netflix.com" + suffix)))
        }
        for address in ["https://www.netflix.com/login", "https://www.netflix.com/account",
                        "https://www.netflix.com:444/browse", "https://netflix.com/browse",
                        "https://www.netflix.com.example.org/browse"] {
            #expect(!LoadMonitor.supported(URL(string: address)))
        }
    }

    @Test func catalogueCanPaintWhileOtherResourcesAreLoading() throws {
        typealias Route = LoadMonitor.Route
        let catalogue = try #require(Route(url: Catalogue.home.url, document: 0))
        #expect(Route.startup.feedback(document: 0) == .cover)
        #expect(catalogue.feedback(document: 0) == .cover)
        #expect(catalogue.feedback(document: 1) == .spinner)
        #expect(Route.authentication.feedback(document: 0) == nil)
        #expect(Route.player.feedback(document: 2) == .cover)
    }

    @Test func startupAuthenticationAndHungReadsRequireManualAction() throws {
        typealias Route = LoadMonitor.Route
        #expect(Route(url: nil, document: 0) == .startup)
        #expect(Route(url: nil, document: 1) == nil)
        for path in ["/login", "/nl/login?next=abc", "/loginHelp", "/signup/step"] {
            let url = try #require(URL(string: "https://www.netflix.com" + path))
            #expect(Route(url: url, document: 1) == .authentication)
        }
        #expect(Route(url: URL(string: "https://example.org/login"), document: 1) == nil)
        for route in [Route.authentication, .startup, .player] {
            #expect(!route.permitsAutomaticRetry(document: 1, loading: false, confirmedBlank: true))
            #expect(route.guidance(loading: true).contains("Check for a macOS Keychain prompt"))
        }
        let catalogue = Route.catalogue
        #expect(!catalogue.permitsAutomaticRetry(document: 0, loading: false, confirmedBlank: true))
        #expect(!catalogue.permitsAutomaticRetry(document: 1, loading: true, confirmedBlank: true))
        #expect(!catalogue.permitsAutomaticRetry(document: 1, loading: false, confirmedBlank: false))
        #expect(catalogue.permitsAutomaticRetry(document: 1, loading: false, confirmedBlank: true))
        let start = ContinuousClock.now
        var monitor = LoadMonitor()
        monitor.begin(path: "/browse", now: start)
        #expect(monitor.observe(.catalogue, limit: 1, now: start + .seconds(20)) == .countdown(5))
        #expect(monitor.observe(.catalogue, limit: 0, now: start + .seconds(25)) == .offer)
        #expect(monitor.observe(.catalogue, limit: 1, now: start + .seconds(26)) == .countdown(5))
    }

    @Test(.timeLimit(.minutes(1))) func catalogueProbeDistinguishesRenderedPagesDialogsAndEmptyShells() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com/browse"))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <header><nav>Home Films Games</nav></header><main></main>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        func probe(_ markup: String, path: String = "/browse", auth: Bool = false) async throws -> String? {
            try await view.callAsyncJavaScript("document.querySelector('main').innerHTML = markup;\n" + LoadMonitor.catalogue,
                arguments: ["markup": markup, "expectedPath": path, "authentication": auth], in: nil, contentWorld: .defaultClient) as? String
        }
        #expect(try await probe("<div hidden>Title</div>") == "blank")
        #expect(try await probe("<h2>New releases</h2>") == "ready")
        #expect(try await probe("<p>No matches found</p>") == "ready")
        #expect(try await probe("<input>") == "blocked")
        #expect(try await probe("<input type=password>", auth: true) == "blocked")
        #expect(try await probe("<button>Continue</button>", auth: true) == "ready")
        #expect(try await probe("<div data-uia=profiles-gate>Profiles</div>") == "blocked")
        #expect(try await probe("<p>Loading</p>", auth: true) == "blank")
        #expect(try await probe("<div role=dialog>Choose a profile</div>") == "blocked")
        #expect(try await probe("", path: "/latest") == "other")
    }
}
