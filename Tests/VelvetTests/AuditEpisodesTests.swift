import Foundation
import Playback
import Testing
import WebKit
@testable import Velvet

@MainActor
struct AuditEpisodesTests {
    private let origin = "/watch/970100"
    private let series = SavedTitle(path: "/title/970000", name: "Synthetic Meridian")

    private func preview(_ rows: [(String, String, String)]) -> PreviewInfo {
        PreviewInfo(description: "", year: "", length: "", maturity: "", artwork: "",
                    season: "Season 17", watchPath: origin, formats: [], canChoose: true,
                    canPlay: true, resume: false, episodes: rows.map { row in
            PreviewInfo.Episode(number: row.0, title: row.1, summary: "", path: row.2,
                                artwork: "", length: "", progress: nil)
        })
    }

    @Test func switchingLinklessQueueItemsOnSamePlayerRestartsCountdown() throws {
        let listing = preview([("1", "Quay", origin), ("2", "Frost", ""), ("3", "Veil", "")])
        let first = try #require(listing.progress(at: 0, for: series, playing: origin).next)
        let second = try #require(listing.progress(at: 1, for: series, playing: origin).next)
        #expect(first.id != second.id && first.path == second.path)
        var library = PersonalLibrary(queue: [SavedTitle(path: origin, name: "Quay"), first, second])
        var queue = QueuePlayback()
        func tick(_ second: Int) -> QueuePlayback.Offer? {
            queue.observe(path: origin, profile: "Meridian Viewer", next: library.next(after: origin),
                          state: "Ended", remaining: 0, postplay: false, allowed: true,
                          automatic: true, now: Double(second))
        }
        for instant in 0...4 { #expect(tick(instant) == nil) }
        #expect(queue.offer?.countdown == 1 && queue.offer?.item == first)
        library.enqueue(second, at: .next)
        #expect(tick(5) == nil)
        #expect(queue.offer?.countdown == 5 && queue.offer?.item == second)
        for instant in 6...9 { #expect(tick(instant) == nil) }
        #expect(tick(10)?.item == second)
    }

    @Test func previewNeverSubstitutesCatalogueIDForMissingWatchLink() throws {
        let listing = preview([("1", "Quay", origin), ("2", "Frost", "")])
        let request = PreviewRequest(item: series, profile: "Meridian Viewer", play: true)
        let target = listing.playback(request: request, path: origin, episode: nil)
        #expect(target.destination?.path == origin)
        #expect(listing.playback(request: request, path: series.path, episode: nil).destination == nil)
        let next = try #require(target.season?.next)
        #expect(next.path == origin && next.episode?.title == "Frost")
        #expect(next.id != origin)
        let point = try #require(ResumePoint(path: origin, position: 72, duration: 1320))
        let estimate = QueueEstimate(queue: [next], titles: [RecentTitle(name: "Quay", point: point)])
        #expect(estimate.seconds == 0 && estimate.unknown == 1)
    }

    @Test func duplicateEpisodeLabelsRetainTheChosenPathAndProgress() throws {
        let listing = preview([("1", "Repeat", origin), ("1", "Repeat", "/watch/970101"), ("2", "Delta", "/watch/970102")])
        let request = PreviewRequest(item: series, profile: "Meridian Viewer", play: false)
        let choice = listing.episodes[1]
        #expect(choice.id != listing.episodes[0].id)
        let playback = listing.playback(request: request, path: choice.path, episode: choice)
        #expect(playback.destination?.path == choice.path)
        #expect(playback.season?.index == 2)
        #expect(playback.season?.next?.path == "/watch/970102")
    }

    @Test func equivalentUnicodeEpisodeTitlesShareOneQueueEntry() throws {
        let composed = preview([("1", "Quay", origin), ("2", "Cr\u{00E8}me", "")])
        let decomposed = preview([("1", "Quay", origin), ("2", "Cre\u{0300}me", "")])
        let first = try #require(composed.progress(at: 0, for: series, playing: origin).next)
        let second = try #require(decomposed.progress(at: 0, for: series, playing: origin).next)
        #expect(first == second)
        #expect(first.id == second.id)
        var library = PersonalLibrary()
        library.enqueue(first, at: .next)
        library.enqueue(second, at: .last)
        #expect(library.queue == [second])
    }

    @Test func linklessHistoryRequiresSeriesSeasonNumberAndTitle() throws {
        let listing = preview([("2", "Crème", ""), ("3", "Crème", "")])
        let choice = listing.episodes[0]
        let point = try #require(ResumePoint(path: origin, position: 72, duration: 144))
        let exact = RecentTitle(name: "Synthetic Meridian · Season 17 · E2 · Cre\u{0300}me", point: point)
        #expect(listing.watchedFraction(choice, for: series, titles: [exact]) == 0.5)
        #expect(listing.historyMatch(choice, for: series, titles: [exact]) == exact)
        #expect(listing.historyMatch(listing.episodes[1], for: series, titles: [exact]) == nil)
        for label in ["Another Meridian · Season 17 · E2 · Crème", "Synthetic Meridian · Season 18 · E2 · Crème",
                      "Synthetic Meridian · Season 17 · E3 · Crème", "Synthetic Meridian · Season 17 · E2 · Cream",
                      "Synthetic Meridian · E2 · Crème", "Synthetic Meridian · Season 17 · Crème"] {
            let other = RecentTitle(name: label, point: point)
            #expect(listing.historyMatch(choice, for: series, titles: [other]) == nil)
            #expect(listing.watchedFraction(choice, for: series, titles: [other]) == nil)
        }
        let season = SeasonProgress(name: "Season 17", index: 2, total: 3, next: nil)
        let short = RecentTitle(name: "Synthetic Meridian · E2 · Crème", point: point, seasonInfo: season)
        #expect(listing.historyMatch(choice, for: series, titles: [short]) == short)
        #expect(listing.historyMatch(choice, for: series, titles: [short, exact]) == nil)
    }

    @Test func catalogueHandoffCannotClaimAnUnrelatedDestination() throws {
        let listing = preview([("1", "Quay", origin), ("2", "Frost", ""), ("3", "Veil", "")])
        let request = PreviewRequest(item: series, profile: "Meridian Viewer", play: true)
        let destination = "/watch/970101"
        let selected = listing.episodes[1]
        let fresh = try menu("Frost")
        for evidence in [nil, try menu("Veil"), try menu("Frost", season: "Season 16"),
                         try menu("Frost", duplicate: true), try menu("Frost", watchPath: origin)] {
            let result = listing.playback(request: request, path: destination, episode: selected,
                                          currentMenu: evidence, document: 45)
            #expect(!result.confirmed && result.destination == nil && result.season == nil)
            #expect(!result.matches(path: destination, profile: request.profile, document: 45))
        }
        #expect(!listing.playback(request: request, path: destination, episode: nil).confirmed)
        #expect(!listing.playback(request: request, path: destination, episode: listing.episodes[0]).confirmed)
        #expect(!listing.playback(request: request, path: origin, episode: selected,
                                  currentMenu: fresh, document: 45).confirmed)
        let result = listing.playback(request: request, path: destination, episode: selected,
                                      currentMenu: fresh, document: 45)
        #expect(result.matches(path: destination, profile: request.profile, document: 45))
        #expect(result.season?.index == 2 && result.season?.next?.episode?.title == "Veil")
        #expect(!result.matches(path: destination, profile: request.profile, document: 46))
        #expect(!result.matches(path: destination, profile: "Another Viewer", document: 45))
    }

    private func menu(_ current: String, season: String = "Season 17", duplicate: Bool = false,
                      watchPath: String? = nil) throws -> EpisodeReadout {
        var frost: [String: Any] = ["id": "a", "number": "2", "title": "Frost", "summary": "",
                                    "current": current == "Frost", "enabled": true]
        frost["watchPath"] = watchPath
        let veil: [String: Any] = ["id": "b", "number": "3", "title": "Veil", "summary": "",
                                   "current": current == "Veil", "enabled": true]
        let data = try JSONSerialization.data(withJSONObject: [
            "episodes": [frost, duplicate ? frost : veil], "season": season, "seasons": [],
            "hasSeasonList": false, "previous": false, "next": false, "available": true
        ] as [String: Any])
        return try JSONDecoder().decode(EpisodeReadout.self, from: data)
    }

    @Test func linklessQueueRemovalNeedsFreshCurrentEpisodeEvidence() throws {
        let suite = "AuditEpisodesTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Meridian Viewer")
        let profile = try #require(history.profileKey)
        let listing = preview([("1", "Quay", origin), ("2", "Frost", ""), ("3", "Veil", "")])
        let item = try #require(listing.progress(at: 0, for: series, playing: origin).next)
        let next = try #require(listing.progress(at: 1, for: series, playing: origin).next)
        history.enqueue(item, at: .next)
        history.enqueue(next, at: .last)
        let browser = Browser()
        let request = EpisodeRequest(item: item, profile: profile, document: browser.document)
        let destination = "/watch/970101"
        let initial = try menu("Veil")
        let target = try #require(item.episode?.match(in: initial))
        func consume(_ evidence: EpisodeReadout?) -> Bool {
            browser.episodeSelection = request.confirmedSelection(target: target, path: destination,
                document: browser.document, currentMenu: evidence)
            return browser.consumeEpisode(path: destination, history: history)
        }
        // An ignored click and unrelated autoplay still change the watch path.
        #expect(!consume(nil))
        #expect(!consume(initial))
        #expect(try !consume(menu("Frost", season: "Season 16")))
        #expect(try !consume(menu("Frost", duplicate: true)))
        #expect(try !consume(menu("Frost", watchPath: "/watch/970103")))
        let confirmed = try menu("Frost")
        history.setPrivate(true)
        #expect(!consume(confirmed))
        #expect(history.personal.queue == [item, next])
        history.setPrivate(false)
        #expect(consume(confirmed))
        #expect(!browser.consumeEpisode(path: destination, history: history))
        #expect(history.personal.queue == [next])
    }

    @Test(.timeLimit(.minutes(1))) func staleWatchLinksAndInterruptedClicksAreRejected() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com" + origin))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <video></video><button aria-label="Episodes" aria-controls="listing">Episodes</button>
            <section id="listing" role="listbox" aria-label="Season 17">
              <div role="option" aria-selected="true">Quay</div>
              <div role="option"><a href="/watch/970101">Frost</a></div>
              <div role="option"><a href="/watch/970102">Veil</a><a href="/watch/970103">Play</a></div>
              <div role="option"><a href="/watch/970105">Play Trailer</a><a href="/watch/970106">Play Episode</a></div>
            </section>
            <div data-uia="video-title">Synthetic Meridian Quay</div>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        let result = try await view.callAsyncJavaScript("""
            Object.defineProperties(document.querySelector('video'), {videoWidth:{value:1920},videoHeight:{value:1080}});
            const link = document.querySelector('a');
            const clicks = [];
            document.addEventListener('click', e => { e.preventDefault(); clicks.push(e.target.pathname || 'other'); });
            const send = async (action, selection = '', strictCurrent = false) => {
                \(EpisodeReadout.script)
            };
            const menu = JSON.parse(await send('open'));
            const choice = menu.episodes[1];
            const played = await send('play', menu.episodes[3].id);
            link.href = '/watch/970104';
            const stale = await send('play', choice.id);
            link.href = '/watch/970101';
            link.parentElement.onmousedown = e => e.currentTarget.setAttribute('inert','');
            const interrupted = await send('play', choice.id);
            const inert = link.parentElement.inert;
            document.querySelector('[aria-selected]').removeAttribute('aria-selected');
            const strict = JSON.parse(await send('open', '', true));
            return [choice.enabled, !menu.episodes[2].enabled, !stale, !interrupted, inert,
                    played === 'selected', clicks.join() === '/watch/970106',
                    strict.episodes.length === 4 && !strict.episodes.some(ep => ep.current)].map(Number);
            """, arguments: ["token": "synthetic-episode", "expectedPath": origin],
            in: nil, contentWorld: .defaultClient)
        #expect(result as? [Int] == Array(repeating: 1, count: 8))
    }
}
