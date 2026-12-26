import Foundation
import Playback

struct FrameCounts: Equatable {
    enum Source: String { case netflix = "Netflix", webKit = "WebKit" }
    let source: Source
    let dropped: Int
    let total: Int

    init?(_ source: Source, dropped: Int?, total: Int?) {
        guard let dropped, let total, total > 0, (0...total).contains(dropped) else { return nil }
        self.source = source
        self.dropped = dropped
        self.total = total
    }

    var summary: String {
        let fraction = Double(dropped) / Double(total)
        let belowPrecision = fraction > 0 && fraction < 0.0001
        let percent = (belowPrecision ? 0.0001 : fraction).formatted(.percent.precision(.fractionLength(0...2)))
        return "\(dropped.formatted()) of \(total.formatted()) (\(belowPrecision ? "<" : "")\(percent))"
    }
}

private func megabits(_ kbps: Double) -> String {
    (kbps / 1000).formatted(.number.precision(.fractionLength(0...3))) + " Mbps"
}

private func seconds(_ duration: TimeInterval) -> String {
    if duration > 0 && duration < 0.1 { return "<0.1 s" }
    return duration.formatted(.number.precision(.fractionLength(0...1))) + " s"
}

struct Reading: Equatable {
    let stats: PlaybackStats?
    let frames: FrameCounts?
    let width: Int?
    let height: Int?
    let state: String?
    let playingVideo: Bool
    let seeking: Bool
    let videoGeneration: UInt64?
    let seekSequence: UInt64?
    let unknownLayout: Bool
    let title: String?
    let position: Double?
    let duration: Double?
    let rate: Double?

    init(_ data: [String: String] = [:]) {
        stats = data["report"].flatMap(PlaybackStats.init)
        frames = FrameCounts(.netflix, dropped: stats?.droppedFrames, total: stats?.totalFrames)
            ?? FrameCounts(.webKit, dropped: data["droppedFrames"].flatMap(Int.init),
                           total: data["totalFrames"].flatMap(Int.init))
        if let w = stats?.width, let h = stats?.height, w > 0, h > 0 {
            (width, height) = (w, h)
        } else {
            width = data["width"].flatMap(Int.init)
            height = data["height"].flatMap(Int.init)
        }
        switch data["state"] {
        case "Playing", "Paused", "Buffering", "Ended": state = data["state"]
        default: state = stats?.renderingState
        }
        playingVideo = data["state"] == "Playing"
        seeking = data["seeking"] != nil
        videoGeneration = data["videoGeneration"].flatMap(UInt64.init)
        seekSequence = data["seekSequence"].flatMap(UInt64.init)
        unknownLayout = data["unknownLayout"] == "1"
        let label = data["title"]?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
        title = label.isEmpty ? nil : label

        func number(_ key: String) -> Double? {
            guard let raw = data[key], let value = Double(raw), value.isFinite,
                  value > 0 || (key == "position" && value == 0) else { return nil }
            return value
        }
        position = number("position")
        duration = number("duration")
        rate = number("rate")
    }

    var resolution: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width) × \(height)"
    }

    var is4K: Bool { (width ?? 0) >= 3840 && (height ?? 0) > 0 }

    var quality: String? {
        guard let height, resolution != nil else { return nil }
        return is4K ? "4K" : "\(height)p"
    }

    var toolbarQuality: String? {
        guard let quality else { return nil }
        return stats?.isDolbyVision == true ? "\(quality) · Dolby Vision" : quality
    }

    var overlayQuality: String? {
        guard let resolution, let toolbarQuality else { return nil }
        let bitrate = stats?.videoKbps.map { megabits(Double($0)) }
        return [resolution, toolbarQuality, bitrate].compactMap { $0 }.joined(separator: " · ")
    }

    // Restrict profile fields by codec family. A recognized prefix alone
    // must not allow an arbitrary hexadecimal identifier into a report.
    private static func knownVideoCodec(_ value: String) -> Bool {
        let value = value.lowercased()
        return value.wholeMatch(of: /avc[13](?:\.[0-9a-f]{6})?/) != nil ||
            value.wholeMatch(of: /av01(?:\.[0-2]\.[0-9]{2}[mh]\.[0-9]{2}(?:\.[0-9]{1,3}){0,6})?/) != nil ||
            value.wholeMatch(of: /vp0?9(?:\.[0-9]{2}){0,8}/) != nil ||
            value.wholeMatch(of: /(?:hvc1|hev1)(?:\.[abc]?[0-9]{1,2}\.[0-9a-f]{1,8}\.[lh][0-9]{1,3}(?:\.[0-9a-f]{1,2}){0,6})?/) != nil
    }

    var knownCodec: String? {
        guard let codec = stats?.codec, stats?.isDolbyVision == true || Self.knownVideoCodec(codec) else { return nil }
        return codec
    }

    var evidence: [(name: String, value: String)] {
        [
            ("4K resolution", resolution == nil ? "Unknown" : is4K ? "Confirmed" : "Below 4K"),
            ("HDR support", stats?.hdrSupported.map { $0 ? "Supported" : "Unsupported" } ?? "Unknown"),
            ("Dolby Vision", knownCodec == nil ? "Unknown" : stats?.isDolbyVision == true ? "Confirmed" : "Other codec")
        ]
    }

    // The panel, Copy and Export use typed fields. Never include the raw report,
    // title, timeline, arbitrary codec strings or other page metadata.
    var measurements: [(name: String, value: String)] {
        var rows: [(String, String)] = []
        if stats?.isDolbyVision == true { rows.append(("Format", "Dolby Vision")) }
        if let codec = knownCodec {
            rows.append(("Video codec", codec))
        }
        if let kbps = stats?.videoKbps { rows.append(("Video bitrate", megabits(Double(kbps)))) }
        if let fps = stats?.frameRate { rows.append(("Frame rate", "\(fps.formatted()) fps")) }
        if let frames { rows.append(("Dropped frames (\(frames.source.rawValue))", frames.summary)) }
        if let hdr = stats?.hdrSupported { rows.append(("HDR support", hdr ? "Supported" : "Unsupported")) }
        if let audio = stats?.audioCodec,
           audio.lowercased().wholeMatch(of: /(?:mp4a(?:\.[0-9a-f]{2}(?:\.[0-9]{1,2})?)?|ec-3|ac-3|ac-4|opus|flac|aac|eac3|vorbis)/) != nil {
            rows.append(("Audio codec", audio + (stats?.audioChannels.map { " · \($0) ch" } ?? "")))
        }
        if let kbps = stats?.audioKbps { rows.append(("Audio bitrate", "\(kbps.formatted()) kbps")) }
        return rows
    }

    var copyText: String {
        var lines: [String] = []
        if let resolution { lines.append("Resolution\t\(resolution)") }
        lines += measurements.map { "\($0.name)\t\($0.value)" }
        return lines.joined(separator: "\n")
    }
}

/// One point per poll. A missing measurement leaves an empty slot in the chart.
struct QualityHistory: Equatable {
    struct Sample: Equatable {
        let time: TimeInterval
        let width: Int?
        let height: Int?
        let videoKbps: Int?
        let rebuffering: Bool?
        let droppedFrames: Int?
    }

    /// Only these anonymous aggregates survive the next player navigation.
    struct Summary: Equatable {
        let stability: Int?
        let peakWidth: Int?
        let confirmedDolbyVision: Bool
        let fourK: QualityDiagnostics.Share
        let dolby: QualityDiagnostics.Share
        let averageKbps: Double?
        let peakKbps: Int?
        let timeTo4K: TimeInterval?
        let rebuffers: Int

        var rows: [(name: String, value: String)] {
            [
                ("Stability", stability.map { "\($0)/100" } ?? "—"),
                ("Peak width", peakWidth.map { "\($0.formatted()) px" } ?? "—"),
                ("Confirmed format", confirmedDolbyVision ? "Dolby Vision" : "—"),
                ("4K share", fourK.percent),
                ("Resolution measured", seconds(fourK.measured)),
                ("Resolution unknown", seconds(fourK.unknown)),
                ("Dolby Vision share", dolby.percent),
                ("Codec measured", seconds(dolby.measured)),
                ("Codec unknown", seconds(dolby.unknown)),
                ("Time to 4K", timeTo4K.map { $0.formatted(.number.precision(.fractionLength(0...1))) + " s" } ?? "—"),
                ("Avg. bitrate", averageKbps.map(megabits) ?? "—"),
                ("Peak bitrate", peakKbps.map { megabits(Double($0)) } ?? "—"),
                ("Rebuffers", rebuffers.formatted())
            ]
        }
    }

    static let capacity = 60
    private var timeline: [Sample] = []
    var samples: [Sample] { Array(timeline.suffix(Self.capacity)) }
    private(set) var previousSession: Summary?
    private(set) var stability = QualityStability()
    private(set) var dropMonitor = QualityDropMonitor()
    private var peakWidth: Int?
    private var confirmedDolbyVision = false
    private(set) var timeToFirstPlayback: TimeInterval?
    private(set) var timeTo4K: TimeInterval?
    private(set) var rebufferCount = 0
    private(set) var rebufferDuration: TimeInterval = 0
    var resolutionChanges: Int { diagnostics.resolutionChanges }
    private(set) var resolutions: [String] = []
    private(set) var peakVideoKbps: Int?
    private var bitrateSum = 0.0
    private var bitrateSamples = 0
    private var playingSamples = 0
    private(set) var diagnostics = QualityDiagnostics()
    private var frameIntervals = 0
    private var intervalsWithDrops = 0

    var averageVideoKbps: Double? {
        bitrateSamples > 0 ? bitrateSum / Double(bitrateSamples) : nil
    }

    private enum Phase { case starting, playing, rebuffering, inactive }
    private var phase = Phase.starting
    private var lastObservation: TimeInterval?
    private var startupDuration: TimeInterval = 0
    private var playingDuration: TimeInterval = 0

    init(startedAt: TimeInterval? = nil) {
        lastObservation = startedAt
    }

    var summary: Summary {
        Summary(stability: stability.score, peakWidth: peakWidth, confirmedDolbyVision: confirmedDolbyVision,
                fourK: diagnostics.fourK, dolby: diagnostics.dolby,
                averageKbps: averageVideoKbps, peakKbps: peakVideoKbps, timeTo4K: timeTo4K, rebuffers: rebufferCount)
    }

    func nextSession(startedAt: TimeInterval? = nil) -> QualityHistory {
        var next = QualityHistory(startedAt: startedAt)
        next.previousSession = playingSamples >= 2 ? summary : previousSession
        return next
    }

    func trend(_ range: QualityRange) -> QualityTrend { QualityTrend(timeline, range: range) }

    /// Attribute each interval to its last observed state. Only a transition
    /// from active playback can begin a rebuffer, never a seek or a resume.
    mutating func observe(state: String?, at now: TimeInterval, blocked: Bool, reading: Reading? = nil,
                          window: QualityWindow = .window) {
        let previous = lastObservation ?? now
        guard now.isFinite, now >= previous else { return }
        lastObservation = now

        // A seek can finish between polls. Use the same verdict for elapsed
        // playback, buffering, stability and the width alert baseline.
        let elapsed = now - previous
        let result = reading.map {
            diagnostics.observe($0, window: window, playing: state == "Playing" && !blocked && !$0.seeking,
                                interval: timeline.last?.time == previous ? elapsed : nil)
        }
        // State-only observations have no video counters to compare.
        let comparable = result?.interval == .continuous
        let countTime = reading == nil || comparable
        switch phase {
        case .starting: startupDuration += elapsed
        case .rebuffering: if countTime { rebufferDuration += elapsed }
        case .playing: if countTime { playingDuration += elapsed }
        case .inactive: break
        }
        if !comparable { dropMonitor = QualityDropMonitor() }
        if blocked || reading?.seeking == true || state == "Paused" || state == "Ended" || state == "Stopped" ||
            (state == "Buffering" && !countTime && timeToFirstPlayback != nil) {
            phase = .inactive
        } else if state == "Playing" {
            if timeToFirstPlayback == nil { timeToFirstPlayback = startupDuration }
            phase = .playing
        } else if timeToFirstPlayback == nil {
            phase = .starting
        } else if state == "Buffering" {
            if phase == .playing {
                rebufferCount += 1
                phase = .rebuffering
            }
        } else {
            phase = .inactive
        }
        if let reading {
            record(reading, at: now, previous: comparable ? timeline.last : nil, dropped: result?.drops)
        }
    }

    private mutating func record(_ reading: Reading, at now: TimeInterval, previous: Sample?, dropped: Int?) {
        let resolution = phase == .playing ? reading.resolution : nil
        let bitrate = phase == .playing ? reading.stats?.videoKbps : nil
        if phase == .playing {
            playingSamples += 1
            if reading.stats?.isDolbyVision == true { confirmedDolbyVision = true }
            if let resolution, resolutions.last != resolution {
                if let width = reading.width { peakWidth = max(peakWidth ?? width, width) }
                if resolutions.count == Self.capacity { resolutions.removeFirst() }
                resolutions.append(resolution)
                if timeTo4K == nil, reading.is4K {
                    timeTo4K = playingDuration + rebufferDuration
                }
            }
            if let bitrate {
                bitrateSamples += 1
                bitrateSum += Double(bitrate)
                peakVideoKbps = max(peakVideoKbps ?? bitrate, bitrate)
            }
            if let dropped {
                frameIntervals += 1
                if dropped > 0 { intervalsWithDrops += 1 }
            }
        }
        let sample = Sample(time: now, width: resolution == nil ? nil : reading.width,
                            height: resolution == nil ? nil : reading.height, videoKbps: bitrate,
                            rebuffering: phase == .rebuffering ? true : phase == .playing ? false : nil,
                            droppedFrames: dropped)
        stability.record(sample, after: previous)
        dropMonitor.record(width: sample.width, at: now)
        // Bound memory even when preference changes trigger extra polls.
        if timeline.count == 1_200 { timeline.removeFirst() }
        timeline.append(sample)
    }

    var healthSummary: String {
        guard playingSamples > 1 || rebufferCount > 0 else { return "Collecting playback samples…" }
        let buffers = rebufferCount == 0 ? "No rebuffers observed" :
            rebufferCount == 1 ? "1 rebuffer" : "\(rebufferCount.formatted()) rebuffers"
        let drops = frameIntervals == 0 ? "Frame trend unavailable" :
            "Frame drops in \(intervalsWithDrops.formatted()) of \(frameIntervals.formatted()) measured intervals"
        return "\(buffers). \(drops)."
    }

    var timingMeasurements: [(name: String, value: String)] {
        guard let timeToFirstPlayback else { return [] }
        var rows = [
            ("Time to first playback", seconds(timeToFirstPlayback)),
            ("Time to 4K", timeTo4K.map(seconds) ?? "Not observed"),
            ("Time in 4K", diagnostics.fourKSeconds.map(seconds) ?? "Unavailable"),
            ("4K share", diagnostics.fourK.percent),
            ("Resolution measured", seconds(diagnostics.fourK.measured)),
            ("Resolution unknown", seconds(diagnostics.fourK.unknown))
        ]
        if confirmedDolbyVision || diagnostics.dolbySeconds != nil {
            rows.append(("Confirmed Dolby Vision time", diagnostics.dolbySeconds.map(seconds) ?? "Unavailable"))
            rows.append(("Dolby Vision share", diagnostics.dolby.percent))
        }
        rows += [
            ("Codec measured", seconds(diagnostics.dolby.measured)),
            ("Codec unknown", seconds(diagnostics.dolby.unknown)),
            ("Drops in measured playback", diagnostics.playbackFrames.summary),
            ("Drops around seeks", diagnostics.seekFrames.summary),
            ("Resolution changes", resolutions.isEmpty ? "Unavailable" : resolutionChanges.formatted()),
            ("Bitrate changes", bitrateSamples == 0 ? "Unavailable" : diagnostics.bitrateChanges.formatted()),
            ("Average video bitrate", averageVideoKbps.map(megabits) ?? "Unavailable"),
            ("Peak video bitrate", peakVideoKbps.map { megabits(Double($0)) } ?? "Unavailable"),
            ("Bitrate samples", "\(bitrateSamples.formatted()) of \(playingSamples.formatted())"),
            ("Rebuffers", rebufferCount.formatted()),
            ("Rebuffer time", seconds(rebufferDuration))
        ]
        return rows
    }

    var hasMeasurements: Bool {
        timeline.suffix(Self.capacity).contains { $0.width != nil || $0.videoKbps != nil || $0.rebuffering != nil }
    }

    func report(for reading: Reading, includePrevious: Bool = false) -> String {
        var lines = ["Velvet Playback Quality"]
        let current = reading.copyText
        let timings = timingMeasurements
        if !current.isEmpty { lines.append(current) }
        if includePrevious, let previousSession {
            lines.append("\nSession comparison")
            lines.append("Measurement\tCurrent\tPrevious")
            for (now, before) in zip(summary.rows, previousSession.rows) {
                let value = timeToFirstPlayback == nil ? "—" : now.value
                lines.append("\(now.name)\t\(value)\t\(before.value)")
            }
        }
        if !timings.isEmpty {
            lines.append("\nSession health")
            lines.append(healthSummary)
            lines.append("Stability\t" + (stability.score.map { "\($0)/100" } ?? "Unavailable"))
            lines.append(QualityStability.formula)
            lines.append(stability.explanation)
            if confirmedDolbyVision { lines.append("Dolby Vision observed\tConfirmed by codec") }
            lines += timings.map { "\($0.name)\t\($0.value)" }
            lines.append(QualityDiagnostics.timeTo4KHelp)
            lines.append("Bitrates and resolution changes use available playing samples only.")
            lines.append(QualityDiagnostics.durationHelp)
            lines.append(QualityDiagnostics.frameHelp)
            for (name, events) in [("Window transitions", diagnostics.transitions), ("Stream changes", diagnostics.changes)]
                where !events.isEmpty {
                lines.append("\n\(name) (last \(events.count), oldest first)")
                lines += events.map { "\($0.name)\t\($0.detail)" }
            }
            if !resolutions.isEmpty {
                lines.append("\nLast \(resolutions.count) played resolutions (oldest first)")
                lines += resolutions
            }
        }
        if hasMeasurements {
            lines.append("\nRecent samples (oldest first)")
            lines.append("— indicates unavailable data. Frame drops are changes between consecutive playing samples.")
            lines.append("Width (px)\tHeight (px)\tVideo (kbps)\tRebuffering\tFrames dropped")
            for sample in samples {
                let buffering = sample.rebuffering.map { $0 ? "Yes" : "No" } ?? "—"
                let columns = [sample.width.map(String.init), sample.height.map(String.init),
                               sample.videoKbps.map(String.init), buffering, sample.droppedFrames.map(String.init)]
                lines.append(columns.map { $0 ?? "—" }.joined(separator: "\t"))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
