/// A snapshot of the user-visible playback overlay, without session or title identifiers.
public struct PlaybackStats: Equatable, Sendable {
    public private(set) var width: Int?
    public private(set) var height: Int?
    public private(set) var videoKbps: Int?
    public private(set) var codec: String?
    public private(set) var hdrSupported: Bool?
    public private(set) var isPlaying: Bool?

    /// Cinematic crops can have fewer than 2160 lines at full UHD width.
    public var is4K: Bool {
        (width ?? 0) >= 3840 && (height ?? 0) > 0
    }

    public var isDolbyVision: Bool {
        guard let codec else { return false }
        return codec.lowercased().starts(with: /(?:dvhe|dvh1|dvav|dva1|dav1)(?:\.|$)/)
    }

    public init?(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline) {
            if let match = line.wholeMatch(of: #/\s*Playing bitrate \(a/v\):\s*\d+\s*/\s*(\d+)(?:\s*\((\d+)x(\d+)\))?\s*/#) {
                videoKbps = Int(match.1)
                width = match.2.flatMap { Int($0) }
                height = match.3.flatMap { Int($0) }
            } else if let match = line.prefixMatch(of: #/\s*Video Track:\s*Codec:\s*video/[\w.+-]+;\s*codecs="?([\w.-]+)"?(?:\s|$)/#) {
                codec = String(match.1)
            } else if let match = line.prefixMatch(of: /\s*HDR support:\s*(true|false)\b/) {
                hdrSupported = match.1 == "true"
            } else if let match = line.wholeMatch(of: /\s*Rendering state:\s*(Playing|Paused|Buffering|Stopped|Ended)\s*/) {
                isPlaying = match.1 == "Playing"
            }
        }
        if videoKbps == nil && codec == nil && hdrSupported == nil && isPlaying == nil {
            return nil
        }
    }
}
