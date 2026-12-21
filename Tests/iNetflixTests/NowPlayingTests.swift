import MediaPlayer
import Testing
@testable import iNetflix

@MainActor
struct NowPlayingTests {
    // Keep unit tests independent of the Mac's live Now Playing session.
    private final class Output: NowPlayingOutput {
        var commands: [@MainActor (TransportCommand) -> Void] = []
        var states: [MPNowPlayingPlaybackState] = []
        var info: [String: Any] = [:]
        var stops = 0

        func begin(_ command: @escaping @MainActor (TransportCommand) -> Void) {
            commands.append(command)
        }

        func publish(_ info: [String: Any], state: MPNowPlayingPlaybackState) {
            self.info = info
            states.append(state)
        }

        func end() { stops += 1 }
    }

    @Test func publishesVideoAndFreezesClockWhileBufferingOrPaused() {
        let output = Output()
        let player = NowPlaying(output: output)
        func report(_ state: String, _ seconds: Double) {
            player.update(title: "Our Planet", position: seconds, duration: 500, rate: 1.5, state: state) { _ in }
        }
        report("Playing", 12)
        #expect(output.info[MPMediaItemPropertyTitle] as? String == "Our Planet")
        #expect(output.info[MPNowPlayingInfoPropertyMediaType] as? UInt == MPNowPlayingInfoMediaType.video.rawValue)
        #expect(output.info[MPMediaItemPropertyPlaybackDuration] as? Double == 500)
        #expect(output.info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1.5)
        report("Playing", 90)
        #expect(output.info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 90)
        report("Buffering", 90)
        #expect(output.info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 0)
        report("Paused", 90)
        report("Paused", 90)
        #expect(output.info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 0)
        #expect(output.states == [.playing, .playing, .playing, .paused])
        report("Paused", 600)
        #expect(output.info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 500)
        #expect(output.commands.count == 1)
    }

    @Test func omitsUnavailableTiming() {
        let output = Output()
        let player = NowPlaying(output: output)
        player.update(title: "Live", position: .nan, duration: .infinity, rate: nil, state: "Playing") { _ in }
        #expect(output.info[MPMediaItemPropertyPlaybackDuration] == nil)
        #expect(output.info[MPNowPlayingInfoPropertyElapsedPlaybackTime] == nil)
        #expect(output.info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1)
    }

    @Test func ignoresCommandsFromAnEarlierSession() throws {
        let output = Output()
        let player = NowPlaying(output: output)
        var received: [TransportCommand] = []
        player.clear()
        #expect(output.stops == 0)
        player.update(title: "One", position: 0, duration: nil, rate: 1, state: "Paused") { _ in
            Issue.record("Used a superseded command handler")
        }
        let original = try #require(output.commands.first)
        func report(_ title: String, _ state: String) {
            player.update(title: title, position: 0, duration: nil, rate: 1, state: state) { received.append($0) }
        }
        report("One", "Paused")
        original(.play)
        report("One", "Ended")
        player.clear()
        original(.toggle)
        #expect(output.stops == 1)
        report("Two", "Playing")
        original(.pause)
        #expect(output.commands.count == 2)
        output.commands.last?(.toggle)
        #expect(received == [.play, .toggle])
    }
}
