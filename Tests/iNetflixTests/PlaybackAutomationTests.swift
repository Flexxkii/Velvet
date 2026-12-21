import Foundation
import Playback
import Testing
@testable import iNetflix

struct PlaybackAutomationTests {
    @Test(arguments: PlayerCue.allCases)
    func optInCountdownHonorsCancellationAndSleep(_ cue: PlayerCue) throws {
        let suite = "AutomationTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var state = PlaybackAutomation()
        func poll(_ time: Double, allowed: Bool = true, sleep: Bool = false) -> PlayerCue? {
            state.observe(cue, at: time, allowed: allowed, endsWithEpisode: sleep, defaults: defaults)
        }
        #expect(poll(0) == nil && state.prompt == nil)
        defaults.set(true, forKey: cue.setting)
        #expect(poll(1, sleep: true) == nil)
        #expect((state.prompt == nil) == (cue == .next))
        #expect(poll(2, allowed: false) == nil && state.prompt == nil)
        #expect(poll(3) == nil && state.prompt?.seconds == 3)
        #expect(poll(4) == nil && state.prompt?.seconds == 2)
        state.cancel()
        #expect(poll(8) == nil && state.prompt == nil)
        state = PlaybackAutomation()
        #expect(poll(9) == nil)
        #expect(poll(29) == nil && state.prompt?.seconds == 3)
        #expect(poll(31) == nil && state.prompt?.seconds == 1)
        #expect(poll(32) == cue && state.prompt == nil)
        #expect(poll(33) == nil && state.prompt == nil)
    }
}
