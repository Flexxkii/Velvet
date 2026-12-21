import Testing
import WebKit
@testable import iNetflix

@MainActor
struct WatchHistoryTests {
    private let playing = Reading(["state": "Playing", "position": "120", "duration": "3600"])

    @Test func historyPersistsPerProfileAndClears() throws {
        let suite = "HistoryTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.record(path: "/watch/1", title: "Unknown", sample: playing)
        #expect(history.recent == nil)
        history.select(profile: "A")
        history.record(path: "/watch/123", title: "One", sample: playing)
        #expect(history.recent?.url.absoluteString == "https://www.netflix.com/watch/123")
        #expect(history.recent?.remaining == "58 min left")
        history.record(path: "/watch/456", title: "Two", sample: playing)
        history.select(profile: "B")
        #expect(history.recent == nil)
        history.record(path: "/watch/789", title: "Other", sample: playing)
        let reopened = WatchHistory(defaults: defaults)
        #expect(reopened.recent == nil)
        reopened.select(profile: "A")
        #expect(reopened.recent?.name == "Two")
        reopened.record(path: "/watch/456", title: "Two", sample: Reading(["state": "Ended"]))
        #expect(reopened.recent == nil)
        reopened.select(profile: "B")
        #expect(reopened.recent?.name == "Other")
        reopened.clear(whileWatching: "/watch/789")
        reopened.record(path: "/watch/789", title: "Other", sample: playing)
        #expect(reopened.recent == nil)
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty != false)
    }

    @Test func validatesResumePointsAndNetworkFailures() {
        for path in ["/logout", "/watch/1?track=2", "/watch/12/other", "https://netflix.com/watch/123"] {
            #expect(ResumePoint(path: path, position: 100, duration: 200) == nil)
        }
        for seconds in [Double.infinity, .nan, -1, 200] {
            #expect(ResumePoint(path: "/watch/1", position: seconds, duration: 100) == nil)
        }
        #expect(Browser.message(for: URLError(.notConnectedToInternet)).contains("offline"))
        #expect(Browser.message(for: URLError(.timedOut)).contains("too long"))
    }

    @Test(.timeLimit(.minutes(1))) func genericNavigationAndProfilePickerDoNotSelectAProfile() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        let url = try #require(URL(string: "https://www.netflix.com/browse"))
        let html = """
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <nav data-uia="navigation"><button aria-haspopup="true" data-uia="profile"
              aria-label="Account &amp; Settings"><img alt="Profile"></button></nav>
            """
        view.loadHTMLString(html, baseURL: url)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == url)
        func profile(_ html: String) async throws -> String? {
            let code = """
                document.body.querySelector('nav').nextElementSibling?.remove();
                document.body.insertAdjacentHTML('beforeend', '\(html)');
                \(WatchHistory.profileScript)
                """
            return try await view.evaluateJavaScript(code, in: nil, contentWorld: .defaultClient) as? String
        }
        #expect(try await profile("") == "")
        _ = try await view.evaluateJavaScript("""
            document.querySelector('nav').insertAdjacentHTML('beforeend',
                '<div role="menu"><button data-uia="profile-switch" aria-label="Profile: A"><img alt="A"></button></div>')
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await profile("") == "")
        let alternative = try await view.callAsyncJavaScript(WatchHistory.matchesProfile,
            arguments: ["name": "A"], in: nil, contentWorld: .defaultClient)
        #expect(alternative as? Bool == false)
        #expect(try await profile("<h2>Continue watching for A</h2>") == "A")
        #expect(try await profile("<h2>Continue watching for B</h2>") == "B")
        #expect(try await profile("<div class=profiles-gate-container><h2>Continue watching for A</h2></div>") == "")
    }
}
