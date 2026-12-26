import Foundation
import MediaPlayer
import Playback
import Testing
@testable import Velvet

@MainActor
struct AuditAutomationTests {
    private let current = "/watch/867400103"
    private let following = "/watch/867400104"

    @Test func interruptedCueMustRestartAndCancellationIsLocal() throws {
        let suite = "AuditAutomation.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "skipIntros")
        defaults.set(true, forKey: "skipRecaps")
        var automation = PlaybackAutomation()
        func poll(_ cue: PlayerCue?, _ timestamp: Double) -> PlayerCue? {
            automation.observe(cue, at: timestamp, allowed: true, endsWithEpisode: false, defaults: defaults)
        }
        #expect(poll(.intro, 12) == nil)
        #expect(poll(.intro, 14) == nil)
        automation.suspend()
        #expect(poll(.intro, 15) == nil && automation.prompt?.seconds == 3)
        #expect(poll(.recap, 17) == nil && automation.prompt?.seconds == 3)
        automation.cancel()
        #expect(poll(.recap, 18) == nil && automation.prompt == nil)
        #expect(poll(.intro, 19) == nil)
        #expect(poll(nil, 21) == nil)
        #expect(poll(.intro, 22) == nil && automation.prompt?.seconds == 3)
        #expect(poll(.intro, 23) == nil)
        #expect(poll(.intro, 24) == nil)
        #expect(poll(.intro, 25) == .intro)
    }

    @Test func fourSecondObservationGapRestartsFullCancellationInterval() throws {
        let suite = "AuditAutomationGap.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "skipRecaps")
        var automation = PlaybackAutomation()
        let first = automation.observe(.recap, at: 29, allowed: true, endsWithEpisode: false, defaults: defaults)
        let second = automation.observe(.recap, at: 33, allowed: true, endsWithEpisode: false, defaults: defaults)
        #expect(first == nil && second == nil && automation.prompt?.seconds == 3)
        for time in [34.0, 35.0, 36.0] {
            let result = automation.observe(.recap, at: time, allowed: true, endsWithEpisode: false, defaults: defaults)
            #expect(result == (time == 36 ? PlayerCue.recap : nil))
        }
    }

    @Test func nativePauseSurvivesFailedReadsButAnErrorAloneDoesNotImplyPause() {
        var intent = PlaybackIntent.starting
        intent.observe(state: "Paused", mediaError: false)
        #expect(intent == .starting)
        intent.observe(state: "Playing", mediaError: false)
        intent.observe(state: "Paused", mediaError: true)
        #expect(intent == .playing)
        intent.observe(state: "Paused", mediaError: false)
        intent.observe(state: nil, mediaError: false)
        intent.observe(state: "Buffering", mediaError: false)
        intent.observe(state: "Paused", mediaError: true)
        #expect(intent == .paused)
        intent.observe(state: "Playing", mediaError: false)
        #expect(intent == .playing)
    }

    @Test func failedNavigationNeedsAnActualReconnectOnTheSameDocument() {
        let base = ContinuousClock.now
        var interruption = PlaybackInterruption()
        interruption.sleep(path: current, document: 84, playing: false)
        interruption.wake(now: base)
        #expect(!interruption.canRetryFailedLoad(path: current, document: 84, now: base))
        interruption.lostNetwork(path: current, document: 84, active: false)
        interruption.sleep(path: current, document: 84, playing: false)
        interruption.connected(failedLoadPath: current, document: 84, now: base)
        #expect(!interruption.canRetryFailedLoad(path: current, document: 84, now: base))
        interruption.wake(now: base)
        #expect(!interruption.canRetryFailedLoad(path: following, document: 84, now: base))
        #expect(!interruption.canRetryFailedLoad(path: current, document: 85, now: base))
        #expect(interruption.canRetryFailedLoad(path: current, document: 84, now: base))
        #expect(!interruption.canRetryFailedLoad(path: current, document: 84, now: base + .seconds(30)))
        interruption.cancel()
        #expect(!interruption.canRetryFailedLoad(path: current, document: 84, now: base + .seconds(1)))
    }

    @Test(arguments: ["Playing", "Ended"])
    func offlinePlaybackDisarmsWakeBeforeAnIntentionalPause(_ state: String) {
        let base = ContinuousClock.now
        var interruption = PlaybackInterruption()
        interruption.sleep(path: current, document: 84, playing: true)
        interruption.lostNetwork(path: current, document: 84, active: true)
        interruption.wake(now: base)
        func resume(_ sample: String, online: Bool, after seconds: Int) -> Bool {
            interruption.shouldResume(path: current, document: 84, state: sample, online: online,
                                      allowed: true, now: base + .seconds(seconds))
        }
        #expect(!resume(state, online: false, after: 1))
        #expect(!resume("Paused", online: false, after: 2))
        interruption.connected(now: base + .seconds(3))
        #expect(!resume("Paused", online: true, after: 4))
    }

    @Test func reconnectWhileAsleepRequiresFreshMatchingDocumentAndExpiresAtBoundary() {
        let base = ContinuousClock.now
        var state = PlaybackInterruption()
        state.lostNetwork(path: current, document: 84, active: true)
        state.sleep(path: current, document: 84, playing: true)
        state.connected(now: base)
        func retry(_ seconds: Int) -> Bool {
            state.canRetryNetworkError(path: current, document: 84, state: "Paused", networkError: true,
                                       now: base + .seconds(seconds))
        }
        func resume(_ seconds: Int, _ reading: String?) -> Bool {
            state.shouldResume(path: current, document: 84, state: reading, online: true, allowed: true,
                               now: base + .seconds(seconds))
        }
        #expect(!retry(3))
        state.wake(now: base + .seconds(4))
        #expect(!resume(5, nil))
        #expect(!resume(19, "Paused"))
        #expect(retry(29))
        #expect(!retry(30))
        state.cancel()
        #expect(!resume(31, "Paused"))
    }

    @Test func endTransitionCutoffWithoutDuration() {
        var instant = ContinuousClock.now
        var pauses = 0
        var quits = 0
        let timer = SleepTimer(now: { instant }, quitIfRequested: { quits += 1 })
        timer.onExpire = { pauses += 1 }
        for delay in [29, 30] {
            timer.observe(path: current, state: "Playing", postplay: true)
            timer.endAfterEpisode()
            timer.observe(path: following, state: "Buffering")
            #expect(!timer.permitsAdvance)
            instant += .seconds(delay)
            timer.observe(path: following, state: "Playing")
            #expect(timer.permitsAdvance)
            #expect(pauses == 1 && quits == 0)
        }
    }

    @Test func combinedLockCallbacksAreIndependentOfPausePolicy() throws {
        let suite = "AuditAutomationLock.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "pauseWhenLocked")
        defaults.set(true, forKey: "privateOnLock")
        defaults.set(false, forKey: "preventDisplaySleep")
        let events = SystemEvents(defaults: defaults, workspace: NotificationCenter())
        var calls: [String] = []
        events.onAccessLock = { calls.append("access") }
        events.onPrivacyLock = { calls.append("privacy") }
        events.lock(session: true)
        events.lock(screen: true)
        events.lock(session: false)
        #expect(events.isLocked && calls == ["access", "privacy"])
        events.lock(screen: false)
        defaults.set(false, forKey: "privateOnLock")
        events.lock(screen: true)
        #expect(calls == ["access", "privacy", "access"])
    }

    private final class Output: NowPlayingOutput {
        var seeks: [@MainActor (Double) -> Void] = []
        var commands: [@MainActor (TransportCommand) -> Void] = []
        var seekAvailable: [Bool] = []
        func begin(_ keys: MediaKeyConfiguration, command: @escaping @MainActor (TransportCommand) -> Void,
                   seek: @escaping @MainActor (Double) -> Void) {
            commands.append(command)
            seeks.append(seek)
            seekAvailable.append(keys.canSeek)
        }
        func publish(_ info: [String: Any], state: MPNowPlayingPlaybackState) {}
        func end() {}
    }

    @Test func unavailablePlayerSeekRevokesThePreviousTimelineHandler() throws {
        let suite = "AuditAutomationCapability.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(MediaKeyMode.skip.rawValue, forKey: "nowPlayingKeys")
        let output = Output()
        let media = NowPlaying(output: output, defaults: defaults, loadArtwork: { _ in nil })
        var seeks: [Double] = []
        let seek: @MainActor (Double, Double) -> Void = { seconds, _ in seeks.append(seconds) }
        func report(enabled: Bool) {
            media.update(title: "Cinder Rain", position: 72, duration: 540, rate: 1, state: "Paused",
                         seek: enabled ? seek : nil) { _ in }
        }
        report(enabled: true)
        let stale = try #require(output.seeks.last)
        report(enabled: false)
        output.seeks.last?(211)
        report(enabled: true)
        stale(235)
        output.seeks.last?(263)
        #expect(output.seekAvailable == [true, false, true])
        #expect(seeks == [263])
        media.clear()
    }

    @Test func clearingAndRebindingSameConfigurationInvalidatesBothHandlers() throws {
        let suite = "AuditAutomationRemote.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(MediaKeyMode.track.rawValue, forKey: "nowPlayingKeys")
        let output = Output()
        let media = NowPlaying(output: output, defaults: defaults, loadArtwork: { _ in nil })
        var seeks: [Double] = []
        var commands: [TransportCommand] = []
        func report(_ title: String) {
            media.update(title: title, position: 112, duration: 733, rate: 1, state: "Paused",
                         seek: { seconds, _ in seeks.append(seconds) }) { commands.append($0) }
        }
        report("Cinder Rain")
        let previousSeek = try #require(output.seeks.last)
        let previousCommand = try #require(output.commands.last)
        media.clear()
        report("Pebble Weather")
        previousSeek(712)
        previousCommand(.forward)
        #expect(seeks.isEmpty && commands.isEmpty)
        output.seeks.last?(733)
        output.commands.last?(.backward)
        #expect(seeks == [732] && commands == [.backward])
        media.clear()
    }

    @Test func menuVisibilityTruthTable() {
        for active in [true, false] {
            for playing in [true, false] {
                #expect(!MenuBarVisibility.off.shows(player: active, playing: playing))
                #expect(MenuBarVisibility.player.shows(player: active, playing: playing) == active)
                #expect(MenuBarVisibility.playing.shows(player: active, playing: playing) == (active && playing))
            }
        }
    }
}
