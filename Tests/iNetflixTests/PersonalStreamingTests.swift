import Playback
import Testing
import WebKit
@testable import iNetflix

@MainActor
struct PersonalStreamingTests {
    private let movie = SavedTitle(path: "/watch/1", name: "Voyage")
    private let episode = SavedTitle(path: "/watch/2", name: "Sea · Chapter 1 · High Tide")
    private let sample = Reading(["state": "Playing", "position": "120", "duration": "3600"])

    @Test func privateViewingPreservesProgressQueueAndProfiles() throws {
        let suite = "PrivateTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Alex")
        history.recordSearch(" Ocean ")
        history.record(path: movie.path, title: movie.name, sample: sample)
        history.enqueue(episode, at: .next)
        let before = history.archive
        defaults.set(true, forKey: "libraryBackups")
        history.setPrivate(true)
        history.recordSearch("secret")
        history.record(path: episode.path, title: episode.name, sample: sample)
        history.complete(movie.path)
        history.beginPlayback(episode.path)
        history.save()
        #expect(history.searches == ["Ocean"])
        #expect(!history.hasBackup && history.archive == before)
        history.select(profile: "Blake")
        #expect(history.privateViewing && history.searches.isEmpty && history.titles.isEmpty)
        history.setPrivate(false)
        history.recordSearch("Mountains")
        history.select(profile: "Alex")
        #expect(history.archive == before)
        history.recordSearch("Sky")
        history.recordSearch("ocean")
        #expect(history.searches == ["ocean", "Sky"])
        history.forgetSearch("Sky")
        #expect(history.searches == ["ocean"])
        history.clearProfileSearches()
        history.select(profile: "Blake")
        #expect(history.searches == ["Mountains"])
        defaults.set(false, forKey: "rememberSearches")
        history.recordSearch("Sea")
        #expect(history.searches == ["Mountains"])
        history.signedOut()
        history.select(profile: "Blake")
        #expect(history.searches.isEmpty)
    }

    @Test func privacyLockWorksEvenWithPauseDisabled() throws {
        let suite = "LockTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "pauseWhenLocked")
        defaults.set(true, forKey: "privateOnLock")
        let system = SystemEvents(defaults: defaults)
        var locks = 0
        system.onPrivacyLock = { locks += 1 }
        system.lock(screen: true)
        system.lock(session: true)
        #expect(locks == 1)
        system.lock(screen: false, session: false)
        system.lock(session: true)
        #expect(locks == 2)
    }

    @Test func queueCanMoveUndoAndEstimatePartialDurations() throws {
        let suite = "QueueTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Alex")
        history.record(path: movie.path, title: movie.name, sample: sample)
        var timed = episode
        timed.duration = 900
        history.enqueue(movie, at: .last)
        history.enqueue(timed, at: .next)
        history.enqueue(movie, at: .next)
        #expect(history.personal.queue == [movie, timed])
        history.toggle(movie, in: .queue)
        history.undoRemoval()
        #expect(history.personal.queue == [movie, timed])
        let estimate = QueueEstimate(queue: history.personal.queue, titles: history.titles)
        #expect(estimate.seconds == 4380 && estimate.unknown == 0)
        history.complete(movie.path)
        let partial = QueueEstimate(queue: [movie, episode], titles: history.titles)
        #expect(partial.seconds == 3600 && partial.unknown == 1)
        history.toggle(movie, in: .queue)
        history.select(profile: "Blake")
        history.undoRemoval()
        #expect(history.personal.queue.isEmpty)
    }

    @Test func episodeSelectionAndArchiveAreBoundToOneTarget() throws {
        let reference = EpisodeReference(season: "Season 2", number: "1", title: "High Tide")
        func menu(_ count: Int) throws -> EpisodeReadout {
            let item = #"{"number":"1","title":"High Tide","summary":"","current":false,"id":"a","enabled":true}"#
            let entries = Array(repeating: item, count: count).joined(separator: ",")
            let json = #"{"episodes":[\#(entries)],"seasons":[],"season":"Season 2","hasSeasonList":false,"previous":false,"next":false,"available":true}"#
            return try JSONDecoder().decode(EpisodeReadout.self, from: Data(json.utf8))
        }
        let single = try menu(1)
        let ambiguous = try menu(2)
        #expect(reference.match(in: single)?.id == "a")
        #expect(reference.match(in: ambiguous) == nil)
        #expect(EpisodeReference(season: "Season 1", number: "1", title: "High Tide").match(in: single) == nil)
        var item = episode
        item.episode = reference
        #expect(item.id != episode.id)
        let archive = LibraryArchive(titles: [], bookmarks: [], personal: .init(queue: [episode, item]))
        let roundTrip = try LibraryArchive.decode(JSONEncoder().encode(archive))
        #expect(roundTrip == archive)
        let selection = EpisodeSelection(id: item.id, path: episode.path, profile: "A", document: 1)
        #expect(selection.matches(path: episode.path, profile: "A", document: 1))
        #expect(!selection.matches(path: movie.path, profile: "A", document: 1))
        #expect(!selection.matches(path: episode.path, profile: "B", document: 1))
        #expect(!selection.matches(path: episode.path, profile: "A", document: 2))
    }

    @Test func searchIndexesProgressCollectionsBookmarksAndNotes() throws {
        let point = try #require(ResumePoint(path: movie.path, position: 100, duration: 200))
        let title = RecentTitle(name: movie.name, point: point)
        let scene = SceneBookmark(item: title, name: "Departure", folder: "Ocean", notes: "Sails unfurl")
        let group = TitleCollection(name: "Winter", items: [movie])
        let personal = PersonalLibrary(queue: [episode], favourites: [movie], collections: [group])
        func search(_ term: String, _ filter: SearchFilter = .all) -> [QuickAction] {
            QuickAction.results(query: term, titles: [title], bookmarks: [scene], player: false, recognized: true,
                                mini: false, fullScreen: false, personal: personal, searches: ["Waves"], filter: filter)
        }
        #expect(search("", .films).map(\.id) == [.title(movie.id)])
        #expect(search("", .episodes).map(\.id) == [.title(episode.id)])
        #expect(search("ocean SAILS", .bookmarks).first?.id == .scene(scene.id))
        #expect(search("Winter Voyage").first?.progress == 0.5)
        #expect(search("favouri").contains { $0.id == .title(movie.id) })
        #expect(search("wav").first?.id == .suggestion("Waves"))
        #expect(!search("Waves").contains { $0.id == .suggestion("Waves") })
    }

    @Test func homeOrderAndStatusItemSettings() {
        let order = Shelf.ordered("queue,junk,recent,queue")
        #expect(order.prefix(2) == [.queue, .recent])
        #expect(order.count == Shelf.allCases.count && Set(order) == Set(Shelf.allCases))
        #expect(!MenuBarVisibility.off.shows(player: true, playing: true))
        #expect(MenuBarVisibility.player.shows(player: true, playing: false))
        #expect(!MenuBarVisibility.playing.shows(player: true, playing: false))
        #expect(MenuBarVisibility.playing.shows(player: true, playing: true))
        #expect(!MenuBarVisibility.player.shows(player: false, playing: true))
    }

    @Test(.timeLimit(.minutes(1))) func quickAddOnlyFindsVisibleCatalogueWatchLinks() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <section class="title-card"><h2>Voyage</h2><a href="/watch/1?tracking=abc">Play</a></section>
            <a href="/watch/1">Duplicate</a><a href="/title/3">Details</a>
            <a hidden href="/watch/4">Hidden</a><a href="https://example.com/watch/5">Other</a>
            <div aria-hidden="true"><a href="/watch/6">Hidden parent</a></div>
            <a href="https://name@www.netflix.com/watch/8">Credentials</a>
            <div>\(String(repeating: "<br>", count: 100))</div><a href="/watch/7">Below</a>
            """, baseURL: URL(string: "https://www.netflix.com/browse"))
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let values = try await view.callAsyncJavaScript(CardReadout.visible, arguments: [:], in: nil,
                                                       contentWorld: .defaultClient) as? [[String: String]]
        #expect(values?.compactMap(CardReadout.title) == [movie])
    }
}
