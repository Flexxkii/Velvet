import Foundation
import Playback

struct Reading: Equatable {
    let stats: PlaybackStats?
    let width: Int?
    let height: Int?
    let state: String?
    let playingVideo: Bool
    let title: String?
    let position: Double?
    let duration: Double?
    let rate: Double?

    init(_ data: [String: String] = [:]) {
        stats = data["report"].flatMap(PlaybackStats.init)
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

    var quality: String? {
        guard let width, let height, resolution != nil else { return nil }
        return width >= 3840 ? "4K" : "\(height)p"
    }

    // Both the panel and Copy use typed fields. Never include the raw report,
    // title, timeline, arbitrary codec strings or other page metadata.
    var measurements: [(name: String, value: String)] {
        guard let stats else { return [] }
        var rows: [(String, String)] = []
        if stats.isDolbyVision { rows.append(("Format", "Dolby Vision")) }
        if let codec = stats.codec,
           stats.isDolbyVision || codec.lowercased().wholeMatch(of: /(?:avc[13]|av01|hvc1|hev1|vp0?9)(?:\.[0-9a-fhlm]{1,8}){0,10}/) != nil {
            rows.append(("Video codec", codec))
        }
        if let kbps = stats.videoKbps {
            let mbps = (Double(kbps) / 1000).formatted(.number.precision(.fractionLength(0...3)))
            rows.append(("Video bitrate", "\(mbps) Mbps"))
        }
        if let fps = stats.frameRate { rows.append(("Frame rate", "\(fps.formatted()) fps")) }
        if let dropped = stats.droppedFrames, let total = stats.totalFrames, total > 0 {
            var value = "\(dropped.formatted()) of \(total.formatted())"
            if let fraction = stats.droppedFrameFraction {
                let belowPrecision = fraction > 0 && fraction < 0.0001
                let percent = (belowPrecision ? 0.0001 : fraction).formatted(.percent.precision(.fractionLength(0...2)))
                value += belowPrecision ? " (<\(percent))" : " (\(percent))"
            }
            rows.append(("Dropped frames", value))
        }
        if let hdr = stats.hdrSupported { rows.append(("HDR support", hdr ? "Enabled" : "Disabled")) }
        if let audio = stats.audioCodec,
           audio.lowercased().wholeMatch(of: /(?:mp4a(?:\.[0-9a-f]{1,3}){0,2}|ec-3|ac-3|ac-4|opus|flac|aac|eac3|vorbis)/) != nil {
            rows.append(("Audio codec", audio + (stats.audioChannels.map { " · \($0) ch" } ?? "")))
        }
        if let kbps = stats.audioKbps { rows.append(("Audio bitrate", "\(kbps.formatted()) kbps")) }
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
        let width: Int?
        let videoKbps: Int?
    }

    static let capacity = 60
    private(set) var samples: [Sample] = []

    mutating func record(_ reading: Reading) {
        if samples.count == Self.capacity { samples.removeFirst() }
        samples.append(Sample(width: reading.resolution == nil ? nil : reading.width,
                              videoKbps: reading.stats?.videoKbps))
    }
}
