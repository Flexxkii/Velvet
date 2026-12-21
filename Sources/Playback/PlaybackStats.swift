/// A snapshot of the user-visible playback overlay, without session or title identifiers.
public struct PlaybackStats: Equatable, Sendable {
    public private(set) var width: Int?
    public private(set) var height: Int?
    public private(set) var videoKbps: Int?
    public private(set) var codec: String?
    public private(set) var audioKbps: Int?
    public private(set) var audioCodec: String?
    public private(set) var audioChannels: String?
    public private(set) var hdrSupported: Bool?
    public private(set) var renderingState: String?
    public private(set) var frameRate: Double?
    public private(set) var droppedFrames: Int?
    public private(set) var totalFrames: Int?

    public var isPlaying: Bool? { renderingState.map { $0 == "Playing" } }

    /// Cinematic crops can have fewer than 2160 lines at full UHD width.
    public var is4K: Bool {
        (width ?? 0) >= 3840 && (height ?? 0) > 0
    }

    public var isDolbyVision: Bool {
        guard let codec else { return false }
        return codec.lowercased().wholeMatch(of: /(?:dvhe|dvh1|dvav|dva1|dav1)(?:\.[0-9]{1,2}){0,2}/) != nil
    }

    public var droppedFrameFraction: Double? {
        guard let droppedFrames, let totalFrames, totalFrames > 0, droppedFrames <= totalFrames else { return nil }
        return Double(droppedFrames) / Double(totalFrames)
    }

    public init?(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline) {
            if let match = line.wholeMatch(of: #/\s*Playing bitrate \(a/v\):\s*(\d+)\s*/\s*(\d+)(?:\s*\((\d+)x(\d+)\))?\s*/#) {
                audioKbps = Int(match.1)
                videoKbps = Int(match.2)
                width = match.3.flatMap { Int($0) }
                height = match.4.flatMap { Int($0) }
            } else if let match = line.prefixMatch(of: #/\s*Video Track:\s*Codec:\s*video/[\w.+-]+;\s*codecs="?([\w.-]+)"?(?:\s|$)/#) {
                codec = String(match.1)
            } else if let match = line.wholeMatch(of: #/\s*Audio Track:\s*Codec:\s*(?:audio/[\w.+-]+;\s*codecs=)?"?([\w.-]{1,32})"?(?:\s+Channels:\s*([0-9]{1,2}(?:\.[0-9])?))?\s*/#) {
                audioCodec = String(match.1)
                audioChannels = match.2.map(String.init)
            } else if let match = line.prefixMatch(of: /\s*HDR support:\s*(true|false)\b/) {
                hdrSupported = match.1 == "true"
            } else if let match = line.wholeMatch(of: /\s*Rendering state:\s*(Playing|Paused|Buffering|Stopped|Ended)\s*/) {
                renderingState = String(match.1)
            } else if let match = line.wholeMatch(of: /\s*Framerate:\s*(\d+(?:\.\d+)?)\s*/),
                      let fps = Double(match.1), fps.isFinite {
                frameRate = fps
            } else if let match = line.wholeMatch(of: /\s*Total Frames:\s*(\d+)\s*/) {
                totalFrames = Int(match.1)
            } else if let match = line.wholeMatch(of: /\s*Total Dropped Frames:\s*(\d+)\s*/) {
                droppedFrames = Int(match.1)
            }
        }
        if videoKbps == nil && codec == nil && audioCodec == nil && hdrSupported == nil && renderingState == nil
            && frameRate == nil && totalFrames == nil && droppedFrames == nil {
            return nil
        }
    }
}
