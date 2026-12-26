import Foundation
import Playback
import Testing
import WebKit
@testable import Velvet

struct AuditSearchTests {
    private func palette(_ term: String, _ filter: SearchFilter, titles: [RecentTitle] = [],
                         saved: PersonalLibrary = .init()) -> [QuickAction] {
        QuickAction.results(query: term, titles: titles, bookmarks: [], player: false, recognized: true,
                            mini: false, fullScreen: false, personal: saved, filter: filter)
    }

    @Test func verifiedSeasonAppearsAsSeriesAndEpisodeAcrossSearchViews() throws {
        let point = try #require(ResumePoint(path: "/watch/970021", position: 13, duration: 1234))
        let season = SeasonProgress(name: "Season 4", index: 3, total: 7, next: nil)
        let title = RecentTitle(name: "Lumenvale · The Orchard", point: point, seasonInfo: season)
        let hits = SearchHit.library("Lumenvale", titles: [title], bookmarks: [], personal: .init())
        #expect(hits.first?.kind == .series)
        #expect(palette("", .episodes, titles: [title]).map(\.id) == [.title(title.id)])
        #expect(palette("", .films, titles: [title]).isEmpty)
    }

    @Test func exactSavedTitlePrecedesPartialAndRemoteRows() throws {
        let term = "Xylandra"
        let partials = (1...3).map { SavedTitle(path: "/title/97003\($0)", name: "Beyond Xylandra \($0)") }
        let exact = SavedTitle(path: "/title/970034", name: term)
        let library = PersonalLibrary(queue: partials + [exact])
        let rows = palette(term, .all, saved: library)
        let url = try #require(Catalogue.search(term))
        let order: [QuickAction.Target] = [.title(exact.id), .title(partials[0].id), .title(partials[1].id),
                                            .search(url), .title(partials[2].id)]
        #expect(rows.map(\.id) == order)
        #expect(QuickAction.selection(in: rows, current: nil)?.id == .title(exact.id))
        let local = SearchHit.library(term, titles: [], bookmarks: [], personal: library)
        #expect(local.first?.id == exact.id)
        let mixed = SearchHit.library(" xYlándra ", titles: [], bookmarks: [], personal: library,
                                      catalogue: [SearchHit(item: partials[1])])
        #expect(mixed.first?.id == exact.id)
        #expect(mixed.count == 4)
    }

    @Test func noBookmarkMatchesRequiresExplicitRemoteSelection() throws {
        let term = "Synthetic notebook 970041"
        let rows = palette(term, .bookmarks)
        let url = try #require(Catalogue.search(term))
        #expect(rows.map(\.id) == [.search(url)])
        #expect(rows.allSatisfy { $0.isRemoteSearch })
        #expect(QuickAction.selection(in: rows, current: nil) == nil)
        #expect(QuickAction.selection(in: rows, current: .settings) == nil)
        #expect(QuickAction.selection(in: rows, current: nil, step: 1)?.id == .search(url))
        #expect(QuickAction.selection(in: rows, current: .search(url))?.id == .search(url))
        #expect(palette("", .bookmarks).isEmpty)
    }

    @Test func libraryMembershipSurvivesCatalogueNameChange() throws {
        let saved = SavedTitle(path: "/title/970051", name: "Earlier alias")
        let current = SavedTitle(path: saved.path, name: "Celadon Harbour")
        let library = PersonalLibrary(queue: [saved])
        let catalogue = [SearchHit(item: current, kind: .film)]
        let merged = SearchHit.library("Celadon", titles: [], bookmarks: [], personal: library, catalogue: catalogue)
        let hit = try #require(merged.first)
        #expect(library.queue.contains { $0.id == hit.id })
        #expect(hit.matches(.library, genre: ""))
        #expect(hit.name == current.name)
        #expect(hit.kind == .film)
        let other = SearchHit.library("Celadon", titles: [], bookmarks: [], personal: .init(), catalogue: catalogue)
        #expect(other.first?.local == false)
        #expect(SearchHit.library("Celadon", titles: [], bookmarks: [], personal: library).isEmpty)
    }

    @Test func eitherExactNameRanksARenamedSavedTitleFirst() {
        let saved = SavedTitle(path: "/title/970052", name: "Old Alias")
        let current = SavedTitle(path: saved.path, name: "New Name")
        let library = PersonalLibrary(favourites: [saved])
        for term in [saved.name, current.name] {
            let partial = SavedTitle(path: "/title/970053", name: "Beyond \(term)")
            let catalogue = [SearchHit(item: partial), SearchHit(item: current)]
            let hits = SearchHit.library(term, titles: [], bookmarks: [], personal: library, catalogue: catalogue)
            #expect(hits.map(\.id) == [saved.id, partial.id])
            #expect(hits.first?.name == current.name)
            #expect(hits.filter(\.local).map(\.id) == [saved.id])
        }
    }

    @Test func quickAddDecoderRequiresAWatchPath() {
        let title = CardReadout.title(["name": "Celestial Thicket", "path": "/title/970061"])
        #expect(title == nil)
        #expect(CardReadout.title(["name": "Thicket", "path": "/watch/970061"])?.catalogue == false)
        #expect(CardReadout.title(["name": "Thicket", "path": "/watch/970061?track=2"]) == nil)
    }

    @MainActor @Test func sameQueryResubmissionRejectsEarlierRequestAndHonorsConfirmedEmptyResult() throws {
        let session = NetflixSearchSession()
        let hit = SearchHit(item: SavedTitle(path: "/title/970071", name: "Topaz Harbour"))
        session.begin("Topaz", profile: "synthetic-970071")
        let first = try #require(session.pending)
        session.begin("Topaz", profile: "synthetic-970071")
        let second = try #require(session.pending)
        session.receive([hit], request: first, profile: "synthetic-970071", finished: true)
        #expect(session.results.isEmpty)
        #expect(session.pending == second)
        session.receive([hit], request: second, profile: "synthetic-970071", finished: false)
        #expect(session.results == [hit])
        session.receive([], request: second, profile: "synthetic-970071", finished: false)
        #expect(session.results == [hit])
        session.receive([], request: second, profile: "synthetic-970071", finished: true)
        #expect(session.pending == nil)
        #expect(session.results.isEmpty)
        #expect(!session.readFailed)
    }

    @MainActor @Test func missingOrMalformedReadoutIsNotAnEmptySearch() throws {
        #expect(SearchHit.sample(nil) == nil)
        #expect(SearchHit.sample("not json") == nil)
        #expect(SearchHit.sample("[]") == [])
        let session = NetflixSearchSession()
        session.begin("Topaz", profile: "sample")
        let first = try #require(session.pending)
        let provisional = SearchHit(item: SavedTitle(path: "/title/970071", name: "Topaz Harbour"))
        session.receive([provisional], request: first, profile: "sample", finished: false)
        session.receive(nil, request: first, profile: "sample", finished: true)
        #expect(session.readFailed)
        #expect(session.results.isEmpty)
        session.begin("Topaz", profile: "sample")
        #expect(!session.readFailed)
        let second = try #require(session.pending)
        session.receive(nil, request: first, profile: "sample", finished: true)
        #expect(session.pending == second)
        session.receive([], request: second, profile: "sample", finished: true)
        #expect(!session.readFailed && session.results.isEmpty)
    }

    @MainActor @Test(.timeLimit(.minutes(1))) func onlyExplicitSearchResultsOrNoMatchesAreRead() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 500), configuration: config)
        let base = try #require(Catalogue.search("Topaz"))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'">
            <body></body>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        let card = #"<a href="/title/970071">Topaz</a>"#
        let region = "<div class='search-results'>\(card)</div>"
        func read(_ markup: String) async throws -> String? {
            try await view.callAsyncJavaScript("document.body.innerHTML = markup;\n" + SearchReadout.results,
                arguments: ["markup": markup, "expected": "Topaz"], in: nil, contentWorld: .defaultClient) as? String
        }
        let result = try await read(region)
        #expect(SearchHit.sample(result)?.first?.name == "Topaz")
        #expect(try await read(card) == nil)
        #expect(try await read("<input type='password'>" + region) == nil)
        #expect(try await read("<div aria-busy='true'>" + region + "</div>") == nil)
        #expect(try await read("<div class='no-results'>Unrelated</div>" + region) == result)
        #expect(try await read("<div class='search-no-results'>No results</div>" + card) == "[]")
        for attribute in ["aria-modal='true'", "data-uia='preview-modal'", "data-uia='previewModal--container'"] {
            #expect(try await read("<div \(attribute)>Preview</div>" + region) == nil)
        }
    }
}
