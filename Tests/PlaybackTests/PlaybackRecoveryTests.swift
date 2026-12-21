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
        monitor.sample(26, "Playing", 0)
        monitor.sample(27, "Playing", 1)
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
