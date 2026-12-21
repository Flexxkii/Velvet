import Testing
@testable import Velvet

@MainActor
struct SleepTimerTests {
    private let episode = "/watch/1"
    private let next = "/watch/2"

    @Test(arguments: [15, 30, 45, 60, 90])
    func countdownExpiresOnlyOnce(minutes: Int) {
        var instant = ContinuousClock.now
        var actions: [String] = []
        let timer = SleepTimer(now: { instant }, quitIfRequested: { actions.append("quit check") })
        timer.onExpire = { actions.append("pause") }
        timer.observe(path: episode, state: "Playing")
        timer.start(minutes: minutes)
        #expect(timer.remainingMinutes == minutes)
        instant += .seconds(minutes * 60 - 1)
        timer.observe(path: next, state: "Playing")
        #expect(actions.isEmpty)
        instant += .seconds(1)
        timer.observe(path: next, state: "Playing")
        timer.observe(path: next, state: "Playing")
        #expect(timer.remainingMinutes == nil)
        #expect(actions == ["pause", "quit check"])
    }

    @Test func extensionsKeepPartialMinutesAndMoveTheAutoplayCutoff() {
        var instant = ContinuousClock.now
        var pauses = 0
        let timer = SleepTimer(now: { instant }, quitIfRequested: {})
        timer.onExpire = { pauses += 1 }
        timer.observe(path: episode, state: "Playing")
        timer.start(minutes: 15)
        instant += .seconds(15 * 60 - 20)
        #expect(timer.canExtend && !timer.permitsAdvance)
        timer.addFifteenMinutes()
        #expect(timer.remainingMinutes == 16 && timer.permitsAdvance)
        timer.addFifteenMinutes()
        #expect(timer.remainingMinutes == 31)
        instant += .seconds(20)
        timer.observe(path: next, state: "Playing")
        #expect(pauses == 0)
        instant += .seconds(30 * 60 - 1)
        timer.observe(path: next, state: "Playing")
        #expect(!timer.permitsAdvance && pauses == 0)
        instant += .seconds(1)
        timer.observe(path: next, state: "Playing")
        #expect(pauses == 1 && !timer.canExtend)
    }

    @Test func extensionIgnoresEpisodeCancelledAndExpiredTimers() {
        var instant = ContinuousClock.now
        var pauses = 0
        let timer = SleepTimer(now: { instant }, quitIfRequested: {})
        timer.onExpire = { pauses += 1 }
        timer.observe(path: episode, state: "Playing", position: 100, duration: 200)
        timer.endAfterEpisode()
        #expect(!timer.canExtend)
        timer.addFifteenMinutes()
        #expect(timer.endsWithEpisode && timer.remainingMinutes == 2)
        timer.start(minutes: 15)
        timer.cancel()
        timer.addFifteenMinutes()
        #expect(!timer.canExtend && timer.remainingMinutes == nil)
        timer.start(minutes: 15)
        instant += .seconds(15 * 60)
        #expect(!timer.canExtend)
        timer.addFifteenMinutes()
        timer.observe(path: episode)
        #expect(pauses == 1 && timer.remainingMinutes == nil)
    }

    @Test func cancelAndReplacementDisarmEarlierDeadlines() {
        var instant = ContinuousClock.now
        var actions = 0
        let timer = SleepTimer(now: { instant }, quitIfRequested: { actions += 1 })
        timer.onExpire = { actions += 1 }
        timer.start(minutes: 15)
        #expect(timer.remainingMinutes == nil)
        timer.observe(path: episode)
        timer.start(minutes: 15)
        timer.start(minutes: 30)
        instant += .seconds(901)
        timer.observe(path: episode)
        #expect(timer.remainingMinutes != nil)
        timer.endAfterEpisode()
        #expect(timer.remainingMinutes == nil)
        #expect(timer.endsWithEpisode)
        timer.cancel()
        instant += .seconds(901)
        timer.observe(path: episode, state: "Ended")
        #expect(!timer.endsWithEpisode)
        #expect(actions == 0)
    }

    @Test func endedPausesOnceThenCatchesAutoplayWithoutAnotherQuit() {
        var pauses = 0
        var checks = 0
        let timer = SleepTimer(quitIfRequested: { checks += 1 })
        timer.onExpire = { pauses += 1 }
        timer.observe(path: episode, state: "Playing")
        timer.endAfterEpisode()
        timer.observe(path: episode, state: "Ended")
        timer.observe(path: episode, state: "Ended")
        #expect(!timer.canStart)
        #expect(!timer.endsWithEpisode)
        #expect(pauses == 1)
        timer.observe(path: next)
        timer.observe(path: next, state: "Buffering")
        timer.observe(path: next, state: "Playing")
        timer.observe(path: next, state: "Playing")
        #expect(pauses == 2)
        #expect(checks == 1)
    }

    @Test func creditsTransitionWaitsForPlaybackAndNeverQuitsOnNavigation() {
        var pauses = 0
        var checks = 0
        let timer = SleepTimer(quitIfRequested: { checks += 1 })
        timer.onExpire = { pauses += 1 }
        timer.observe(path: episode, state: "Playing", position: 1_715, duration: 1_800)
        timer.endAfterEpisode()
        #expect(timer.remainingMinutes == 2)
        timer.observe(path: episode, state: "Playing", position: 1_750, duration: 1_800)
        #expect(timer.remainingMinutes == 1)
        timer.observe(path: episode)
        timer.observe(path: next)
        timer.observe(path: next, state: "Buffering")
        #expect(pauses == 0)
        timer.observe(path: next, state: "Playing")
        timer.observe(path: next, state: "Playing")
        #expect(pauses == 1)
        #expect(checks == 0)
    }

    @Test func leavingEpisodeOrSkippingEarlyNeverFires() {
        var actions = 0
        let timer = SleepTimer(quitIfRequested: { actions += 1 })
        timer.onExpire = { actions += 1 }
        timer.observe(path: episode, state: "Playing", position: 400, duration: 1_800)
        timer.endAfterEpisode()
        timer.observe(path: next, state: "Playing", position: 1_715, duration: 1_800)
        #expect(!timer.endsWithEpisode)
        timer.endAfterEpisode()
        timer.observe(path: nil)
        timer.observe(path: episode, state: "Playing")
        timer.observe(path: episode, state: "Ended")
        #expect(actions == 0)
    }

    @Test func staleAutoplayDoesNotInterruptLaterPlayback() {
        var instant = ContinuousClock.now
        var pauses = 0
        let timer = SleepTimer(now: { instant }, quitIfRequested: {})
        timer.onExpire = { pauses += 1 }
        timer.observe(path: episode, state: "Playing")
        timer.endAfterEpisode()
        timer.observe(path: episode, state: "Ended")
        instant += .seconds(60)
        timer.observe(path: next, state: "Playing")
        #expect(pauses == 1)
    }

    @Test func navigatingAgainDuringAutoplayCancelsThePendingPause() {
        var actions = 0
        let timer = SleepTimer(quitIfRequested: { actions += 1 })
        timer.onExpire = { actions += 1 }
        timer.observe(path: episode, state: "Playing", position: 1_715, duration: 1_800)
        timer.endAfterEpisode()
        timer.observe(path: next, state: "Buffering")
        timer.observe(path: "/watch/3", state: "Playing")
        #expect(actions == 0)
    }
}
