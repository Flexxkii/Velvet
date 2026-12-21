import Playback
import Testing
import WebKit

@MainActor
struct PlayerReadoutTests {
    // An in-memory page with no network resources or persistent data.
    private func read(_ markup: String, on route: String = "/watch/81236554") async throws -> [String: String] {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com" + route))
        view.loadHTMLString("<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'\">" + markup,
                            baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!view.isLoading && view.url == base)
        let value = try await view.evaluateJavaScript(PlayerReadout.script, in: nil, contentWorld: .defaultClient)
        return try #require(value as? [String: String])
    }

    @Test(.timeLimit(.minutes(1))) func onlyReportsVisiblePlaybackRows() async throws {
        let sample = """
            <textarea hidden>Playing bitrate (a/v): 192 / 2114 (1920x1080)</textarea>
            <textarea>Unrelated text</textarea>
            <textarea>Version: test
            Rendering state: Playing
            Playing bitrate (a/v): 128 / 11388 (3840x2160)
            Buffering bitrate (a/v): 128 / 17680
            Video Track: Codec: video/mp4;codecs=dvhe.05.01 (hevc, dv, prk)
            HDR support: true (media-capabilities)
            Unrelated text</textarea>
            """
        let data = try await read(sample)
        let report = try #require(data["report"])
        #expect(data.count == 1)
        #expect(report.split(separator: "\n").count == 4)
        #expect(!report.contains("Unrelated"))
        let stats = try #require(PlaybackStats(report))
        #expect(stats.isPlaying == true && stats.is4K && stats.isDolbyVision)
        #expect(stats.videoKbps == 11388)
        let signIn = try await read(sample, on: "/login")
        #expect(signIn.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func codecWithoutDimensions() async throws {
        let data = try await read("<textarea>Video Track: Codec: video/mp4;codecs=dvh1.05.06</textarea>")
        let report = try #require(data["report"])
        let stats = try #require(PlaybackStats(report))
        #expect(stats.isDolbyVision && !stats.is4K)
    }
}
