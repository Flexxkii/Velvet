import Foundation
import WebKit

enum QualityWindow: String, Equatable {
    case window = "Window"
    case embedded = "Library Player"
    case mini = "Mini Player"
    case cinema = "Cinema Mode"
    case fullscreen = "Full Screen"
    case video = "Video Full Screen"
    case minimized = "Minimized"

    @MainActor init(controls: WindowControls, browser: Browser) {
        if controls.minimized { self = .minimized }
        else if browser.fullscreenState != .notInFullscreen { self = .video }
        else if browser.embeddedPlayer { self = .embedded }
        else if controls.miniPlayer { self = .mini }
        else if controls.cinemaMode { self = .cinema }
        else if controls.fullScreen { self = .fullscreen }
        else { self = .window }
    }
}

/// Keep only typed measurements in events. The transient position is used
/// exclusively to spot a seek that began and ended between polls.
struct QualityDiagnostics: Equatable {
    /// Resolution evidence and codec evidence can cover different parts of
    /// the session. A change between two polls has no known transition time.
    struct Share: Equatable {
        private(set) var confirmed: TimeInterval = 0
        private(set) var measured: TimeInterval = 0
        private(set) var unknown: TimeInterval = 0

        var fraction: Double? { measured > 0 ? confirmed / measured : nil }
        var percent: String {
            fraction?.formatted(.percent.precision(.fractionLength(0...1))) ?? "Unknown"
        }

        mutating func add(_ seconds: TimeInterval, from start: Bool?, to end: Bool?) {
            guard let start, start == end else { unknown += seconds; return }
            measured += seconds
            if start { confirmed += seconds }
        }
    }

    struct FrameTotals: Equatable {
        private(set) var dropped = 0
        private(set) var total = 0
        var summary: String {
            total > 0 ? "\(dropped.formatted()) of \(total.formatted())" : "Unavailable"
        }

        mutating func add(drops: Int, frames: Int) {
            guard frames <= Int.max - total else { return }
            total += frames
            dropped += drops
        }
    }

    struct Event: Equatable, Identifiable {
        let id: Int
        let name: String
        let detail: String
    }

    enum Interval {
        case continuous, seek, replacement, gap
    }

    private struct Poll: Equatable {
        let mode: QualityWindow
        let quality: String
        let playing: Bool
        let seeking: Bool
        let lastVideoGeneration: UInt64?
        let seekSequence: UInt64?
        let position: Double?
        let rate: Double
        let frames: FrameCounts?
        let uhd: Bool?
        let dolbyVision: Bool?

        init(_ reading: Reading, window: QualityWindow, playing: Bool, previous: Poll?) {
            mode = window
            quality = reading.overlayQuality ?? "Unavailable"
            self.playing = playing
            seeking = reading.seeking
            // Netflix may remove the old element one poll before mounting
            // the next. Keep only its generation across that missing sample.
            lastVideoGeneration = reading.videoGeneration ?? previous?.lastVideoGeneration
            seekSequence = reading.seekSequence
            position = reading.position
            rate = reading.rate ?? 1
            frames = reading.frames
            uhd = reading.resolution == nil ? nil : reading.is4K
            dolbyVision = reading.knownCodec == nil ? nil : reading.stats?.isDolbyVision
        }

        func classify(since previous: Poll, seconds: TimeInterval?) -> Interval {
            if let lastVideoGeneration, let initial = previous.lastVideoGeneration, lastVideoGeneration != initial {
                return .replacement
            }
            if let seekSequence, let initial = previous.seekSequence, seekSequence < initial { return .replacement }
            guard let seconds, seconds > 0, seconds <= 2.5 else { return .gap }
            if seeking || previous.seeking { return .seek }
            if let seekSequence, let initial = previous.seekSequence, seekSequence > initial { return .seek }
            guard previous.playing, playing, let start = previous.position, let position else { return .continuous }
            let maximum = seconds * max(previous.rate, rate) + 2
            return position < start - 1 || position - start > maximum ? .seek : .continuous
        }
    }

    private var previous: Poll?
    private var pendingFrames: FrameCounts?
    private var lastResolution: String?
    private var lastBitrate: Int?
    private var sequence = 0
    private(set) var playbackFrames = FrameTotals()
    private(set) var seekFrames = FrameTotals()
    private(set) var fourK = Share()
    private(set) var dolby = Share()
    var fourKSeconds: TimeInterval? { fourK.measured > 0 ? fourK.confirmed : nil }
    var dolbySeconds: TimeInterval? { dolby.measured > 0 ? dolby.confirmed : nil }
    private(set) var bitrateChanges = 0
    private(set) var resolutionChanges = 0
    private(set) var changes: [Event] = []
    private(set) var transitions: [Event] = []

    /// Require both ends of a short interval to confirm a format. This
    /// leaves unknown time uncounted when the diagnostics overlay closes.
    mutating func observe(_ reading: Reading, window: QualityWindow, playing: Bool,
                          interval seconds: TimeInterval?) -> (drops: Int?, interval: Interval) {
        let poll = Poll(reading, window: window, playing: playing, previous: previous)
        let interval = previous.map { poll.classify(since: $0, seconds: seconds) } ?? .gap
        defer { previous = poll }
        if interval == .replacement {
            lastResolution = nil
            lastBitrate = nil
        }
        if playing {
            if let resolution = reading.resolution {
                if let lastResolution, resolution != lastResolution {
                    resolutionChanges += 1
                    change("Resolution", "\(lastResolution) → \(resolution)")
                }
                lastResolution = resolution
            }
            if let kbps = reading.stats?.videoKbps {
                if let lastBitrate, kbps != lastBitrate {
                    bitrateChanges += 1
                    change("Bitrate", "\(lastBitrate.formatted()) → \(kbps.formatted()) kbps")
                }
                lastBitrate = kbps
            }
        }
        guard let previous else { return (nil, interval) }
        if interval == .continuous, poll.playing, previous.playing, let seconds {
            fourK.add(seconds, from: previous.uhd, to: poll.uhd)
            dolby.add(seconds, from: previous.dolbyVision, to: poll.dolbyVision)
        }
        let drops = recordFrames(from: previous, to: poll, interval: interval)
        if previous.mode != poll.mode {
            let frameSummary = drops.map { "\($0.formatted()) dropped frames" } ?? "Frame delta unavailable"
            let detail = "\(previous.quality) → \(poll.quality) · \(frameSummary)"
            sequence += 1
            if transitions.count == QualityHistory.capacity { transitions.removeFirst() }
            transitions.append(Event(id: sequence, name: "\(previous.mode.rawValue) → \(poll.mode.rawValue)", detail: detail))
        }
        return (interval == .seek ? nil : drops, interval)
    }

    private mutating func recordFrames(from previous: Poll, to poll: Poll, interval: Interval) -> Int? {
        // A dropped count can advance before the total. Carry that baseline
        // only through continuous playback, never into a seek or another video.
        let pending = pendingFrames
        pendingFrames = nil
        let playing = interval == .continuous && previous.playing && poll.playing
        guard playing || (interval == .seek && pending == nil),
              let latest = previous.frames, let after = poll.frames,
              latest.source == after.source, after.total >= latest.total, after.dropped >= latest.dropped
        else { return nil }
        let before = pending ?? latest
        let frames = after.total - before.total
        let drops = after.dropped - before.dropped
        guard frames > 0 else {
            if playing && drops > 0 { pendingFrames = before }
            return nil
        }
        guard drops <= frames else { return nil }
        if playing { playbackFrames.add(drops: drops, frames: frames) }
        else { seekFrames.add(drops: drops, frames: frames) }
        return drops
    }

    private mutating func change(_ name: String, _ detail: String) {
        sequence += 1
        if changes.count == QualityHistory.capacity { changes.removeFirst() }
        changes.append(Event(id: sequence, name: name, detail: detail))
    }

    static let timeTo4KHelp = "Time to 4K starts at first playback and includes rebuffering. Pauses, seeks, gaps and video replacements are excluded."
    static let durationHelp = "Each percentage divides confirmed seconds by measured seconds for that format. Missing or changing evidence counts as unknown. Pauses, seeks and gaps are excluded."
    static let frameHelp = "The cumulative counter includes startup, seeks and gaps. Playback and seek rows count only comparable intervals from the same source."
}
