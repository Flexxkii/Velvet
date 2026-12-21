import Testing
@testable import iNetflix

struct QualityHistoryTests {
    @Test func recordsPlayedQualityAndKeepsMissingSamples() {
        var history = QualityHistory()
        history.record(Reading(["width": "1280", "height": "720"]))
        history.record(Reading())
        let reading = Reading([
            "width": "1920", "height": "1080",
            "report": "Playing bitrate (a/v): 128 / 8500 (3840x1600)\nBuffering bitrate (a/v): 192 / 10000"
        ])
        history.record(reading)
        #expect(reading.quality == "4K")
        #expect(history.samples.map(\.width) == [1280, nil, 3840])
        #expect(history.samples.map(\.videoKbps) == [nil, nil, 8500])
    }

    @Test func rollsOverAndResetsBetweenTitles() {
        var history = QualityHistory()
        for width in 1...65 { history.record(Reading(["width": "\(width)", "height": "720"])) }
        #expect(history.samples.count == 60)
        #expect(history.samples.first?.width == 6)
        #expect(history.samples.last?.width == 65)
        history = QualityHistory()
        #expect(history.samples.isEmpty)
    }

    @Test func copyExcludesViewingHistoryAndArbitraryPageData() {
        let reading = Reading([
            "title": "  A private\n title ", "position": "765.5", "duration": "810", "rate": "1.25",
            "report": """
                Session: private-session
                Playing bitrate (a/v): 128 / 11388 (3840x2160)
                Video Track: Codec: video/mp4;codecs=dvhe.05.01 (private-profile)
                Audio Track: Codec: audio/mp4;codecs=mp4a.40.2 Channels: 2.0
                Total Frames: 200
                Total Dropped Frames: 1
                """
        ])
        #expect(reading.title == "A private title")
        #expect(reading.position == 765.5)
        #expect(reading.duration == 810)
        #expect(reading.rate == 1.25)
        let text = reading.copyText
        #expect(text.contains("3840 × 2160"))
        #expect(text.contains("Dolby Vision"))
        #expect(text.contains("mp4a.40.2 · 2.0 ch"))
        #expect(text.contains("128 kbps"))
        #expect(text.contains("%"))
        #expect(!text.contains("private") && !text.contains("765") && !text.contains("810"))
    }

    @Test func excludesUnknownCodecsAndAvoidsDivisionByZero() {
        let reading = Reading(["report": """
            Video Track: Codec: video/mp4;codecs=private-token
            Audio Track: Codec: private-token
            Total Frames: 0
            Total Dropped Frames: 0
            """])
        #expect(reading.copyText.isEmpty)
        #expect(Reading(["title": "Private"]).copyText.isEmpty)
        #expect(Reading(["position": "0"]).position == 0)
    }

    @Test func distinguishesRareDropsFromNoDrops() {
        let rare = Reading(["report": "Total Frames: 100000\nTotal Dropped Frames: 1"])
        let none = Reading(["report": "Total Frames: 100000\nTotal Dropped Frames: 0"])
        #expect(rare.copyText.contains("(<"))
        #expect(none.copyText.contains("%") && !none.copyText.contains("<"))
    }

    @Test(arguments: ["nan", "inf", "-123", ""])
    func rejectsInvalidPlaybackValues(_ raw: String) {
        let reading = Reading(["position": raw, "duration": raw, "rate": raw, "title": "\n "])
        #expect(reading.position == nil && reading.duration == nil && reading.rate == nil)
        #expect(reading.title == nil && reading.quality == nil)
    }
}
