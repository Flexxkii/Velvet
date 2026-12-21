import Foundation
import WebKit

enum QualityWindow: String, Equatable {
    case window = "Window"
    case mini = "Mini Player"
    case cinema = "Cinema Mode"
    case fullscreen = "Full Screen"
    case video = "Video Full Screen"
    case minimized = "Minimized"

    @MainActor init(controls: WindowControls, browser: Browser) {
        if controls.minimized { self = .minimized }
        else if browser.fullscreenState != .notInFullscreen { self = .video }
        else if controls.miniPlayer { self = .mini }
        else if controls.cinemaMode { self = .cinema }
        else if controls.fullScreen { self = .fullscreen }
        else { self = .window }
    }
}

/// Keep only typed measurements in events. The transient position is used
/// exclusively to spot a seek that began and ended between polls.
struct QualityDiagnostics: Equatable {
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

    private struct Poll: Equatable {
        let mode: QualityWindow
        let quality: String
        let playing: Bool
        let seeking: Bool
        let position: Double?
        let rate: Double
        let frames: FrameCounts?
        let uhd: Bool?
        let dolbyVision: Bool?

        init(_ reading: Reading, window: QualityWindow, playing: Bool) {
            mode = window
            quality = reading.overlayQuality ?? "Unavailable"
            self.playing = playing
            seeking = reading.seeking
            position = reading.position
            rate = reading.rate ?? 1
            frames = reading.frames
            uhd = reading.resolution == nil ? nil : reading.is4K
            dolbyVision = reading.knownCodec == nil ? nil : reading.stats?.isDolbyVision
        }

        func seek(since previous: Poll, seconds: TimeInterval) -> Bool {
            if seeking || previous.seeking { return true }
            guard previous.playing, playing, let start = previous.position, let position else { return false }
            let maximum = seconds * max(previous.rate, rate) + 2
            return position < start - 1 || position - start > maximum
        }
    }

    private var previous: Poll?
    private var lastResolution: String?
    private var lastBitrate: Int?
    private var sequence = 0
    private(set) var playbackFrames = FrameTotals()
    private(set) var seekFrames = FrameTotals()
    private(set) var fourKSeconds: TimeInterval?
    private(set) var dolbySeconds: TimeInterval?
    private(set) var bitrateChanges = 0
    private(set) var changes: [Event] = []
    private(set) var transitions: [Event] = []

    /// Require both ends of a short interval to confirm a format. This
    /// leaves unknown time uncounted when the diagnostics overlay closes.
    mutating func observe(_ reading: Reading, window: QualityWindow, playing: Bool,
                          interval: TimeInterval?) -> (drops: Int?, seek: Bool) {
        let poll = Poll(reading, window: window, playing: playing)
        defer { previous = poll }
        if playing {
            if let resolution = reading.resolution {
                if let lastResolution, resolution != lastResolution {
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
        guard let previous else { return (nil, false) }
        let seek = interval.map { poll.seek(since: previous, seconds: $0) } ?? false
        let active = poll.playing && previous.playing
        var drops: Int?
        if let interval, interval > 0 {
            if active && !seek {
                if let start = previous.uhd, let end = poll.uhd, start == end {
                    fourKSeconds = (fourKSeconds ?? 0) + (end ? interval : 0)
                }
                if let start = previous.dolbyVision, let end = poll.dolbyVision, start == end {
                    dolbySeconds = (dolbySeconds ?? 0) + (end ? interval : 0)
                }
            }
            if active || seek, let before = previous.frames, let after = poll.frames,
               before.source == after.source, after.total > before.total {
                let frames = after.total - before.total
                let delta = after.dropped - before.dropped
                if (0...frames).contains(delta) {
                    drops = delta
                    if seek { seekFrames.add(drops: delta, frames: frames) }
                    else { playbackFrames.add(drops: delta, frames: frames) }
                }
            }
        }
        if previous.mode != poll.mode {
            let frameSummary = drops.map { "\($0.formatted()) dropped frames" } ?? "Frame delta unavailable"
            let detail = "\(previous.quality) → \(poll.quality) · \(frameSummary)"
            sequence += 1
            if transitions.count == QualityHistory.capacity { transitions.removeFirst() }
            transitions.append(Event(id: sequence, name: "\(previous.mode.rawValue) → \(poll.mode.rawValue)", detail: detail))
        }
        return (seek ? nil : drops, seek)
    }

    private mutating func change(_ name: String, _ detail: String) {
        sequence += 1
        if changes.count == QualityHistory.capacity { changes.removeFirst() }
        changes.append(Event(id: sequence, name: name, detail: detail))
    }

    static let durationHelp = "Format times count consecutive playing samples with matching evidence. Pauses, seeks and gaps leave time uncounted. Missing codecs prevent format confirmation."
    static let frameHelp = "Frame totals need matching counters on consecutive polls. Seek intervals include player-reported seeks and large timeline jumps. Brief seeks can go undetected."
}
