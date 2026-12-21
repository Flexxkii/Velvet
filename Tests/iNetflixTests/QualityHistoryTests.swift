import Testing
@testable import iNetflix

struct QualityHistoryTests {
    @Test func recordsPlayedQualityAndKeepsMissingSamples() {
        var history = QualityHistory()
        let first = Reading(["width": "1280", "height": "720"])
        history.observe(state: "Playing", at: 0, blocked: false, reading: first)
        history.observe(state: nil, at: 1, blocked: false, reading: Reading())
        let reading = Reading([
            "width": "1920", "height": "1080",
            "report": "Playing bitrate (a/v): 128 / 8500 (3840x1600)\nBuffering bitrate (a/v): 192 / 10000"
        ])
        history.observe(state: "Playing", at: 2, blocked: false, reading: reading)
        #expect(reading.quality == "4K")
        #expect(history.samples.map(\.width) == [1280, nil, 3840])
        #expect(history.samples.map(\.videoKbps) == [nil, nil, 8500])
    }

    @Test func rollsOverAndResetsBetweenTitles() {
        var history = QualityHistory()
        for width in 1...65 {
            let sample = Reading(["width": "\(width)", "height": "720"])
            history.observe(state: "Playing", at: Double(width), blocked: false, reading: sample)
        }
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

    @Test func countsStartupSeparatelyFromRebuffers() {
        var history = QualityHistory(startedAt: 20)
        history.observe(state: nil, at: 21, blocked: false)
        history.observe(state: "Buffering", at: 22, blocked: false)
        #expect(history.timingMeasurements.isEmpty)
        history.observe(state: "Playing", at: 23.5, blocked: false)
        #expect(history.timeToFirstPlayback == 3.5)
        #expect(history.rebufferCount == 0)
        history.observe(state: "Buffering", at: 31, blocked: false)
        history.observe(state: "Buffering", at: 32.5, blocked: false)
        #expect(history.rebufferCount == 1)
        #expect(history.rebufferDuration == 1.5)
        history.observe(state: "Playing", at: 33.25, blocked: false)
        history.observe(state: "Buffering", at: 45, blocked: false)
        history.observe(state: "Playing", at: 46, blocked: false)
        #expect(history.timeToFirstPlayback == 3.5)
        #expect(history.rebufferCount == 2)
        #expect(history.rebufferDuration == 3.25)
        #expect(history.samples.isEmpty)
    }

    @Test func ignoresPauseSeekAndMissingVideo() {
        var history = QualityHistory(startedAt: 0)
        history.observe(state: "Paused", at: 1, blocked: false)
        history.observe(state: "Buffering", at: 51, blocked: true)
        history.observe(state: "Buffering", at: 55, blocked: false)
        history.observe(state: "Playing", at: 57, blocked: false)
        #expect(history.timeToFirstPlayback == 3)
        history.observe(state: "Buffering", at: 58, blocked: true)
        history.observe(state: "Buffering", at: 59, blocked: false)
        history.observe(state: "Playing", at: 60, blocked: false)
        history.observe(state: "Buffering", at: 61, blocked: false)
        history.observe(state: "Paused", at: 63, blocked: false)
        history.observe(state: "Buffering", at: 110, blocked: false)
        history.observe(state: "Playing", at: 111, blocked: false)
        history.observe(state: nil, at: 115, blocked: false)
        history.observe(state: "Buffering", at: 116, blocked: false)
        history.observe(state: "Ended", at: 118, blocked: false)
        #expect(history.rebufferCount == 1)
        #expect(history.rebufferDuration == 2)

        history = QualityHistory(startedAt: 120)
        #expect(history.timeToFirstPlayback == nil)
        #expect(history.rebufferCount == 0)
        #expect(history.rebufferDuration == 0)
    }

    @Test func toolbarRequiresConfirmedDolbyVisionCodec() {
        var data = ["width": "3840", "height": "1600", "report": "HDR support: true"]
        #expect(Reading(data).toolbarQuality == "4K")
        data["report"] = "Video Track: Codec: video/mp4;codecs=dvhe.05.01.private"
        #expect(Reading(data).toolbarQuality == "4K")
        data["report"] = "Video Track: Codec: video/mp4;codecs=dvhe.05.01"
        #expect(Reading(data).toolbarQuality == "4K · Dolby Vision")
        data["width"] = nil
        #expect(Reading(data).toolbarQuality == nil)
    }

    @Test(arguments: ["avc1.640028", "av01.0.04M.08", "vp09.00.10.08", "hvc1.2.4.L153.B0"])
    func exportsRecognizedCodecProfilesOnly(_ codec: String) {
        let track = "Video Track: Codec: video/mp4;codecs="
        let permitted = Reading(["report": track + codec])
        let unknown = Reading(["report": track + codec + ".deadbeef"])
        #expect(QualityHistory().report(for: permitted).contains(codec))
        #expect(!QualityHistory().report(for: unknown).contains("deadbeef"))
    }

    @Test func reportIncludesOnlyMeasurementsAndSanitizedHistory() {
        let sample = Reading([
            "title": "Private Title", "position": "765.5", "duration": "1553", "rate": "1.25",
            "report": """
                Session: private-session
                Playing bitrate (a/v): 128 / 11388 (3840x2160)
                Video Track: Codec: video/mp4;codecs=dvhe.05.01 (private-profile)
                Audio Track: Codec: private-token
                Total Frames: 200
                Total Dropped Frames: 1
                """
        ])
        var history = QualityHistory(startedAt: 10000)
        let hd = Reading(["width": "1280", "height": "720", "title": "private"])
        history.observe(state: "Playing", at: 10002, blocked: false, reading: hd)
        history.observe(state: nil, at: 10003, blocked: false, reading: Reading())
        history.observe(state: "Playing", at: 10004, blocked: false, reading: sample)
        let report = history.report(for: sample)
        #expect(report.contains("3840 × 2160"))
        #expect(report.contains("Dolby Vision"))
        #expect(report.contains("Dropped frames"))
        #expect(report.contains("Time to first playback\t2 s"))
        #expect(report.contains("Rebuffers\t0"))
        #expect(report.contains("Rebuffer time\t0 s"))
        #expect(report.contains("1280\t720\t—\tNo\t—\n—\t—\t—\t—\t—\n3840\t2160\t11388\tNo\t—"))
        #expect(report.contains("1280 × 720\n3840 × 2160"))
        #expect(report.contains("Bitrate samples\t1 of 2"))
        for excluded in ["private", "765", "1553", "1.25", "10000", "10002", "Playing bitrate"] {
            #expect(!report.lowercased().contains(excluded.lowercased()))
        }
    }

    @Test func estimatesFirstPlayed4KAndExcludesInactiveSamples() {
        let hd = Reading(["report": "Playing bitrate (a/v): 100 / 2000 (1920x1080)"])
        let waiting = Reading(["report": "Playing bitrate (a/v): 100 / 42000 (3840x2160)"])
        let uhd = Reading(["report": "Playing bitrate (a/v): 100 / 8000 (3840x1600)"])
        var history = QualityHistory(startedAt: 0)
        history.observe(state: "Playing", at: 2, blocked: false, reading: hd)
        history.observe(state: "Paused", at: 3, blocked: false, reading: waiting)
        history.observe(state: "Playing", at: 12, blocked: true, reading: waiting)
        history.observe(state: "Playing", at: 22, blocked: false, reading: hd)
        history.observe(state: "Buffering", at: 23, blocked: false, reading: waiting)
        #expect(history.timeTo4K == nil)
        #expect(history.resolutionChanges == 0)
        history.observe(state: "Playing", at: 25, blocked: false, reading: uhd)
        history.observe(state: "Playing", at: 26, blocked: false, reading: hd)
        history.observe(state: "Playing", at: 27, blocked: false, reading: uhd)
        #expect(history.timeTo4K == 4)
        #expect(history.timeToFirstPlayback == 2)
        #expect(history.rebufferDuration == 2)
        #expect(history.samples.map(\.rebuffering) == [false, nil, nil, false, true, false, false, false])
        #expect(history.samples.map(\.videoKbps) == [2000, nil, nil, 2000, nil, 8000, 2000, 8000])
        #expect(history.resolutionChanges == 3)
        #expect(history.peakVideoKbps == 8000)
        #expect(history.averageVideoKbps == 4400)
        #expect(history.healthSummary.contains("1 rebuffer"))
    }

    @Test func aggregatesSurviveChartRolloverAndResetWithSession() {
        var history = QualityHistory()
        let first = Reading(["report": "Playing bitrate (a/v): 100 / 12000 (3840x2160)"])
        history.observe(state: "Playing", at: 0, blocked: false, reading: first)
        for i in 1...65 {
            let sample = Reading(["width": "1920", "height": i.isMultiple(of: 2) ? "800" : "1080"])
            history.observe(state: "Playing", at: Double(i), blocked: false, reading: sample)
        }
        #expect(history.resolutionChanges == 65)
        #expect(history.resolutions.count == QualityHistory.capacity)
        #expect(history.timeTo4K == 0)
        #expect(history.peakVideoKbps == 12000)
        #expect(history.averageVideoKbps == 12000)
        #expect(history.report(for: Reading()).contains("Bitrate samples\t1 of 66"))
        history = QualityHistory()
        #expect(history.resolutionChanges == 0 && history.resolutions.isEmpty)
        #expect(history.timeTo4K == nil && history.averageVideoKbps == nil && history.peakVideoKbps == nil)
    }

    @Test func frameTrendsRequireConsecutiveComparableSamples() {
        var history = QualityHistory()
        func webKit(_ dropped: Int, _ total: Int) -> Reading {
            Reading(["droppedFrames": "\(dropped)", "totalFrames": "\(total)"])
        }
        let netflix = Reading(["report": "Total Frames: 1000\nTotal Dropped Frames: 10",
                               "droppedFrames": "2", "totalFrames": "100"])
        #expect(netflix.frames?.source == .netflix)
        #expect(webKit(2, 1).frames == nil)
        #expect(webKit(-1, 100).frames == nil)
        #expect(webKit(0, 100).copyText.contains("WebKit"))
        for (i, sample) in [
            webKit(1, 20), webKit(1, 40), webKit(3, 60), netflix,
            webKit(1, 80), Reading(), webKit(5, 120), webKit(0, 10),
            webKit(5, 12), webKit(5, 12), webKit(5, 32)
        ].enumerated() {
            history.observe(state: "Playing", at: Double(i), blocked: false, reading: sample)
        }
        history.observe(state: "Paused", at: 11, blocked: false, reading: webKit(6, 48))
        history.observe(state: "Playing", at: 12, blocked: false, reading: webKit(7, 64))
        #expect(history.samples.map(\.droppedFrames) == [nil, 0, 2, nil, nil, nil, nil, nil, nil, nil, 0, nil, nil])
        #expect(history.healthSummary.contains("1 of 3 measured intervals"))
        #expect(history.report(for: Reading()).contains("—\t—\t—\tNo\t2"))
    }

    @Test func missingDiagnosticsDoNotImplyZeroDropsOrBitrate() {
        var history = QualityHistory()
        for i in 0...2 {
            history.observe(state: "Playing", at: Double(i), blocked: false, reading: Reading())
        }
        let report = history.report(for: Reading())
        #expect(report.contains("Average video bitrate\tUnavailable"))
        #expect(report.contains("Resolution changes\tUnavailable"))
        #expect(report.contains("Time to 4K\tNot observed"))
        #expect(report.contains("Frame trend unavailable"))
    }

    @Test(arguments: ["nan", "inf", "-123", ""])
    func rejectsInvalidPlaybackValues(_ raw: String) {
        let reading = Reading(["position": raw, "duration": raw, "rate": raw, "title": "\n "])
        #expect(reading.position == nil && reading.duration == nil && reading.rate == nil)
        #expect(reading.title == nil && reading.quality == nil)
    }
}
