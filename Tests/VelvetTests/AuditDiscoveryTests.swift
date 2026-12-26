import Foundation
import JavaScriptCore
import Playback
import Testing
import WebKit
@testable import Velvet

@MainActor
struct AuditDiscoveryTests {
    private let title = "Audit Glider · Season 8 · E4 · Coriolis"
    private let route = "/watch/87249105"

    @Test func pauseAfterCompletionKeepsNextEpisodeAfterRelaunch() throws {
        let suite = "AuditDiscovery-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Audit Glider viewer")
        history.record(path: route, title: title, sample: Reading(["state":"Playing","position":"999","duration":"1000"]))
        let next = SavedTitle(path: "/watch/87249106", name: "Audit Glider · Season 8 · E5 · Lift")
        history.rememberSeason(SeasonProgress(name: "Season 8", index: 4, total: 5, next: next), path: route)
        history.record(path: route, title: title, sample: Reading(["state":"Ended"]))
        #expect(history.suggestions == [next] && history.recent == nil)
        history.record(path: route, title: title, sample: Reading(["state":"Paused","position":"1000","duration":"1000"]))
        let reopened = WatchHistory(defaults: defaults)
        reopened.select(profile: "Audit Glider viewer")
        #expect(reopened.suggestions == [next] && reopened.recent == nil)
        #expect(reopened.titles.first?.remaining == "Watched")
        reopened.record(path: route, title: title, sample: Reading(["state":"Playing","position":"30","duration":"1000"]))
        #expect(reopened.suggestions.isEmpty && reopened.recent?.point.position == 30)
    }

    @Test func duplicateWatchPathsDoNotInferSeasonWithoutAnExplicitEpisode() {
        let item = SavedTitle(path: "/title/81230190", name: "Audit Glider")
        let episodes = ["Coriolis", "Lift", "Cloud"].enumerated().map { index, name in
            PreviewInfo.Episode(number: String(index + 4), title: name, summary: "",
                path: index == 2 ? route : "/watch/\(87249105 + index)", artwork: "", length: "", progress: nil)
        }
        let info = PreviewInfo(description: "", year: "", length: "", maturity: "", artwork: "",
            season: "Season 8", watchPath: route, formats: [], canChoose: true, canPlay: true, resume: false, episodes: episodes)
        let request = PreviewRequest(item: item, profile: "Glider", play: true)
        let playback = info.playback(request: request, path: route, episode: nil)
        #expect(playback.season == nil)
        #expect(info.playback(request: request, path: route, episode: episodes[2]).season?.index == 3)
    }

    @Test func homeCacheAndAnchorsStayWithinOneProfile() {
        let state = HomeState()
        let rows = (0..<26).map { DiscoverRow(name: "Flight \($0)", items: [.init(path: route, name: title, artwork: "")]) }
        state.store(rows, profile: "Cloud")
        state.save(CGPoint(x: -1, y: 440), row: "flight", owner: "Cloud")
        state.save(CGPoint(x: CGFloat.nan, y: 30), row: "flight", owner: "Cloud")
        #expect(state.rows(for: "Cloud").count == 24)
        #expect(state.offset("flight", owner: "Cloud") == CGPoint(x: 0, y: 440))
        state.bind("Wind")
        state.save(CGPoint(x: 10, y: 15), row: "flight", owner: "Cloud")
        #expect(state.rows(for: "Cloud").isEmpty && state.rows(for: "Wind").isEmpty)
        #expect(state.offset("flight", owner: "Wind") == nil)
    }

    @Test func mixedRowDropsBadDestinationsAndRejectsCredentialedPosters() throws {
        let rows = DiscoverRow.decode(#"[{"name":"Cloud","items":[{"name":"Wind","path":"/title/8925637","artwork":"https://audit@a.nflximg.net/img"},{"name":"Dust","path":"/watch/7382?tracking=1","artwork":""}]}]"#)
        let cards = try #require(rows.first).items.compactMap(\.item)
        #expect(cards.count == 1 && cards.first?.artwork == nil)
        #expect(RecentTitle.imageURL("https://a.nflximg.net:8443/img") == nil)
        #expect(ArtworkLoader.thumbnail(Data(repeating: 0x61, count: 40)) == nil)
    }

    // A minimal in-memory JS fixture. No WebKit, app UI, account, or network access.
    @Test(arguments: [true, false]) func ignoresTrailerInEitherPosition(trailerFirst: Bool) throws {
        let js = try #require(JSContext())
        let fixture = """
        const location = {origin:'https://www.netflix.com', pathname:'/title/81100234', href:'https://www.netflix.com/title/81100234'};
        class URL { constructor() { this.searchParams = {getAll:()=>[]}; } }
        const expected = location.pathname, action = 'read';
        const getComputedStyle = () => ({visibility:'visible',opacity:'1'});
        const element = (innerText, querySelectorAll=()=>[]) => ({
            innerText, querySelectorAll, isConnected:true, getClientRects:()=>[1],
            getAttribute:()=>null, closest:()=>null, matches:()=>false, contains(other) { return this === other; }
        });
        function link(pathname, label) {
            const a = {...element(label), pathname, origin:location.origin};
            a.closest = s => s === 'a[href]' ? a : null;
            return a;
        }
        const links = [link('/watch/91728201','Play Trailer'),link('/watch/91728202','Play Episode')];
        if (!\(trailerFirst)) links.reverse();
        const ep = element('1\\nCyclone', s=>s.includes('a[href]') ? links : []);
        const modal = element('Audit Meteorology', s=>s.startsWith('.episode-item,') ? [ep] : []);
        const document = {querySelectorAll:s=>s.startsWith('[role=dialog],') ? [modal] : []};
        var extracted = 'not run';
        (async function() {
        \(DiscoveryReadout.preview)
        })().then(raw=>{extracted = JSON.parse(raw).episodes[0].path}, err=>{extracted=String(err)});
        """
        _ = js.evaluateScript(fixture)
        #expect(js.exception == nil)
        let result = js.evaluateScript("extracted")?.toString()
        #expect(result == "/watch/91728202")
    }

    @Test(.timeLimit(.minutes(1))) func previewActionsAndQuickAddRequireOneAvailableTarget() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 650), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com/title/81100235"))
        web.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <div role="dialog">
              <div class="episode-item"><h3>Cloud</h3>
                <a href="/watch/91201">Play Trailer</a>
                <a href="/watch/91202"><button id="real">Play</button></a>
                <a href="/watch/91202?ref=2">Resume</a>
                <span aria-disabled="true"><a href="/watch/91203">Play</a></span>
              </div>
              <div class="episode-item"><h3>Wind</h3>
                <a href="/watch/91204">Play</a><a href="/watch/91205">Resume</a>
              </div>
              <div class="episode-item"><h3>Rain</h3>
                <button>Play Trailer</button><button id="episode">Play Episode</button>
              </div>
              <div class="episode-item"><h3>Sun</h3>
                <button>Play</button><button>Play Episode</button>
              </div>
              <div class="episode-item"><h3>Fog</h3>
                <button disabled>Play</button><a href="/watch/91206" hidden>Resume</a>
              </div>
            </div>
            <div class="title-card"><a href="/watch/91207">Clip</a><a href="/watch/91208">Sky</a></div>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while web.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!web.isLoading && web.url == base)
        _ = try await web.evaluateJavaScript("""
            window.picks = [];
            document.addEventListener('click', event => {
                event.preventDefault();
                picks.push(event.target.pathname || event.target.id);
            }, true);
            """, in: nil, contentWorld: .defaultClient)
        func preview(_ action: String, _ number: String = "", _ name: String = "") async throws -> String? {
            try await web.callAsyncJavaScript(DiscoveryReadout.preview, arguments: [
                "expected":base.path, "action":action, "number":number, "selection":name, "season":""
            ], in: nil, contentWorld: .defaultClient) as? String
        }
        let json = try #require(try await preview("read"))
        let info = try JSONDecoder().decode(PreviewInfo.self, from: Data(json.utf8))
        #expect(info.episodes.map(\.path) == ["/watch/91202", "", "", "", ""])
        #expect(info.episodes.map(\.available) == [true, false, true, false, false])
        let series = SavedTitle(path: base.path, name: "Weather")
        #expect(info.progress(at: 0, for: series, playing: "/watch/91202").next == nil)
        #expect(try await preview("episode", "1", "Cloud") == "selected")
        #expect(try await preview("episode", "2", "Wind") == nil)
        #expect(try await preview("episode", "3", "Rain") == "selected")
        #expect(try await preview("episode", "4", "Sun") == nil)
        #expect(try await preview("episode", "5", "Fog") == nil)
        let clicks = try await web.evaluateJavaScript("picks", in: nil, contentWorld: .defaultClient) as? [String]
        #expect(clicks == ["/watch/91202", "episode"])
        let cards = try await web.callAsyncJavaScript(CardReadout.visible, arguments: [:], in: nil,
                                                      contentWorld: .defaultClient) as? [[String:String]]
        #expect(cards?.compactMap { $0["path"] } == ["/watch/91202", "/watch/91208"])
    }

    @Test func changedSeasonRequiresNewRowsAndProgressUsesWatchPath() throws {
        func listing(_ season: String, _ paths: [String]) -> PreviewInfo {
            PreviewInfo(description: "", year: "", length: "", maturity: "", artwork: "",
                        season: season, watchPath: route, formats: [], canChoose: true, canPlay: true, resume: false,
                        episodes: paths.map { .init(number: "4", title: "Coriolis", summary: "", path: $0,
                                                    artwork: "", length: "", progress: nil) })
        }
        let old = listing("Season 8", [route])
        let fresh = listing("Season 9", ["/watch/9827", "/watch/9828"])
        for stale in [old, listing("Season 9", []), listing("Season 9", [route]),
                      listing("Season 9", ["/watch/9827", route]), listing("Season 9", [""])] {
            #expect(!stale.refreshed(after: old, choosing: "Season 9"))
        }
        #expect(fresh.refreshed(after: old, choosing: "Season 9"))
        let ambiguous = listing("Season 9", ["", ""])
        #expect(ambiguous.selectedEpisode(ambiguous.episodes[0].id) == nil)
        let point = try #require(ResumePoint(path: "/watch/9828", position: 72, duration: 144))
        let titles = [RecentTitle(name: title, point: point)]
        let item = SavedTitle(path: "/title/81230190", name: "Audit Glider")
        #expect(fresh.watchedFraction(fresh.episodes[0], for: item, titles: titles) == nil)
        #expect(fresh.watchedFraction(fresh.episodes[1], for: item, titles: titles) == 0.5)
    }
}
