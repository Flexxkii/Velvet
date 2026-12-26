import Foundation
import Testing
@testable import Velvet
import Playback

@MainActor
struct AuditSessionTests {
    @Test func dismissalDisarmsOnlyThePendingRetry() {
        let session = PlaybackSession()
        let start = ContinuousClock.now
        session.budget.navigate(to: "/watch/989807081")
        let charged = session.budget.charge(limit: 2)
        #expect(charged)
        let decision = session.budget.decide(stalled: true, limit: 2, now: start)
        #expect(decision == .countdown(5))
        session.dismissRetry()
        let fresh = session.budget.decide(stalled: true, limit: 2, now: start + .seconds(5))
        #expect(fresh == .countdown(5))
        #expect(session.budget.attempts == 1)
        #expect(session.budget.path == "/watch/989807081")
        #expect(!session.shouldOfferPlay)
        #expect(session.retryMessage == nil)
    }

    enum Handoff: CaseIterable, Sendable { case direct, confirmed, unconfirmed, missing, privateViewing }

    @Test(arguments: Handoff.allCases)
    func onlyTheVerifiedQueueItemIsConsumed(_ outcome: Handoff) throws {
        let suite = "AuditSessionHandoff." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Harbor Viewer")
        let profile = try #require(history.profileKey)
        let direct = SavedTitle(path: "/watch/989807083", name: "Harbor Watch")
        let series = SavedTitle(path: "/title/989807084", name: "Lighthouse")
        history.enqueue(direct, at: .last)
        history.enqueue(series, at: .last)
        let browser = Browser()
        let session = PlaybackSession()
        let confirmed = CataloguePlayback(id: series.id, profile: profile, path: direct.path, season: nil)
        func poll() { session.consumePlayback(path: direct.path, browser: browser, recent: history) }
        if outcome != .direct {
            browser.sheet = .title
            browser.previewRequest = PreviewRequest(item: series, profile: profile, play: true)
            poll()
            #expect(history.personal.queue == [direct, series])
            if outcome != .missing {
                var selection = confirmed
                selection.confirmed = outcome != .unconfirmed
                browser.cataloguePlayback = selection
            }
            if outcome == .privateViewing { history.setPrivate(true) }
            browser.sheet = nil
            browser.previewRequest = nil
        }
        poll()
        history.setPrivate(false)
        poll()
        // A late second handoff cannot remove another item from this playback.
        browser.cataloguePlayback = confirmed
        poll()
        let expected = switch outcome {
        case .direct: [series]
        case .confirmed: [direct]
        case .unconfirmed, .missing, .privateViewing: [direct, series]
        }
        #expect(history.personal.queue == expected)
        #expect(browser.cataloguePlayback == nil)
    }

    @Test func explicitSamePlayerResumeConsumesOnlyTheNewlySelectedQueueEntry() throws {
        let suite = "AuditSessionResume." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Beacon Viewer")
        let profile = try #require(history.profileKey)
        let item = SavedTitle(path: "/watch/989807085", name: "Beacon")
        let browser = Browser()
        let session = PlaybackSession()
        func poll() { session.consumePlayback(path: item.path, browser: browser, recent: history) }

        history.enqueue(item, at: .last)
        poll()
        #expect(history.personal.queue.isEmpty)
        history.enqueue(item, at: .last)
        poll()
        #expect(history.personal.queue == [item])
        browser.episodeSelection = EpisodeSelection(id: item.id, path: item.path,
                                                   profile: profile, document: browser.document)
        poll()
        #expect(history.personal.queue.isEmpty && browser.episodeSelection == nil)
        history.enqueue(item, at: .last)
        poll()
        poll()
        #expect(history.personal.queue == [item])
    }

    @Test func hungReadNotifiesOnceAndDiscardsLateReply() async {
        var callback: (@MainActor ([String: String]?) -> Void)?
        var timeouts = 0
        let stale = await PlaybackSession.readPlayer(timeout: .milliseconds(5), start: {
            callback = $0
        }, onTimeout: {
            timeouts += 1
            callback?(["state": "Playing"])
        })
        #expect(stale == nil && timeouts == 1)
        let fresh = await PlaybackSession.readPlayer(start: { $0(["state": "Paused"]) },
                                                     onTimeout: { Issue.record("Fresh read timed out") })
        #expect(fresh?["state"] == "Paused")
    }

    @Test func cancellationReleasesAnUnansweredRead() async {
        let task = Task { @MainActor in
            await PlaybackSession.readPlayer(start: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }, onTimeout: { Issue.record("Cancelled monitor timed out") })
        }
        let result = await task.value
        #expect(result == nil)
    }

    // Only the nil-path branch runs. Browser.webView is lazy, media is unpublished,
    // the profile is unbound, and neither session.start nor timer.start is called.
    @Test(arguments: [false, true], [false, true])
    func leavingPlayerResetsEpisodeAndBudgetOnlyForCurrentMonitor(cancelled: Bool, stale: Bool) async throws {
        let suite = "AuditSessionTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try #require(defaults.string(forKey: "viewerSettings.active.v1") == nil)
        try #require(!defaults.bool(forKey: "resumeAtLaunch"))
        try #require(defaults.data(forKey: "recentTitles.v1") == nil)
        let recent = WatchHistory(defaults: defaults)
        let controls = WindowControls(defaults: defaults)
        let browser = Browser()
        let session = PlaybackSession()
        let timer = SleepTimer(quitIfRequested: { Issue.record("Unexpected quit") })
        timer.onExpire = { Issue.record("Unexpected expiry") }
        let current = "/watch/989807082"
        session.budget.navigate(to: current)
        let charged = session.budget.charge(limit: 1)
        try #require(charged)
        timer.observe(path: current, state: "Playing", position: 100, duration: 700)
        timer.endAfterEpisode()
        try #require(timer.endsWithEpisode && timer.remainingMinutes == 10)
        let request = PlaybackSession.Monitor(path: nil, document: stale ? 209 : browser.document, failed: false,
                                             details: false, nowPlaying: false, remember: false, seekRevision: 0)
        let task = Task { @MainActor in
            if cancelled { withUnsafeCurrentTask { $0?.cancel() } }
            #expect(Task.isCancelled == cancelled)
            await session.monitor(request, browser: browser, controls: controls, recent: recent, timer: timer)
        }
        await task.value
        let retained = cancelled || stale
        #expect(session.budget.path == (retained ? current : nil))
        #expect(session.budget.attempts == (retained ? 1 : 0))
        #expect(timer.endsWithEpisode == retained)
        #expect(timer.canStart == retained)
        #expect(session.system.displayActivity == nil)
        #expect(session.lastPlayerResponse == nil)
        #expect(recent.titles.isEmpty)
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
    }
}
