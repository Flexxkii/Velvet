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
        #expect(reopened.recent?.name == "One")
        #expect(reopened.titles.first?.completed == true)
        reopened.select(profile: "B")
        #expect(reopened.recent?.name == "Other")
        reopened.clear(whileWatching: "/watch/789")
        reopened.record(path: "/watch/789", title: "Other", sample: playing)
        #expect(reopened.recent == nil)
        // Clearing watch history intentionally keeps the viewer's layout and playback choices.
        let remaining = defaults.persistentDomain(forName: suite) ?? [:]
        #expect(remaining.keys.allSatisfy { $0.hasPrefix("viewerSettings.") })
        let checked = WatchHistory(defaults: defaults)
        for name in ["A", "B"] {
            checked.select(profile: name)
            #expect(checked.titles.isEmpty && !checked.hasBackup)
        }
    }

    @Test func libraryMigratesCapsAndRemovesWithoutResaving() throws {
        let suite = "HistoryTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = WatchHistory(defaults: defaults)
        first.select(profile: "Alice")
        let key = try #require(first.profileKey)
        let old = RecentTitle(name: "Original", point: try #require(ResumePoint(path: "/watch/1", position: 72, duration: 300)))
        defaults.set(try JSONEncoder().encode([key: old]), forKey: "recentTitles.v1")
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Alice")
        #expect(history.recent == old)
        #expect(defaults.data(forKey: "recentTitles.v1") == nil)
        for id in 2...23 {
            history.record(path: "/watch/\(id)", title: "Test \(id)", sample: playing)
        }
        history.record(path: "/watch/8", title: "Another", sample: playing)
        #expect(history.titles.count == 20 && Set(history.titles.map(\.id)).count == 20)
        #expect(history.titles.last?.id == "/watch/4")
        let item = try #require(history.recent)
        #expect(item.id == "/watch/8")
        history.remove(item, watching: item.id)
        history.record(path: item.id, title: "Another", sample: playing)
        history.select(profile: nil)
        #expect(history.titles.isEmpty)
        history.select(profile: "Alice")
        #expect(history.titles.count == 19 && history.recent?.id == "/watch/23")
    }

    @Test func bookmarksAreIndependentPerProfileAndPersistThroughHistoryClear() throws {
        let suite = "HistoryTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        let item = RecentTitle(name: "Pilot", point: try #require(ResumePoint(path: "/watch/1", position: 3673, duration: 4500)))
        #expect(item.point.timestamp == "1:01:13")
        var scene = SceneBookmark(item: item, name: "One")
        history.updateBookmark(scene)
        #expect(history.bookmarks.isEmpty)
        history.select(profile: "A")
        history.updateBookmark(scene)
        history.updateBookmark(SceneBookmark(item: item, name: "Two"))
        scene.name = "Renamed"
        history.updateBookmark(scene)
        history.clear()
        history.select(profile: "B")
        #expect(history.bookmarks.isEmpty)
        let reopened = WatchHistory(defaults: defaults)
        reopened.select(profile: "A")
        #expect(reopened.bookmarks.map(\.name) == ["Two", "Renamed"])
        reopened.updateBookmark(scene, remove: true)
        #expect(reopened.bookmarks.map(\.name) == ["Two"])
    }

    @Test func artworkRejectsNonNetflixAndTrackingURLs() {
        #expect(RecentTitle.imageURL("https://img.nflximg.net/test.jpg") != nil)
        for value in ["https://img.nflximg.net/test.jpg?token=ABC", "https://img.nflximg.net.evil.example/test",
                      "https://unknown.example/test", "http://img.nflximg.net/test", "file:///test"] {
            #expect(RecentTitle.imageURL(value) == nil)
        }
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

extension WatchHistoryTests {
    @Test func signOutSeparatesAccountsReusingProfileNames() throws {
        let suite = "HistoryTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        for profile in ["A", "B"] {
            history.select(profile: profile)
            let key = try #require(history.profileKey)
            defaults.set("English", forKey: LanguageChoice.audioKey(key))
            defaults.set("Off", forKey: LanguageChoice.subtitleKey(key))
            history.record(path: "/watch/1", title: "Test", sample: playing)
            let item = try #require(history.recent)
            history.updateBookmark(SceneBookmark(item: item, name: "One"))
            history.complete("/watch/1")
            #expect(history.recent == nil && history.titles.first?.completed == true)
        }
        defaults.set(true, forKey: "autoFullScreen")
        history.signedOut()
        #expect(!history.recognized)
        let reopened = WatchHistory(defaults: defaults)
        for profile in ["A", "B"] {
            reopened.select(profile: profile)
            let choice = LanguageChoice(profileKey: reopened.profileKey, defaults: defaults)
            #expect(choice.audio.isEmpty && choice.subtitles.isEmpty)
            #expect(reopened.bookmarks.isEmpty && reopened.titles.isEmpty)
        }
        #expect(defaults.bool(forKey: "autoFullScreen"))
    }
}

extension WatchHistoryTests {
    @Test(.timeLimit(.minutes(1))) func searchConfirmsOnlyTheKnownNameAndChecksVisibleSwitcherRows() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        let url = try #require(URL(string: "https://www.netflix.com/search?q=Planet"))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <nav data-uia="navigation"><button aria-haspopup="true" aria-label="Notifications">N</button>
            <button aria-haspopup="true"><img src="https://occ.nflximg.net/avatar1" alt="Sam"></button>
            <div role="menu"><button role="menuitem"><img src="https://occ.nflximg.net/avatar2">Sam</button></div></nav>
            """, baseURL: url)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == url)
        func evidence(_ name: String) async throws -> [String: Any]? {
            try await view.callAsyncJavaScript(WatchHistory.profileEvidence, arguments: ["name": name],
                                               in: nil, contentWorld: .defaultClient) as? [String: Any]
        }
        let current = try await evidence("Sam")
        #expect(current?["active"] as? String == "Sam")
        #expect(current?["avatar"] as? String == "https://occ.nflximg.net/avatar1")
        let choices = current?["others"] as? [[String: String]]
        #expect(choices?.first?["name"] == "Sam")
        #expect(choices?.first?["avatar"] == "https://occ.nflximg.net/avatar2")
        #expect(try await evidence("Taylor")?["active"] == nil)
    }
}
