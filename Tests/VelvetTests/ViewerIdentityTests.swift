import CryptoKit
import Testing
import WebKit
@testable import Velvet

@MainActor
struct ViewerIdentityTests {
    private let composed = "Ren\u{00E9}"
    private let decomposed = "Rene\u{0301}"
    private var legacy: String { Data(SHA256.hash(data: Data(decomposed.utf8))).base64EncodedString() }

    @Test(arguments: ["viewerSettings.duplicates.v1", "viewerSettings.firstAvatars.v1"])
    func unreadableIdentityRegistryBlocksSelectionUntilExplicitErase(_ registry: String) throws {
        let suite = "Identity-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let viewer = ViewerPreferences(defaults: defaults)
        let history = WatchHistory(defaults: defaults)
        history.select(profile: composed)
        history.recordSearch("Existing")
        let original = try #require(defaults.data(forKey: "recentSearches.v1"))
        let broken = Data("damaged".utf8)
        defaults.set(broken, forKey: registry)
        viewer.observePicker([["name": composed], ["name": decomposed]])
        for avatar in [nil, "https://occ.nflximg.net/avatar1"] {
            history.select(profile: viewer.identity(composed, avatar: avatar))
            history.recordSearch("Unverified")
            #expect(!history.recognized && history.searches.isEmpty)
        }
        #expect(defaults.data(forKey: registry) == broken)
        #expect(defaults.data(forKey: "recentSearches.v1") == original)
        #expect(viewer.identityRecoveryMessage?.contains("Erase All Local Viewer Data") == true)
        history.eraseViewerData()
        #expect(defaults.object(forKey: registry) == nil)
        #expect(viewer.identityRecoveryMessage == nil)
        history.select(profile: viewer.identity(composed, avatar: nil))
        #expect(history.recognized && history.searches.isEmpty)
    }

    @Test(arguments: ["viewerSettings.duplicates.v1", "viewerSettings.firstAvatars.v1"])
    func damagedIdentityEntryDoesNotBlockOrGetReplacedByHealthyViewer(_ registry: String) throws {
        let suite = "Identity-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let viewer = ViewerPreferences(defaults: defaults)
        defaults.set([legacy: "invalid"], forKey: registry)
        let a = "https://occ.nflximg.net/avatar1"
        let b = "https://occ.nflximg.net/avatar2"
        viewer.observePicker([["name": composed, "avatar": a], ["name": decomposed, "avatar": b]])
        #expect(viewer.identity(composed, avatar: a) == nil)
        #expect(viewer.identity(decomposed, avatar: nil) == nil)
        #expect(viewer.identity("Other", avatar: a) == "Other")
        viewer.observePicker([["name": "Other", "avatar": a], ["name": "Other", "avatar": b]])
        #expect(viewer.identity("Other", avatar: b) != nil)
        #expect(defaults.dictionary(forKey: registry)?[legacy] as? String == "invalid")
    }

    @Test func equivalentNamesShareAnExistingUnambiguousLibrary() throws {
        let suite = "Identity-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(ViewerPreferences.digest(composed) == ViewerPreferences.digest(decomposed))
        #expect(ViewerPreferences.digest(composed) != legacy)
        defaults.set(try JSONEncoder().encode([legacy: ["Existing"]]), forKey: "recentSearches.v1")
        let history = WatchHistory(defaults: defaults)
        history.select(profile: composed)
        #expect(history.profileKey == legacy)
        #expect(history.searches == ["Existing"])
        history.recordSearch("New")
        let restarted = WatchHistory(defaults: defaults)
        restarted.select(profile: decomposed)
        #expect(restarted.profileKey == legacy)
        #expect(restarted.searches == ["New", "Existing"])
    }

    @Test func conflictingLegacyKeysRemainUntouched() throws {
        let suite = "Identity-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let searches = try JSONEncoder().encode([legacy: ["Existing"]])
        let language = LanguageChoice.audioKey(ViewerPreferences.digest(composed))
        defaults.set(searches, forKey: "recentSearches.v1")
        defaults.set("English", forKey: language)
        let history = WatchHistory(defaults: defaults)
        for name in [composed, decomposed] {
            history.select(profile: name)
            #expect(!history.recognized && history.searches.isEmpty)
            history.recordSearch("Unverified")
        }
        #expect(defaults.data(forKey: "recentSearches.v1") == searches)
        #expect(defaults.string(forKey: language) == "English")
    }

    @Test func duplicateNamesRequireKnownAvatarsAcrossSpellingsAndRestarts() throws {
        let suite = "Identity-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let viewer = ViewerPreferences(defaults: defaults)
        let a = "https://occ.nflximg.net/avatar1"
        let b = "https://occ.nflximg.net/avatar2"
        defaults.set([legacy: [String]()], forKey: "viewerSettings.duplicates.v1")
        #expect(viewer.identity(composed, avatar: nil) == nil)
        viewer.observePicker([["name": decomposed, "avatar": a], ["name": composed, "avatar": b]])
        let history = WatchHistory(defaults: defaults)
        history.select(profile: viewer.identity(composed, avatar: a))
        let key = try #require(history.profileKey)
        history.recordSearch("First")
        history.select(profile: viewer.identity(decomposed, avatar: nil))
        history.recordSearch("Unverified")
        #expect(!history.recognized)
        history.select(profile: viewer.identity(decomposed, avatar: b))
        #expect(history.recognized && history.profileKey != key && history.searches.isEmpty)
        history.recordSearch("Second")
        let reopened = WatchHistory(defaults: defaults)
        reopened.select(profile: viewer.identity(decomposed, avatar: a))
        #expect(reopened.profileKey == key && reopened.searches == ["First"])
        reopened.select(profile: viewer.identity(composed, avatar: b))
        #expect(reopened.searches == ["Second"])
    }

    @Test(.timeLimit(.minutes(1))) func visibleDisagreementCannotFallBackToPriorViewer() async throws {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 600), configuration: configuration)
        let base = try #require(URL(string: "https://www.netflix.com/browse"))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <nav data-uia="navigation"><button aria-haspopup="true"><img alt="\(composed)"></button></nav>
            <h2>Continue watching for \(decomposed)</h2>
            <h2 id="stale">Continue watching for Other</h2>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        func evidence() async throws -> [String: Any]? {
            try await view.callAsyncJavaScript(WatchHistory.profileEvidence, arguments: ["name": composed],
                                               in: nil, contentWorld: .defaultClient) as? [String: Any]
        }
        let conflict = try await evidence()
        #expect(conflict?["active"] == nil && conflict?["conflict"] as? Bool == true)
        _ = try await view.evaluateJavaScript("document.getElementById('stale').hidden = true", in: nil, contentWorld: .defaultClient)
        let resolved = try await evidence()
        #expect(resolved?["active"] as? String == composed)
    }
}
