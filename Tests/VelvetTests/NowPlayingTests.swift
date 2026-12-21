import AppKit
import MediaPlayer
import Testing
@testable import Velvet

@MainActor
struct NowPlayingTests {
    // Keep unit tests independent of the Mac's live Now Playing session.
    private final class Output: NowPlayingOutput {
        var commands: [@MainActor (TransportCommand) -> Void] = []
        var seeks: [@MainActor (Double) -> Void] = []
        var configurations: [MediaKeyConfiguration] = []
        var states: [MPNowPlayingPlaybackState] = []
        var info: [String: Any] = [:]
        var stops = 0

        func begin(_ keys: MediaKeyConfiguration, command: @escaping @MainActor (TransportCommand) -> Void,
                   seek: @escaping @MainActor (Double) -> Void) {
            configurations.append(keys)
            commands.append(command)
            seeks.append(seek)
        }

        func publish(_ info: [String: Any], state: MPNowPlayingPlaybackState) {
            self.info = info
            states.append(state)
        }

        func end() { stops += 1 }
    }

    @Test func mediaKeysReconfigureWithoutRestartingTheTimeline() throws {
        let suite = "MediaKeys-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let output = Output()
        let player = NowPlaying(output: output, defaults: defaults)
        var commands: [TransportCommand] = []
        var seeks: [Double] = []
        func report() {
            player.update(title: "Movie", position: 15, duration: 500, rate: 1, state: "Paused",
                          seek: { seconds, _ in seeks.append(seconds) }) { commands.append($0) }
        }
        report()
        #expect(output.configurations.last?.mode == .playPause)
        output.commands.last?(.play)
        output.commands.last?(.forward)
        output.seeks.last?(20)
        #expect(commands == [.play] && seeks.isEmpty)

        defaults.set(5, forKey: "skipBackward")
        defaults.set(30, forKey: "skipForward")
        defaults.set(MediaKeyMode.skip.rawValue, forKey: "nowPlayingKeys")
        report()
        let skip = try #require(output.configurations.last)
        #expect(skip.mode == .skip && skip.backward == 5 && skip.forward == 30 && skip.canSeek)
        let skipAction = try #require(output.commands.last)
        let seekAction = try #require(output.seeks.last)
        skipAction(.backward)
        for value in [Double.nan, .infinity, -1, 200, 500, 501] { seekAction(value) }
        #expect(commands == [.play, .backward] && seeks == [200, 499])

        defaults.set(MediaKeyMode.track.rawValue, forKey: "nowPlayingKeys")
        report()
        #expect(output.configurations.last?.mode == .track)
        output.commands.last?(.forward)
        defaults.set(MediaKeyMode.off.rawValue, forKey: "nowPlayingKeys")
        report()
        skipAction(.toggle)
        seekAction(122)
        output.commands.last?(.play)
        #expect(commands == [.play, .backward, .forward] && seeks == [200, 499])
        #expect(output.states == [.paused])
    }

    @Test func seriesAndArtworkUseOnlyTheSelectedTitle() async throws {
        let suite = "Artwork-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let output = Output()
        let valid = try #require(URL(string: "https://art.nflximg.net/poster.png"))
        let poster = try #require(CGContext(data: nil, width: 1024, height: 512, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: poster).representation(using: .png, properties: [:]))
        #expect(ArtworkLoader.thumbnail(png + Data(count: 2 * 1024 * 1024)) == nil)
        let player = NowPlaying(output: output, defaults: defaults) { url in
            #expect(url == valid)
            return ArtworkLoader.thumbnail(png)
        }
        func report(_ image: URL?) {
            player.update(title: "Sea · Chapter 1 · High Tide", position: 12, duration: 240,
                          rate: 1, state: "Paused", artwork: image) { _ in }
        }
        report(URL(string: "https://art.nflximg.net/poster.png?token=private"))
        report(URL(string: "https://art.nflximg.net.example.org/poster.png"))
        #expect(output.info[MPMediaItemPropertyTitle] as? String == "Chapter 1 · High Tide")
        #expect(output.info[MPMediaItemPropertyArtist] as? String == "Sea")
        #expect(output.info[MPMediaItemPropertyAlbumTitle] as? String == "Sea")
        #expect(output.info[MPMediaItemPropertyArtwork] == nil)
        report(valid)
        let deadline = ContinuousClock.now + .seconds(3)
        while output.info[MPMediaItemPropertyArtwork] == nil && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let image = try #require(output.info[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        #expect(image.bounds.size == CGSize(width: 512, height: 256))
        #expect(output.info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 12)
        report(valid)
        #expect(output.states.count == 3)
        defaults.set(false, forKey: "nowPlayingArtwork")
        report(valid)
        #expect(output.info[MPMediaItemPropertyArtwork] == nil)
        player.update(title: "Movie", position: 1, duration: 500, rate: 1, state: "Playing") { _ in }
        #expect(output.info[MPMediaItemPropertyArtist] == nil && output.info[MPMediaItemPropertyAlbumTitle] == nil)
    }

    @Test func artworkSessionIsEphemeralAndRejectsRedirects() async throws {
        let session = ArtworkLoader.makeSession()
        defer { session.invalidateAndCancel() }
        let config = session.configuration
        #expect(config.urlCache == nil && config.urlCredentialStorage == nil)
        #expect(!config.httpShouldSetCookies && config.httpCookieStorage == nil)
        let delegate = try #require(session.delegate as? PosterRequest)
        let url = try #require(URL(string: "https://art.nflximg.net/poster.png"))
        let other = try #require(URL(string: "https://example.org/poster.png"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil,
                                                    headerFields: ["Location": other.absoluteString]))
        let task = session.dataTask(with: url)
        defer { task.cancel() }
        let request = await delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                newRequest: URLRequest(url: other))
        #expect(request == nil)
    }

    @Test func clearingRejectsPendingArtwork() async throws {
        let output = Output()
        let player = NowPlaying(output: output) { _ in
            Issue.record("A cancelled artwork request reached the loader")
            return nil
        }
        let artwork = try #require(URL(string: "https://art.nflximg.net/poster.png"))
        player.update(title: "One", position: 0, duration: nil, rate: 1, state: "Playing", artwork: artwork) { _ in }
        player.clear()
        await Task.yield()
        #expect(output.stops == 1 && output.states.count == 1)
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
