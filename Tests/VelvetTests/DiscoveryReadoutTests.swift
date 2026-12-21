import Playback
import Testing
import WebKit

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct DiscoveryReadoutTests {
    private func fixture(_ html: String, at route: String = "/browse?jbv=42") async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com" + route))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'">
            <body>\(html)</body>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        _ = try await view.evaluateJavaScript("""
            window.events = [];
            document.addEventListener('click', event => {
                event.preventDefault();
                events.push(event.target.id || 'unexpected');
            }, true);
            document.addEventListener('change', event => events.push(event.target.value), true);
            """, in: nil, contentWorld: .defaultClient)
        return view
    }

    private func events(_ view: WKWebView) async throws -> String {
        try await view.evaluateJavaScript("events.join(',')", in: nil, contentWorld: .defaultClient) as? String ?? ""
    }

    private func rows(_ view: WKWebView) async throws -> [[String: Any]] {
        let result = try await view.callAsyncJavaScript(DiscoveryReadout.rows, arguments: [:],
                                                       in: nil, contentWorld: .defaultClient)
        let data = Data(try #require(result as? String).utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    private func preview(_ view: WKWebView, _ action: String, expected: String = "/title/42",
                         season: String = "", selection: String = "", number: String = "") async throws -> String? {
        try await view.callAsyncJavaScript(DiscoveryReadout.preview, arguments: [
            "action": action, "expected": expected, "season": season, "selection": selection, "number": number
        ], in: nil, contentWorld: .defaultClient) as? String
    }

    private func details(_ view: WKWebView) async throws -> [String: Any] {
        let text = try await preview(view, "read")
        let data = Data(try #require(text).utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func shelvesStripNavigationParametersAndKeepVisibleTitles() async throws {
        let view = try await fixture("""
            <header><a href="/title/80">Navigation</a></header>
            <h2>Continue Watching for Test Viewer</h2>
            <div class="title-card"><a href="/watch/43?trackId=22" aria-label="Island">Resume</a></div>
            <a href="/watch/43">Duplicate</a>
            <h2>New Releases <span>Explore All</span></h2>
            <div class="slider-item"><a href="/browse?jbv=42&amp;trackId=33">
                <span class="fallback-text">Moonrise</span></a></div>
            <a href="/title/51?ref=123">Another Day</a>
            <a href="https://other.invalid/title/100">Elsewhere</a>
            <a href="/title/not-a-number">Invalid</a>
            <a href="/title/29" hidden>Hidden title</a>
            <div aria-hidden="true"><a href="/watch/52">Invisible</a></div>
            <div role="dialog"><a href="/watch/97">In a dialog</a></div>
            """, at: "/browse")
        let shelves = try await rows(view)
        #expect(shelves.compactMap { $0["name"] as? String } == ["Continue Watching on Netflix", "New Releases"])
        let cards = shelves.flatMap { $0["items"] as? [[String: String]] ?? [] }
        #expect(cards.compactMap { $0["name"] } == ["Island", "Moonrise", "Another Day"])
        #expect(cards.compactMap { $0["path"] } == ["/watch/43", "/title/42", "/title/51"])
    }

    @Test func openUsesOnlyTheRequestedCatalogueLink() async throws {
        let view = try await fixture("""
            <a id="foreign" href="https://other.invalid/title/42">Foreign</a>
            <a id="disabled" href="/title/42" aria-disabled="true">Disabled</a>
            <a id="matched" href="/browse?jbv=42">Moonrise</a>
            """, at: "/browse")
        #expect(try await preview(view, "open", expected: "/title/999") == "missing")
        #expect(try await preview(view, "open") == "opening")
        #expect(try await events(view) == "matched")
    }

    private let series = """
        <div role="dialog" class="previewModal--container">
            <button id="close" aria-label="Close">×</button>
            <h2>Island</h2>
            <div>2024</div><div>2 Seasons</div><span class="maturity-number">TV-14</span>
            <span>Ultra HD 4K</span><span>Dolby Vision</span><span>Dolby Atmos</span>
            <p class="previewModal--overview">An expedition heads north.</p>
            <a id="resume" href="/watch/43?trackId=22">Resume</a>
            <select><option>Season 1</option><option>Season 2</option><option disabled>Season 3</option></select>
            <div class="episode-item">
                <span class="episode-item-number">1</span><h3>The Arrival</h3><div>47m</div>
                <p class="episode-synopsis">A ship appears.</p>
                <progress value="1" max="4"></progress>
                <a id="episode" href="/watch/44?trackId=999">Play</a>
            </div>
            <div class="more-like-this-container"><div class="titleCard--container"><h3>Unrelated</h3></div></div>
        </div>
        """

    @Test func previewReadsMetadataAndSelectsExactVisibleEpisode() async throws {
        let view = try await fixture(series)
        let info = try await details(view)
        #expect(info["description"] as? String == "An expedition heads north.")
        #expect(info["year"] as? String == "2024")
        #expect(info["length"] as? String == "2 Seasons")
        #expect(info["maturity"] as? String == "TV-14")
        #expect(info["formats"] as? [String] == ["Ultra HD 4K", "Dolby Vision", "Dolby Atmos"])
        #expect(info["season"] as? String == "Season 1")
        #expect(info["watchPath"] as? String == "/watch/43")
        #expect(info["resume"] as? Bool == true)
        let episodes = try #require(info["episodes"] as? [[String: Any]])
        #expect(episodes.count == 1)
        let first = try #require(episodes.first)
        #expect(first["path"] as? String == "/watch/44")
        #expect(first["title"] as? String == "The Arrival")
        #expect(first["number"] as? String == "1")
        #expect(first["summary"] as? String == "A ship appears.")
        #expect(first["length"] as? String == "47m")
        #expect(first["progress"] as? Double == 0.25)
        #expect(try await preview(view, "episode", season: "Season 2", selection: "The Arrival", number: "1") == nil)
        #expect(try await preview(view, "episode", season: "Season 1", selection: "The Arrival", number: "1") == "selected")
        #expect(try await preview(view, "play") == "selected")
        _ = try await preview(view, "close")
        #expect(try await events(view) == "episode,resume,close")
    }

    @Test func ignoresStalePreviewAndDisabledSeasons() async throws {
        let view = try await fixture(series)
        #expect(try await preview(view, "read", expected: "/title/45") == nil)
        #expect(try await preview(view, "play", expected: "/title/45") == nil)
        #expect(try await preview(view, "seasons") == #"["Season 1","Season 2"]"#)
        #expect(try await preview(view, "season", selection: "Season 3") == nil)
        #expect(try await preview(view, "season", selection: "Season 2") == "changed")
        #expect(try await events(view) == "Season 2")
    }

    @Test func customSeasonControlExcludesDisabledItems() async throws {
        let view = try await fixture("""
            <div role="dialog"><button aria-haspopup="listbox">Season 1</button>
            <div role="listbox"><div role="option" aria-disabled="true">Season 2</div>
            <div role="option" id="third">Season 3 (4 episodes)</div></div></div>
            """, at: "/title/42")
        #expect(try await preview(view, "seasons") == #"["Season 3"]"#)
        #expect(try await preview(view, "season", selection: "Season 2") == nil)
        #expect(try await preview(view, "season", selection: "Season 3") == "changed")
        #expect(try await events(view) == "third")
    }

    @Test(arguments: ["<input type=password>", "<div class=profiles-gate-container>Choose a profile</div>"])
    func gatesBlockCatalogueReadsAndCommands(_ gate: String) async throws {
        let view = try await fixture(gate + "<a href='/title/42'>Island</a>" + series)
        #expect(try await rows(view).isEmpty)
        #expect(try await preview(view, "read") == nil)
        #expect(try await preview(view, "play") == nil)
        #expect(try await events(view).isEmpty)
    }

    @Test(arguments: ["<a href='https://other.invalid/watch/43'>Play</a>", "<button disabled>Play</button>"])
    func invalidControlsNeverSelectOrFallBackToEpisodeRows(_ control: String) async throws {
        let view = try await fixture("""
            <div role="dialog">\(control)
            <div class="episode-item"><h3>Arrival</h3>\(control)</div></div>
            """)
        let info = try await details(view)
        #expect(info["canPlay"] as? Bool == false)
        #expect(info["watchPath"] as? String == "")
        #expect(try await preview(view, "play") == nil)
        #expect(try await preview(view, "episode", selection: "Arrival", number: "1") == nil)
        #expect(try await events(view).isEmpty)
    }
    @Test func excludesTrailersAndOtherSeriesCards() async throws {
        let view = try await fixture("""
            <div role="dialog" class="previewModal--container">
                <div>12 of 50m</div><div>2023</div><div>2 Seasons</div>
                <a href="/watch/46">Play Trailer</a>
                <a href="/watch/47">Resume</a>
                <div class="titleCard--container"><div>1</div><h3>Chapter One</h3></div>
                <div class="titleCard--container"><div>2 Seasons</div><span>HD</span><a href="/watch/44">Play</a></div>
            </div>
            """)
        let info = try await details(view)
        #expect(info["length"] as? String == "2 Seasons")
        #expect(info["watchPath"] as? String == "/watch/47")
        #expect((info["episodes"] as? [[String: Any]])?.count == 1)
        #expect((info["formats"] as? [String])?.isEmpty == true)
    }

    @Test func noActivationWithAmbiguousIDOrControls() async throws {
        let conflicting = try await fixture(series, at: "/title/43?jbv=42")
        #expect(try await preview(conflicting, "play") == nil)
        let ambiguous = try await fixture("<div role=dialog><a href='/watch/1'>Play</a><a href='/watch/2'>Play</a></div>")
        #expect(try await preview(ambiguous, "play") == nil)
        let unrelated = try await fixture("<div role=dialog><button>Play</button></div>" + series)
        #expect(try await preview(unrelated, "play") == nil)
    }
    @Test func nestedWatchButtonCountsAsOnePrimaryAction() async throws {
        let view = try await fixture("""
            <div class="previewModal--container">
                <a class="playLink" href="/watch/45"><button>Resume</button></a>
                <a class="playLink" href="/watch/46"><button>Play Trailer</button></a>
            </div>
            """)
        let info = try await details(view)
        #expect(info["watchPath"] as? String == "/watch/45")
        #expect(info["resume"] as? Bool == true)
    }
}
