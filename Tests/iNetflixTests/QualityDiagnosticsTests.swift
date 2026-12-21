import Testing
@testable import iNetflix

struct QualityDiagnosticsTests {
    private func stream(_ width: Int = 3840, codec: String? = "dvhe.05.01",
                        kbps: Int = 15000, seconds: Int = 900,
                        total: Int = 20, dropped: Int = 0, seeking: Bool = false) -> Reading {
        var report = "Playing bitrate (a/v): 100 / \(kbps) (\(width)x1600)"
        if let codec { report += "\nVideo Track: Codec: video/mp4;codecs=\(codec)" }
        var values = ["title": "Private", "position": "\(seconds)", "report": report,
                      "totalFrames": "\(total)", "droppedFrames": "\(dropped)"]
        if seeking { values["seeking"] = "1" }
        return Reading(values)
    }

    @Test func durationNeedsTwoConsecutiveConfirmations() {
        var history = QualityHistory()
        let unknown = stream(codec: nil)
        history.observe(state: "Playing", at: 1, blocked: false, reading: unknown)
        history.observe(state: "Playing", at: 2, blocked: false, reading: stream(codec: "dvhe.05.01.secret"))
        #expect(history.diagnostics.dolbySeconds == nil)
        #expect(history.diagnostics.fourKSeconds == 1)
        history.observe(state: "Playing", at: 3, blocked: false, reading: stream())
        history.observe(state: "Playing", at: 4.5, blocked: false, reading: stream())
        history.observe(state: "Playing", at: 5, blocked: false, reading: unknown)
        history.observe(state: "Paused", at: 6, blocked: false, reading: stream())
        history.observe(state: "Playing", at: 7, blocked: false, reading: stream())
        history.observe(state: "Playing", at: 8, blocked: true, reading: stream())
        history.observe(state: "Playing", at: 9, blocked: false, reading: stream())
        history.observe(state: "Playing", at: 20, blocked: false, reading: stream())
        #expect(history.diagnostics.fourKSeconds == 4)
        #expect(history.diagnostics.dolbySeconds == 1.5)
        let report = history.report(for: unknown)
        #expect(report.contains("Time in 4K\t4 s"))
        #expect(report.contains("Confirmed Dolby Vision time"))
        #expect(!report.contains("secret"))
    }

    @Test func onlyKnownCodecsCanReportZeroConfirmedDolbyTime() {
        var history = QualityHistory()
        for i in 0...3 {
            let reading = stream(codec: i < 2 ? nil : "avc1.640028")
            history.observe(state: "Playing", at: Double(i), blocked: false, reading: reading)
            if i < 3 { #expect(history.diagnostics.dolbySeconds == nil) }
        }
        #expect(history.diagnostics.dolbySeconds == 0)
        #expect(history.report(for: Reading()).contains("Confirmed Dolby Vision time\t0 s"))
        #expect(!history.summary.confirmedDolbyVision)
    }

    @Test func seekingHasSeparateCountsAndSkipsNormalFrameTrend() {
        var history = QualityHistory()
        let samples = [
            stream(), stream(total: 40, dropped: 1),
            stream(total: 60, dropped: 5, seeking: true),
            stream(seconds: 910, total: 80, dropped: 8),
            stream(seconds: 911, total: 100, dropped: 9),
            stream(seconds: 901, total: 120, dropped: 11),
            stream(seconds: 981, total: 140, dropped: 14)
        ]
        for (index, reading) in samples.enumerated() {
            history.observe(state: "Playing", at: Double(index), blocked: reading.seeking, reading: reading)
        }
        #expect(history.diagnostics.playbackFrames.dropped == 2)
        #expect(history.diagnostics.playbackFrames.total == 40)
        #expect(history.diagnostics.seekFrames.dropped == 12)
        #expect(history.diagnostics.seekFrames.total == 80)
        #expect(history.samples.map(\.droppedFrames) == [nil, 1, nil, nil, 1, nil, nil])
        #expect(history.stability.frameChecks == 2)
        #expect(history.diagnostics.dolbySeconds == 2)
        #expect(history.diagnostics.fourKSeconds == 2)
    }

    @Test func transitionsAndStreamChangesContainOnlyMeasurements() {
        var history = QualityHistory()
        history.observe(state: "Playing", at: 30, blocked: false, reading: stream())
        let lower = stream(1920, codec: nil, kbps: 4000, total: 40, dropped: 2)
        history.observe(state: "Playing", at: 31, blocked: false, reading: lower, window: .mini)
        history.observe(state: "Playing", at: 32, blocked: false, reading: lower, window: .mini)
        history.observe(state: "Playing", at: 50, blocked: false, reading: stream(), window: .fullscreen)
        let events = history.diagnostics
        #expect(events.transitions.map(\.name) == ["Window → Mini Player", "Mini Player → Full Screen"])
        #expect(events.transitions.first?.detail.contains("2 dropped frames") == true)
        #expect(events.transitions.last?.detail.contains("Frame delta unavailable") == true)
        #expect(events.bitrateChanges == 2)
        #expect(events.changes.map(\.name) == ["Resolution", "Bitrate", "Resolution", "Bitrate"])
        let report = history.report(for: lower)
        #expect(report.contains("Window → Mini Player\t3840 × 1600"))
        #expect(report.contains("Resolution\t3840 × 1600 → 1920 × 1600"))
        #expect(!report.contains("Private") && !report.contains("900"))
        #expect(history.nextSession().diagnostics == QualityDiagnostics())
    }

    @Test func shareUsesEachFormatsOwnMeasuredSeconds() {
        var history = QualityHistory()
        let samples = [
            stream(), stream(), stream(codec: nil), stream(1920, codec: nil),
            stream(1920, codec: "avc1.640028"), stream(1920, codec: "avc1.640028")
        ]
        for (i, sample) in samples.enumerated() {
            history.observe(state: "Playing", at: Double(i), blocked: false, reading: sample)
        }
        history.observe(state: "Paused", at: 6, blocked: false, reading: stream())
        history.observe(state: "Playing", at: 8, blocked: false, reading: stream())
        history.observe(state: "Playing", at: 30, blocked: false, reading: stream())
        let fourK = history.diagnostics.fourK
        #expect(fourK.confirmed == 2 && fourK.measured == 4 && fourK.unknown == 1)
        let dolby = history.diagnostics.dolby
        #expect(dolby.confirmed == 1 && dolby.measured == 2 && dolby.unknown == 3)
        #expect(dolby.fraction == 0.5 && fourK.fraction == 0.5)
        #expect(QualityDiagnostics.Share().fraction == nil)
        #expect(history.report(for: Reading()).contains("Codec unknown\t3 s"))
    }

    @Test func resolutionAndHDRDoNotConfirmDolbyVision() {
        let evidence = Reading(["width": "3840", "height": "1600", "report": "HDR support: true"])
        #expect(evidence.evidence.map(\.value) == ["Confirmed", "Supported", "Unknown"])
        #expect(stream(1920).evidence.map(\.value) == ["Below 4K", "Unknown", "Confirmed"])
        #expect(Reading().evidence.allSatisfy { $0.value == "Unknown" })
    }

    @Test func seekSequenceCatchesBriefSeeksAndResetsBreakComparability() {
        var history = QualityHistory()
        for (i, sequence) in [0, 1, 1, 0].enumerated() {
            let sample = Reading(["seekSequence": String(sequence), "position": String(i),
                                  "width": "3840", "height": "2160",
                                  "droppedFrames": String(i), "totalFrames": String(10 + i * 10)])
            history.observe(state: "Playing", at: Double(i), blocked: false, reading: sample)
        }
        #expect(history.diagnostics.seekFrames.dropped == 1)
        #expect(history.diagnostics.playbackFrames.dropped == 1)
        #expect(history.diagnostics.fourK.measured == 1)
        #expect(history.samples.map(\.droppedFrames) == [nil, nil, 1, nil])
    }

    @Test func bufferingAfterShortSeekDoesNotCountAsRebuffer() {
        var history = QualityHistory()
        for (i, state) in ["Playing", "Buffering", "Buffering", "Playing"].enumerated() {
            let reading = Reading(["seekSequence": i == 0 ? "0" : "1"])
            history.observe(state: state, at: Double(i), blocked: false, reading: reading)
        }
        #expect(history.rebufferCount == 0)
        #expect(history.rebufferDuration == 0)
        #expect(history.stability.buffering == 0)
    }

    @Test func optionalComparisonExportsOnlyPreviousSummary() {
        var history = QualityHistory()
        history.observe(state: "Playing", at: 0, blocked: false, reading: stream())
        history.observe(state: "Playing", at: 1, blocked: false, reading: stream(), window: .mini)
        var next = history.nextSession()
        next.observe(state: "Playing", at: 3, blocked: false, reading: Reading())
        #expect(!next.report(for: Reading()).contains("Session comparison"))
        let export = next.report(for: Reading(), includePrevious: true)
        #expect(export.contains("Measurement\tCurrent\tPrevious"))
        #expect(export.contains("Confirmed format\t—\tDolby Vision"))
        #expect(export.contains("Codec measured\t0 s\t1 s"))
        for excluded in ["Private", "900", "dvhe", "Mini Player", "3840 × 1600"] {
            #expect(!export.contains(excluded))
        }
    }

    @Test func trendInspectionMapsBothEdgesAndPreservesMissingData() {
        #expect(QualityTrend.index(at: -1, width: 300) == 0)
        #expect(QualityTrend.index(at: 150, width: 300) == 30)
        #expect(QualityTrend.index(at: 300, width: 300) == 59)
        #expect(QualityTrend.index(at: .nan, width: 300) == nil)
        #expect(QualityTrend.index(at: 0, width: 0) == nil)
        let trend = QualityTrend([], range: .fiveMinutes)
        #expect(trend.intervalLabel(at: 59) == "0–5 s ago")
        #expect(trend.intervalLabel(at: 0) == "295–300 s ago")
        #expect(QualityTrend.value(trend.buffering[0], unit: nil) == "No data")
        #expect(QualityTrend.value(0, unit: nil) == "No")
    }

    @Test func eventListsStayBoundedWhileSessionCountsContinue() {
        var history = QualityHistory()
        for index in 0...120 {
            let mode: QualityWindow = index.isMultiple(of: 2) ? .window : .cinema
            history.observe(state: "Playing", at: Double(index), blocked: false,
                            reading: stream(kbps: 8000 + index), window: mode)
        }
        #expect(history.diagnostics.bitrateChanges == 120)
        #expect(history.diagnostics.changes.count == QualityHistory.capacity)
        #expect(history.diagnostics.transitions.count == QualityHistory.capacity)
        #expect(history.diagnostics.fourKSeconds == 120)
    }
}

extension QualityDiagnosticsTests {
    @Test func droppedCounterCanArriveBeforeFrameTotalAcrossModes() {
        var history = QualityHistory()
        let readings = [stream(total: 915, dropped: 1), stream(total: 915, dropped: 3),
                        stream(total: 1011, dropped: 3)]
        for (i, reading) in readings.enumerated() {
            history.observe(state: "Playing", at: Double(i), blocked: false,
                            reading: reading, window: i == 0 ? .cinema : .embedded)
        }
        #expect(history.diagnostics.playbackFrames.total == 96)
        #expect(history.diagnostics.playbackFrames.dropped == 2)
        #expect(history.samples.last?.droppedFrames == 2)
    }
}
