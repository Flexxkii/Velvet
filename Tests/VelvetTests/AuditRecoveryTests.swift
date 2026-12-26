import Playback
import Testing
import WebKit
@testable import Velvet

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AuditRecoveryTests {
    @Test func visibleInteractionMustPreventAutomaticCatalogueReload() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com/browse"))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <main></main><div id="overlay"></div>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(8)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        let route = try #require(LoadMonitor.Route(url: base, document: 9))
        func classify(_ markup: String) async throws -> String? {
            try await view.callAsyncJavaScript(
                "document.getElementById('overlay').innerHTML = markup;\n" + LoadMonitor.catalogue,
                arguments: ["markup": markup, "expectedPath": base.path, "authentication": false],
                in: nil, contentWorld: .defaultClient) as? String
        }
        #expect(try await classify("<dialog>Hidden prompt</dialog>") == "blank")
        #expect(try await classify("<button hidden>Hidden</button><nav><button>Browse</button></nav>") == "blank")
        #expect(try await classify("<div role=dialog>Choose</div>") == "blocked")
        for markup in [
            "<dialog open>Verify your profile<button>Continue</button></dialog>",
            "<dialog open>Confirm your profile</dialog>",
            "<button>Choose a profile</button>",
            "<div role=button tabindex=0>Review consent</div>"
        ] {
            let result = try await classify(markup)
            #expect(result == "blocked")
            let permitted = route.permitsAutomaticRetry(document: 9, loading: false, confirmedBlank: result == "blank")
            #expect(!permitted, "Visible interaction classified as \(String(describing: result)) for \(markup)")
        }

        // The last tick still holds a blank result as a prompt opens.
        let start = ContinuousClock.now
        var monitor = LoadMonitor()
        monitor.begin(path: base.path, now: start)
        #expect(try await classify("") == "blank")
        for second in 20...24 {
            #expect(monitor.observe(.catalogue, limit: 1, now: start + .seconds(second)) == .countdown(25 - second))
        }
        let probe = CatalogueProbe()
        var confirmations = 0
        func confirm() async throws {
            probe.check(view, path: base.path, authentication: false) { confirmations += 1 }
            let deadline = ContinuousClock.now + .seconds(5)
            while probe.result == nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(probe.result != nil)
        }
        #expect(try await classify("<dialog open>Continue?</dialog>") == "blocked")
        try await confirm()
        #expect(confirmations == 0)
        #expect(monitor.observe(.blocked, limit: 0, now: start + .seconds(25)) == .none)
        #expect(try await classify("") == "blank")
        try await confirm()
        #expect(confirmations == 1)
        #expect(monitor.observe(.catalogue, limit: 1, now: start + .seconds(45)) == .countdown(5))
    }

    @Test(arguments: [true, false])
    func explicitPauseOnlyDefersManualRetryWhilePlayerResponds(_ timedOut: Bool) {
        #expect(LoadMonitor.deferToPlayer(timedOut: timedOut, pauseOnStart: true) == !timedOut)
        #expect(LoadMonitor.deferToPlayer(timedOut: timedOut, transportPaused: true) == !timedOut)
        #expect(LoadMonitor.deferToPlayer(timedOut: timedOut, playerBlocked: true) == !timedOut)
        #expect(!LoadMonitor.Route.player.permitsAutomaticRetry(document: 11, loading: false, confirmedBlank: true))
    }

    @Test(arguments: ["Paused", "Ended"])
    func stalePlayerStateCannotSuppressManualWatchdog(_ state: String) {
        #expect(LoadMonitor.deferToPlayer(state: state, timedOut: false))
        #expect(!LoadMonitor.deferToPlayer(state: state, timedOut: true))
        let start = ContinuousClock.now
        var monitor = LoadMonitor()
        monitor.begin(path: "/watch/97000007", now: start)
        let automatic = LoadMonitor.Route.player.permitsAutomaticRetry(document: 11, loading: false, confirmedBlank: true)
        for second in [20, 25, 30] {
            #expect(monitor.observe(.player(start), limit: automatic ? 1 : 0, now: start + .seconds(second)) == .offer)
        }
        let response = start + .seconds(31)
        #expect(monitor.observe(.player(response), limit: 0, now: response) == .none)
    }

    @Test func failedReadAfterInterruptionCannotRestartExpiredCountdown() {
        let start = ContinuousClock.now
        var policy = RetryBudget()
        policy.navigate(to: "/watch/97000003")
        #expect(policy.decide(stalled: true, limit: 1, now: start) == .countdown(5))
        #expect(policy.decide(stalled: true, limit: 1, now: start + .milliseconds(7001)) == .countdown(5))
        #expect(policy.decide(stalled: false, limit: 1, now: start + .seconds(12)) == .none)
        #expect(policy.attempts == 0)
    }

    @Test func interruptedCountdownRequiresFreshForegroundEvidence() {
        let start = ContinuousClock.now
        var monitor = LoadMonitor()
        monitor.begin(path: "/browse/genre/97000005", now: start)
        #expect(monitor.observe(.catalogue, limit: 2, now: start + .seconds(20)) == .countdown(5))
        #expect(monitor.observe(.blocked, limit: 0, now: start + .seconds(25)) == .none)
        #expect(monitor.observe(.catalogue, limit: 2, now: start + .seconds(44)) == .none)
        #expect(monitor.observe(.catalogue, limit: 2, now: start + .seconds(45)) == .countdown(5))
        #expect(monitor.observe(.catalogue, limit: 0, now: start + .seconds(50)) == .offer)
        #expect(monitor.observe(.catalogue, limit: 2, now: start + .seconds(51)) == .countdown(5))
    }

    @Test(arguments: [true, false])
    func overlappingWakeAndReconnectRespectExplicitCancellation(wakeFirst: Bool) {
        let start = ContinuousClock.now
        let target = "/watch/97000004"
        var interruption = PlaybackInterruption()
        interruption.lostNetwork(path: target, document: 7, active: true)
        interruption.sleep(path: target, document: 7, playing: true)
        if wakeFirst { interruption.wake(now: start) } else { interruption.connected(now: start) }
        interruption.cancel()
        if wakeFirst { interruption.connected(now: start + .seconds(1)) }
        else { interruption.wake(now: start + .seconds(1)) }
        let resume = interruption.shouldResume(path: target, document: 7, state: "Paused", online: true,
                                               allowed: true, now: start + .seconds(2))
        let retry = interruption.canRetryNetworkError(path: target, document: 7, state: "Paused",
                                                     networkError: true, now: start + .seconds(2))
        #expect(!resume && !retry)
    }

    @Test func startupPercentageMustStartOverAfterLostEvidence() {
        var recovery = PlaybackRecovery()
        let start = ContinuousClock.now
        for second in 0...34 {
            recovery.observe(state: nil, position: nil, startupPending: true, loadingPercent: second == 19 ? nil : 47,
                             now: start + .seconds(second))
            #expect(recovery.frozenStartup == (15...18).contains(second))
        }
        recovery.observe(state: nil, position: nil, startupPending: true, loadingPercent: 47,
                         now: start + .seconds(35))
        #expect(recovery.frozenStartup)
    }
}
