import Testing
import WebKit
import Playback
@testable import Velvet

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AuditIntegrationTests {
    private func view(_ body: String, path: String = "/browse") async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com" + path))
        web.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <body>\(body)</body>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(8)
        while web.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!web.isLoading && web.url == base)
        return web
    }

    @Test func contradictoryProfileSignalsMustWaitForAgreement() async throws {
        let web = try await view("""
            <nav data-uia="navigation"><button data-uia="profile" aria-haspopup="true"
              aria-label="Current profile: Breeze"><img alt="Breeze"></button></nav>
            <h2>Continue watching for Summit</h2>
            """)
        func active() async throws -> String? {
            let evidence = try await web.callAsyncJavaScript(WatchHistory.profileEvidence, arguments: ["name": ""],
                                                           in: nil, contentWorld: .defaultClient) as? [String: Any]
            return evidence?["active"] as? String
        }
        let conflict = try await active()
        #expect(conflict == nil || conflict == "")
        _ = try await web.evaluateJavaScript("document.querySelector('h2').textContent = 'Continue watching for Breeze'")
        let agreed = try await active()
        #expect(agreed == "Breeze")
    }

    @Test func episodeLinkSelectionMustAvoidExplicitTrailers() async throws {
        let web = try await view("""
            <div role="dialog">
              <div class="episode-item"><span data-uia="episode-number">1</span>
                <h3>Cyclone</h3>
                <a href="/watch/91728201" aria-label="Play Trailer">Play Trailer</a>
                <a href="/watch/91728202" aria-label="Play Episode">Play Episode</a>
              </div>
            </div>
            """, path: "/title/81100234")
        func episodePath() async throws -> String {
            let response = try await web.callAsyncJavaScript(DiscoveryReadout.preview,
                arguments: ["action": "read", "expected": "/title/81100234"], in: nil, contentWorld: .defaultClient)
            let json = try #require(response as? String)
            let info = try JSONDecoder().decode(PreviewInfo.self, from: Data(json.utf8))
            return try #require(info.episodes.first).path
        }
        let picked = try await episodePath()
        #expect(picked == "/watch/91728202" || picked.isEmpty)
        _ = try await web.evaluateJavaScript("document.querySelector('a').remove()")
        let unambiguous = try await episodePath()
        #expect(unambiguous == "/watch/91728202")
    }

    @Test func quickAddExcludesUnavailableOptions() async throws {
        let web = try await view("""
            <div class="title-card" aria-disabled="true"><a href="/watch/101">Unavailable</a></div>
            <a href="/watch/102" aria-disabled="true">Unavailable</a>
            <a href="/watch/103">Available</a>
            """)
        let result = try await web.callAsyncJavaScript(CardReadout.visible, arguments: [:], in: nil, contentWorld: .defaultClient)
        let rows = try #require(result as? [[String:String]])
        let paths = rows.compactMap { CardReadout.title($0)?.path }
        #expect(paths == ["/watch/103"])
    }
}
