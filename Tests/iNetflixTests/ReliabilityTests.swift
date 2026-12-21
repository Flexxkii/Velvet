import Playback
import Testing
@testable import iNetflix

struct ReliabilityTests {
    @Test func frozenPercentageRequiresCurrentContinuousEvidence() {
        let start = ContinuousClock.now
        var recovery = PlaybackRecovery()
        func sample(_ second: Int, percent: Int? = 30, layout: Bool = false) {
            recovery.observe(state: nil, position: nil, startupPending: true, unknownLayout: layout,
                             loadingPercent: percent, now: start + .seconds(second))
        }
        for second in 0...14 { sample(second) }
        #expect(!recovery.shouldOfferRetry)
        sample(15, percent: 31)
        sample(30, percent: 31)
        #expect(!recovery.shouldOfferRetry)
        for second in 31...46 { sample(second) }
        #expect(recovery.frozenStartup && recovery.guidance?.contains("30%") == true)
        sample(47, layout: true)
        #expect(!recovery.frozenStartup)
        for second in 48...64 { sample(second, percent: 100) }
        #expect(!recovery.frozenStartup)
        for second in 65...81 { sample(second) }
        recovery.dismiss()
        sample(82)
        #expect(!recovery.shouldOfferRetry)
    }

    @Test func retryCannotFireImmediatelyAfterSleep() {
        let start = ContinuousClock.now
        var retry = RetryBudget()
        retry.navigate(to: "/watch/1")
        #expect(retry.decide(stalled: true, limit: 1, now: start) == .countdown(5))
        #expect(retry.decide(stalled: true, limit: 1, now: start + .seconds(90)) == .countdown(5))
        #expect(retry.decide(stalled: true, limit: 1, now: start + .seconds(95)) == .reload)
        retry.navigate(to: "/watch/1")
        #expect(retry.decide(stalled: true, limit: 1, now: start + .seconds(125)) == .offer)
    }

    @Test func wakeWaitsForNetworkAndOneFreshPausedSample() {
        let start = ContinuousClock.now
        var state = PlaybackInterruption()
        func resume(_ time: Int, online: Bool = true, allowed: Bool = true, document: Int = 1) -> Bool {
            state.shouldResume(path: "/watch/1", document: document, state: "Paused", online: online,
                               allowed: allowed, now: start + .seconds(time))
        }
        func sleep(_ playing: Bool = true) { state.sleep(path: "/watch/1", document: 1, playing: playing) }
        #expect(!resume(0))
        sleep()
        #expect(!resume(1))
        state.wake(now: start)
        #expect(!resume(2, online: false))
        #expect(resume(3))
        #expect(!resume(4))
        sleep(false)
        state.wake(now: start)
        #expect(!resume(5))
        sleep()
        state.wake(now: start)
        #expect(!resume(6, allowed: false))
        #expect(!resume(7))
        sleep()
        state.wake(now: start)
        #expect(!resume(8, document: 2))
        sleep()
        state.wake(now: start)
        #expect(!resume(16))
    }

    @Test func networkRetryRequiresKnownLossAndNeverOverridesPauseOrProgress() {
        var interruption = PlaybackInterruption()
        let start = ContinuousClock.now
        func retry(_ time: Int, document: Int = 1, state: String = "Paused", failed: Bool = true) -> Bool {
            interruption.canRetryNetworkError(path: "/watch/1", document: document, state: state,
                                              networkError: failed, now: start + .seconds(time))
        }
        func loseNetwork() { interruption.lostNetwork(path: "/watch/1", document: 1, active: true) }
        loseNetwork()
        #expect(!retry(0))
        interruption.connected(now: start)
        #expect(!retry(1, document: 2))
        #expect(retry(2))
        #expect(!retry(3, state: "Playing", failed: false))
        #expect(!retry(4))
        loseNetwork()
        #expect(!retry(5, failed: false))
        interruption.connected(now: start)
        #expect(!retry(6))
        loseNetwork()
        interruption.connected(now: start)
        #expect(!retry(31))
    }

    @Test func oneCountdownForQueueAndEpisodeWithCancellation() {
        let item = SavedTitle(path: "/watch/2", name: "Second")
        let episode = QueuePlayback.Episode(title: "Chapter 2", artwork: nil)
        var queue = QueuePlayback()
        @discardableResult
        func observe(_ time: Double, queueFirst: Bool = true, profile: String? = "A") -> QueuePlayback.Offer? {
            queue.observe(path: "/watch/1", profile: profile, next: item, state: "Playing", remaining: 90,
                          postplay: true, allowed: true, automatic: queueFirst, now: time, episode: episode,
                          advanceEpisodes: true, watchCredits: true, queueSeconds: 1200)
        }
        observe(0)
        #expect(queue.offer?.primary == .queue && queue.offer?.alternate == .episode)
        #expect(queue.offer?.watchCredits == true)
        observe(1, queueFirst: false)
        #expect(queue.offer?.primary == .episode && queue.offer?.alternate == .queue)
        #expect(queue.offer?.countdown == 5)
        for second in 2...5 { #expect(observe(Double(second), queueFirst: false) == nil) }
        #expect(observe(6, queueFirst: false)?.primary == .episode)
        observe(7, profile: nil)
        #expect(queue.offer?.item == nil && queue.offer?.queueSeconds == nil)
        #expect(queue.offer?.primary == .episode && queue.offer?.alternate == nil)
        queue.cancel()
        observe(8)
        #expect(queue.offer == nil)
    }

    @Test @MainActor func sleepWinsAtCreditsWithoutDurationAndOnWake() {
        var instant = ContinuousClock.now
        var pauses = 0
        let timer = SleepTimer(now: { instant }, quitIfRequested: {})
        timer.onExpire = { pauses += 1 }
        timer.observe(path: "/watch/1", state: "Playing", postplay: true)
        timer.endAfterEpisode()
        #expect(!timer.permitsAdvance)
        timer.observe(path: "/watch/2")
        #expect(!timer.permitsAdvance)
        timer.observe(path: "/watch/2", state: "Playing")
        #expect(pauses == 1)
        timer.start(minutes: 15)
        #expect(timer.permitsAdvance)
        instant += .seconds(840)
        #expect(!timer.permitsAdvance)
    }
}
