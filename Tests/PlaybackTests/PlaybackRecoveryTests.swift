import Playback
import Testing

struct PlaybackRecoveryTests {
    private struct Monitor {
        let start = ContinuousClock.now
        var recovery = PlaybackRecovery()

        mutating func sample(_ seconds: Int, _ state: String?, _ position: Double? = nil,
                             pending: Bool = false, expectRetry: Bool = false) {
            recovery.observe(state: state, position: position, startupPending: pending,
                             now: start + .seconds(seconds))
            #expect(recovery.shouldOfferRetry == expectRetry, "At \(seconds)s")
        }
    }

    @Test func startupIncludesPausedVideoWithoutControls() {
        var monitor = Monitor()
        monitor.sample(0, nil, pending: true)
        monitor.sample(24, "Paused", 0, pending: true)
        monitor.sample(25, "Paused", 0, pending: true, expectRetry: true)
        #expect(monitor.recovery.shouldOfferPlay)
        #expect(!monitor.recovery.permitsAutomaticRetry)
        monitor.sample(26, "Playing", 0)
        #expect(!monitor.recovery.shouldOfferPlay)
        monitor.sample(27, "Playing", 1)
    }

    @Test func pausedAtZeroWithControlsOffersPlayOnceUntilDismissed() {
        var monitor = Monitor()
        monitor.sample(0, "Paused", 0)
        monitor.sample(25, "Paused", 0, expectRetry: true)
        #expect(monitor.recovery.shouldOfferPlay)
        monitor.recovery.dismiss()
        monitor.sample(60, "Paused", 0)
        #expect(!monitor.recovery.shouldOfferPlay)
    }

    @Test func missingVideoAndUnfamiliarControlsRequireManualAction() {
        let start = ContinuousClock.now
        var recovery = PlaybackRecovery()
        for second in [0, 25] {
            recovery.observe(state: nil, position: nil, startupPending: false,
                             emptyPlayer: true, now: start + .seconds(second))
        }
        #expect(recovery.shouldOfferRetry && !recovery.shouldOfferPlay)
        #expect(!recovery.permitsAutomaticRetry)
        for second in [26, 51] {
            recovery.observe(state: nil, position: nil, startupPending: true, unknownLayout: true,
                             emptyPlayer: true, now: start + .seconds(second))
        }
        #expect(recovery.guidance?.contains("layout") == true)
        #expect(!recovery.permitsAutomaticRetry)
        recovery.observe(state: "Playing", position: 100, startupPending: false, now: start + .seconds(52))
        #expect(recovery.guidance == nil)
        recovery.observe(state: "Buffering", position: 100, startupPending: false, now: start + .seconds(70))
        #expect(recovery.shouldOfferRetry && recovery.permitsAutomaticRetry)
        recovery.observe(state: "Ended", position: 105, startupPending: false, now: start + .seconds(71))
        for second in [72, 120] {
            recovery.observe(state: nil, position: nil, startupPending: true, unknownLayout: true,
                             emptyPlayer: true, now: start + .seconds(second))
        }
        #expect(!recovery.shouldOfferRetry)
    }

    @Test func startupRequiresUninterruptedWaiting() {
        var monitor = Monitor()
        monitor.sample(0, nil, pending: true)
        monitor.sample(20, nil)
        monitor.sample(50, nil, pending: true)
        monitor.sample(75, nil, pending: true, expectRetry: true)
        monitor.sample(76, nil)
    }

    @Test(arguments: ["Paused", "Playing", "Ended"])
    func hiddenControlsDoNotRestartStartup(_ state: String) {
        var monitor = Monitor()
        monitor.sample(0, state, 100)
        monitor.sample(1, "Paused", 100, pending: true)
        monitor.sample(90, "Paused", 100, pending: true)
        monitor.sample(120, nil, pending: true)
    }

    @Test func onlySustainedLackOfProgressTriggersRetry() {
        var monitor = Monitor()
        monitor.sample(0, "Playing", 10)
        monitor.sample(17, "Buffering", 10)
        monitor.sample(18, "Playing", 10, expectRetry: true)
        monitor.sample(19, "Playing", 10.1)
        monitor.sample(36, "Buffering", 10.1)
        monitor.sample(37, "Buffering", 2)
        monitor.sample(55, "Buffering", 2, expectRetry: true)
        monitor.sample(56, "Paused", 2)
        monitor.sample(90, "Playing", 2)
        monitor.sample(108, "Ended", 2)
    }

    @Test func invalidMeasurementsCannotEstablishAStall() {
        var monitor = Monitor()
        monitor.sample(0, "Playing", 100)
        monitor.sample(18, "Playing", nil)
        monitor.sample(36, "Playing", .nan)
        monitor.sample(54, "Buffering", .infinity)
        monitor.sample(72, "Buffering", -1)
        monitor.sample(90, "Playing", 100)
    }

    @Test func dismissalPersistsUntilPlaybackAdvances() {
        var monitor = Monitor()
        monitor.sample(0, "Playing", 5)
        monitor.sample(18, "Playing", 5, expectRetry: true)
        monitor.recovery.dismiss()
        #expect(!monitor.recovery.shouldOfferRetry)
        monitor.sample(60, "Buffering", 5)
        monitor.sample(61, "Paused", 5)
        monitor.sample(62, "Playing", 4)
        monitor.sample(80, "Playing", 4)
        monitor.sample(81, "Playing", 5)
        monitor.sample(99, "Playing", 5, expectRetry: true)
    }
}

struct AutomaticRetryTests {
    @Test func limitsAttemptsAcrossReloadsButResetsForNewTitle() {
        let start = ContinuousClock.now
        var policy = RetryBudget()
        policy.navigate(to: "/watch/1")
        #expect(policy.decide(stalled: true, limit: 0, now: start) == .offer)
        #expect(policy.decide(stalled: true, limit: 1, now: start) == .countdown(5))
        #expect(policy.decide(stalled: true, limit: 1, now: start + .seconds(4)) == .countdown(1))
        #expect(policy.decide(stalled: true, limit: 1, now: start + .seconds(5)) == .reload)
        policy.navigate(to: "/watch/1")
        #expect(policy.decide(stalled: true, limit: 1, now: start + .seconds(50)) == .offer)
        policy.navigate(to: "/watch/2")
        #expect(policy.attempts == 0)
        #expect(policy.decide(stalled: true, limit: 1, now: start + .seconds(60)) == .countdown(5))
    }

    @Test func cancelWhenStateChangesAndClampLimit() {
        let start = ContinuousClock.now
        var policy = RetryBudget()
        policy.navigate(to: "/watch/1")
        #expect(policy.decide(stalled: true, limit: 2, now: start) == .countdown(5))
        #expect(policy.decide(stalled: false, limit: 2, now: start + .seconds(3)) == .none)
        for index in 1...3 {
            let time = start + .seconds(10 * index)
            #expect(policy.decide(stalled: true, limit: 100, now: time) == .countdown(5))
            #expect(policy.decide(stalled: true, limit: 100, now: time + .seconds(5)) == .reload)
        }
        #expect(policy.decide(stalled: true, limit: 100, now: start + .seconds(40)) == .offer)
    }
}
