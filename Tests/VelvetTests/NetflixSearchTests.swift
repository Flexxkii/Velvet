import Playback
import Testing
import WebKit
@testable import Velvet

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct NetflixSearchTests {
    private func fixture(_ html: String, at base: URL) async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'">
            <body>\(html)</body>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        return view
    }

    private func read(_ html: String, query: String = "Stone", expected: String = "Stone") async throws -> String? {
        let url = try #require(Catalogue.search(query))
        let view = try await fixture(html, at: url)
        // Simulate resolved image addresses without creating network requests.
        _ = try await view.evaluateJavaScript("""
            for (const img of document.images) {
                Object.defineProperty(img, 'currentSrc', {value: img.id === 'poster'
                    ? 'https://art.nflximg.net/stone.jpg?r=098f'
                    : 'https://art.nflximg.net/private.jpg?token=redacted'});
            }
            void 0
            """, in: nil, contentWorld: .defaultClient)
        return try await view.callAsyncJavaScript(SearchReadout.results, arguments: ["expected": expected],
                                                  in: nil, contentWorld: .defaultClient) as? String
    }

    @Test func rendersOnlyEnabledCardsForTheExactQuery() async throws {
        let term = "C++ & stone"
        let text = try await read("""
            <header><a href="/title/3">Not a result</a></header>
            <div class="search-results">
                <div class="title-card">
                    <a href="/watch/91"><img width="210" height="118" id="poster" alt="Stone Island"></a>
                    <a href="/search?q=Stone&amp;jbv=12&amp;trackId=91">More Info</a>
                    <span class="duration">3 Seasons</span>
                    <span data-uia="genres">Mystery, Drama</span>
                    <span class="genre" hidden>Romance</span>
                </div>
                <a href="/title/12">Duplicate</a>
                <a href="/watch/13?trackId=2" aria-label="Stone River"><img width="160" height="90">
                    <span class="title-type">Movie</span></a>
                <a href="/title/14">Stone Movie</a>
                <a href="https://other.invalid/title/14">Foreign</a>
                <a href="/title/15" hidden>Invisible</a>
                <a href="/title/16" aria-disabled="true">Disabled</a>
                <a href="/title/broken">Malformed</a>
            </div>
            """, query: term, expected: term)
        let payload = try #require(text)
        #expect(!payload.contains("trackId") && !payload.contains("token"))
        let hits = SearchHit.decode(payload)
        try #require(hits.count == 3)
        #expect(hits.map(\.id) == ["/title/12", "/watch/13", "/title/14"])
        #expect(hits.map(\.name) == ["Stone Island", "Stone River", "Stone Movie"])
        #expect(hits[0].matches(.series, genre: "Mystery"))
        #expect(!hits[0].matches(.all, genre: "Romance"))
        #expect(hits[0].item.artwork?.absoluteString == "https://art.nflximg.net/stone.jpg")
        #expect(hits[1].item.artwork == nil)
        #expect(hits[1].matches(.films, genre: ""))
        #expect(!hits[2].matches(.films, genre: ""))
        #expect(!hits[2].matches(.series, genre: ""))
    }

    @Test func ignoresStaleSearchesModalsAndProfileGates() async throws {
        let link = #"<a href="/title/123">Stone</a>"#
        #expect(try await read(link, expected: "Older") == nil)
        #expect(try await read("<input type=password>" + link) == nil)
        #expect(try await read("<div role=dialog>Preview</div>" + link) == nil)
        #expect(try await read("<div class=profiles-gate-container>Profiles</div>" + link) == nil)
    }

    @Test func previewEnrichesTheSameResultAndKeepsItsPosition() async throws {
        let url = try #require(URL(string: "https://www.netflix.com/search?q=Stone&jbv=12"))
        let view = try await fixture("""
            <div role="dialog">
              <a href="/browse/genre/77">Adventure Movies</a>
              <div class="more-like-this-container"><a href="/browse/genre/78">TV Shows</a></div>
              <span class="genre" hidden>Hidden label</span>
            </div>
            """, at: url)
        let result = try await view.callAsyncJavaScript(DiscoveryReadout.preview,
            arguments: ["expected": "/title/12", "action": "read"], in: nil, contentWorld: .defaultClient)
        let data = Data(try #require(result as? String).utf8)
        let details = try JSONDecoder().decode(PreviewInfo.self, from: data)
        let session = NetflixSearchSession()
        let hits = [SearchHit(item: SavedTitle(path: "/title/1", name: "First")),
                    SearchHit(item: SavedTitle(path: "/title/12", name: "Stone"))]
        session.begin("Stone", profile: "a")
        let request = try #require(session.pending)
        session.receive(hits, request: request, profile: "a", finished: false)
        session.annotate(hits[1].item, details: details)
        session.receive(hits, request: request, profile: "a", finished: true)
        #expect(session.results.map(\.id) == hits.map(\.id))
        #expect(session.results.first?.kind == nil)
        #expect(session.results.last?.kind == .film)
        #expect(session.results.last?.genres == ["Adventure Movies"])
    }

    @Test func localMatchesIncludeCollectionsScenesFoldersAndNotes() throws {
        let point = try #require(ResumePoint(path: "/watch/123", position: 56, duration: 7200))
        let title = RecentTitle(name: "Planète · E2", point: point)
        let scene = SceneBookmark(item: title, name: "Dolphins", folder: "Ocean", notes: "The deep dive")
        let movie = SavedTitle(path: "/title/27", name: "Blue")
        let personal = PersonalLibrary(queue: [movie], favourites: [movie],
                                       collections: [TitleCollection(name: "For later", items: [movie])])
        func hits(_ text: String) -> [SearchHit] {
            SearchHit.library(text, titles: [title], bookmarks: [scene], personal: personal)
        }
        #expect(hits("").isEmpty)
        #expect(hits("Ocean dive").first?.scene == scene.id)
        #expect(hits("planète").first?.kind == .series)
        #expect(hits("later blue").map(\.id) == [movie.id])
        #expect(hits("favourites").map(\.id) == [movie.id])
        let combined = SearchHit.combine([SearchHit(item: movie, kind: .film)], local: hits("Blue"))
        #expect(combined.count == 1)
        #expect(combined.first?.matches(.library, genre: "") == true)
        #expect(combined.first?.matches(.films, genre: "") == true)
    }

    @Test func discoverMatchesOnlyCurrentProfileAndDeduplicatesQueueEntries() throws {
        let home = HomeState()
        let card = DiscoverRow.Card(path: "/title/12", name: "Planète bleue", artwork: "")
        let other = DiscoverRow.Card(path: "/watch/13", name: "Planète bleue 2", artwork: "")
        let invalid = DiscoverRow.Card(path: "/watch/bad", name: "Planète bleue", artwork: "")
        home.store([DiscoverRow(name: "New", items: [card, invalid]),
                    DiscoverRow(name: "Popular", items: [card, other])], profile: "a")
        func matches(_ owner: String?) -> [SearchHit] {
            SearchHit.discovered(" BLEUE  planète ", in: home, profile: owner)
        }
        #expect(matches(nil).isEmpty)
        #expect(matches("b").isEmpty)
        #expect(SearchHit.discovered(" ", in: home, profile: "a").isEmpty)
        #expect(SearchHit.discovered("Popular", in: home, profile: "a").isEmpty)
        let hits = matches("a")
        #expect(hits.map(\.id) == [card.path, other.path])
        var library = PersonalLibrary()
        let first = try #require(hits.first)
        #expect(!first.local)
        library.enqueue(first.item, at: .last)
        let local = SearchHit.library("bleue", titles: [], bookmarks: [], personal: library)
        let combined = SearchHit.combine(hits, local: local)
        #expect(combined.map(\.id) == [card.path, other.path])
        #expect(combined.filter { $0.matches(.library, genre: "") }.map(\.id) == [card.path])
        home.reset()
        #expect(matches("a").isEmpty)
    }

    @Test func playbackFiltersUseOnlyAvailablePreviewMetadataForThisProfile() throws {
        let home = HomeState()
        let card = DiscoverRow.Card(path: "/title/12", name: "Stone", artwork: "")
        let row = DiscoverRow(name: "New", items: [card])
        home.store([row], profile: "a")
        let request = PreviewRequest(item: try #require(card.item), profile: "a", play: false)
        let info = PreviewInfo(description: "", year: "", length: "", maturity: "", artwork: "",
                               season: "", watchPath: "", formats: [], genres: ["Adventure"], format: "film",
                               canChoose: false, canPlay: true, resume: false, episodes: [])
        home.storePreview(info, request: request)
        let hits = SearchHit.discovered("Stone", in: home, profile: "a")
        #expect(hits.first?.matches(.films, genre: "Adventure") == true)
        #expect(SearchHit.scopes(for: hits, watching: true, genre: "") == [.all, .films, .library])
        #expect(SearchHit.scopes(for: hits, watching: true, genre: "Drama") == [.all, .library])
        home.store([row], profile: "b")
        let unverified = SearchHit.discovered("Stone", in: home, profile: "b")
        #expect(unverified.count == 1)
        #expect(unverified.first?.genres.isEmpty == true)
        #expect(SearchHit.scopes(for: unverified, watching: true, genre: "") == [.all, .library])
        #expect(SearchHit.scopes(for: unverified, watching: false, genre: "") == SearchHit.Scope.allCases)
    }

    @Test func draftChangesNeverCreateARequestAndInvalidateEarlierResults() throws {
        let session = NetflixSearchSession()
        let card = SearchHit(item: SavedTitle(path: "/title/4", name: "Rock"))
        session.edit("Stone", profile: "a")
        #expect(session.pending == nil)
        #expect(session.submitted.isEmpty)
        session.begin("Stone", profile: "a")
        let stale = try #require(session.pending)
        session.edit("Rock", profile: "a")
        session.receive([card], request: stale, profile: "a", finished: true)
        #expect(session.results.isEmpty)
        session.begin("Rock", profile: "a")
        let current = try #require(session.pending)
        session.receive([card], request: current, profile: "b", finished: true)
        #expect(session.results.isEmpty)
        session.receive([card], request: current, profile: "a", finished: true)
        #expect(session.results == [card])
        session.edit("Rock", profile: "b")
        #expect(session.results.isEmpty)
        session.reset()
        #expect(session.query.isEmpty && session.profileKey == nil)
    }

    @Test func keyboardMovesByColumnAndReturnsToTheField() {
        let rows = (1...7).map { SearchHit(item: SavedTitle(path: "/title/\($0)", name: "Card \($0)")) }
        #expect(SearchHit.move(3, from: nil, in: rows)?.id == rows[0].id)
        #expect(SearchHit.move(3, from: rows[1].id, in: rows)?.id == rows[4].id)
        #expect(SearchHit.move(-3, from: rows[1].id, in: rows) == nil)
        #expect(SearchHit.move(3, from: rows[5].id, in: rows)?.id == rows.last?.id)
        #expect(SearchHit.move(1, from: nil, in: []) == nil)
    }
}
