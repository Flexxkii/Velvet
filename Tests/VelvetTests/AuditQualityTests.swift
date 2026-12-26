import Playback
import Testing
@testable import Velvet

struct AuditQualityTests {
    private func video(_ width: Int, sequence: Int, seconds: Int) -> Reading {
        Reading(["state": "Playing", "width": String(width), "height": String(width * 9 / 16),
                 "seekSequence": String(sequence), "position": String(seconds)])
    }

    @Test func replacementVideoDoesNotInheritWidthPenaltyOrAlertBaseline() {
        var history = QualityHistory()
        var alerts: [Int] = []
        for tick in 0...21 {
            let replaced = tick >= 11
            let sample = video(replaced ? 1440 : 2560, sequence: replaced ? 0 : 3, seconds: 750 + tick)
            history.observe(state: sample.state, at: Double(tick), blocked: false, reading: sample)
            if history.dropMonitor.notice != nil { alerts.append(tick) }
        }
        #expect(history.diagnostics.fourK.measured == 20)
        #expect(history.stability.widthDrops == 0)
        #expect(alerts.isEmpty)
    }

    @Test func replacementWithoutPriorSeeksRearmsOnItsOwnStableWidth() {
        var history = QualityHistory()
        var alerts: [Int] = []
        for tick in 0...34 {
            let width = tick < 11 ? 2560 : tick < 22 ? 1440 : 1080
            let sample = Reading([
                "videoGeneration": tick < 11 ? "913451" : "913452", "seekSequence": "0",
                "position": String(410 + tick), "width": String(width), "height": "810",
                "totalFrames": String(900 + tick * 20), "droppedFrames": tick < 11 ? "2" : "4"
            ])
            history.observe(state: "Playing", at: Double(tick), blocked: false, reading: sample)
            if history.dropMonitor.notice != nil { alerts.append(tick) }
        }
        #expect(alerts == [32])
        #expect(history.stability.widthDrops == 1)
        #expect(history.resolutionChanges == 1)
        #expect(history.diagnostics.playbackFrames.dropped == 0)
        #expect(history.diagnostics.playbackFrames.total == 33 * 20)
        #expect(!history.report(for: Reading()).contains("91345"))
    }

    @Test(arguments: [true, false])
    func emptyPollKeepsFormatComparisonsWithinOneVideo(replaced: Bool) {
        var history = QualityHistory()
        let first = Reading(["videoGeneration": "7", "report": "Playing bitrate (a/v): 192 / 7800 (2560x1440)"])
        let next = Reading(["videoGeneration": replaced ? "8" : "7",
                            "report": "Playing bitrate (a/v): 192 / 4200 (1920x1080)"])
        history.observe(state: "Playing", at: 0, blocked: false, reading: first)
        history.observe(state: nil, at: 1, blocked: false, reading: Reading())
        history.observe(state: nil, at: 2, blocked: false, reading: Reading())
        history.observe(state: "Playing", at: 3, blocked: false, reading: next)
        #expect(history.resolutionChanges == (replaced ? 0 : 1))
        #expect(history.diagnostics.bitrateChanges == (replaced ? 0 : 1))
        #expect(history.diagnostics.changes.count == (replaced ? 0 : 2))
        #expect(history.stability.widthDrops == 0)
    }

    @Test func first4KExcludesAnIntervalClassifiedAsSeeking() {
        var history = QualityHistory()
        let readings = [video(1280, sequence: 0, seconds: 338), video(1280, sequence: 0, seconds: 339),
                        video(1280, sequence: 1, seconds: 399), video(3840, sequence: 1, seconds: 400)]
        for (tick, sample) in readings.enumerated() {
            history.observe(state: sample.state, at: Double(tick), blocked: false, reading: sample)
        }
        #expect(history.diagnostics.fourK.measured == 1)
        #expect(history.diagnostics.fourK.unknown == 1)
        #expect(history.timeTo4K == 2)
    }

    @Test func delayedFrameCounterCannotMoveKnownPlaybackDropsIntoSeek() {
        var history = QualityHistory()
        for (tick, counters) in [(450, 3, 0), (450, 5, 0), (480, 5, 1)].enumerated() {
            let (total, drops, sequence) = counters
            let sample = Reading(["totalFrames": String(total), "droppedFrames": String(drops),
                                  "seekSequence": String(sequence)])
            history.observe(state: "Playing", at: Double(tick), blocked: false, reading: sample)
        }
        #expect(history.diagnostics.seekFrames.dropped == 0)
        #expect(history.diagnostics.seekFrames.total == 0)
        #expect(history.diagnostics.playbackFrames.total == 0)
    }

    @Test func droppedCounterRollbackInvalidatesPendingDeltaAndRestartsMeasurement() {
        var history = QualityHistory()
        for (tick, counters) in [(450, 3), (450, 5), (480, 4), (510, 5)].enumerated() {
            let sample = Reading(["totalFrames": String(counters.0), "droppedFrames": String(counters.1)])
            history.observe(state: "Playing", at: Double(tick), blocked: false, reading: sample)
        }
        #expect(history.samples.map(\.droppedFrames) == [nil, nil, nil, 1])
        #expect(history.diagnostics.playbackFrames.total == 30)
        #expect(history.diagnostics.playbackFrames.dropped == 1)
    }

    @Test func unobservedGapAndReplacementBufferingDoNotInflateTimeTo4K() {
        var history = QualityHistory()
        let hd = video(1280, sequence: 2, seconds: 200)
        history.observe(state: "Playing", at: 0, blocked: false, reading: hd)
        history.observe(state: "Playing", at: 10, blocked: false, reading: hd)
        history.observe(state: "Buffering", at: 11, blocked: false, reading: Reading(["seekSequence": "0"]))
        history.observe(state: "Playing", at: 12, blocked: false, reading: video(1280, sequence: 0, seconds: 5))
        history.observe(state: "Buffering", at: 13, blocked: false, reading: Reading(["seekSequence": "0"]))
        history.observe(state: "Playing", at: 15, blocked: false, reading: video(3840, sequence: 0, seconds: 6))
        #expect(history.rebufferCount == 1)
        #expect(history.rebufferDuration == 2)
        #expect(history.timeTo4K == 3)
    }

    @Test func malformedDiagnosticCountersFallBackWithoutLeakingRawValues() throws {
        let diagnostic = """
        Video Track: Codec: video/mp4;codecs=dva1.03.03.AuditHiddenPayload
        Total Frames: 165
        Total Dropped Frames: 181
        Framerate: 23.976
        """
        let parsed = try #require(PlaybackStats(diagnostic))
        #expect(parsed.droppedFrameFraction == nil)
        #expect(parsed.frameRate == 23.976)
        let sample = Reading(["report": diagnostic, "title": "AuditHiddenTitle", "width": "4096",
                              "height": "1716", "totalFrames": "167", "droppedFrames": "4"])
        #expect(sample.frames?.source == .webKit)
        #expect(sample.toolbarQuality == "4K")
        let report = QualityHistory().report(for: sample)
        #expect(!report.contains("AuditHidden"))
    }

    @Test func exactThresholdFiresOnlyAfterTenSecondsAtOrBelowThreeQuarters() {
        var monitor = QualityDropMonitor()
        var notices: [Int] = []
        for t in 0...28 {
            monitor.record(width: t <= 10 ? 2560 : t == 13 ? 1921 : 1920, at: Double(t))
            if monitor.notice != nil { notices.append(t) }
        }
        #expect(notices == [24])
    }
}
