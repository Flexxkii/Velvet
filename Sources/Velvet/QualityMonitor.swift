import Foundation

/// One verdict per comparable poll. Count overlapping problems only once.
struct QualityStability: Equatable {
    static let formula = "Stability is the percentage of checks that passed. Each rebuffer sample or pair of consecutive video widths during playback counts as one check."

    private(set) var checks = 0
    private(set) var buffering = 0
    private(set) var widthDrops = 0
    private(set) var frameDrops = 0
    private(set) var frameChecks = 0
    var passed: Int { checks - buffering - widthDrops - frameDrops }

    var score: Int? {
        guard checks >= 10 else { return nil }
        return Int((100 * Double(passed) / Double(checks)).rounded())
    }

    mutating func record(_ sample: QualityHistory.Sample, after prior: QualityHistory.Sample?) {
        if sample.rebuffering == true {
            buffering += 1
        } else {
            guard let width = sample.width, let previous = prior?.width else { return }
            if sample.droppedFrames != nil { frameChecks += 1 }
            if width < previous { widthDrops += 1 }
            else if let dropped = sample.droppedFrames, dropped > 0 { frameDrops += 1 }
        }
        checks += 1
    }

    var explanation: String {
        guard score != nil else { return "Stability needs 10 checks. \(checks) collected so far." }
        return "\(passed.formatted()) of \(checks.formatted()) checks passed. " +
            "Each failed check counts once for buffering (\(buffering.formatted())), lower width (\(widthDrops.formatted())) " +
            "or dropped frames (\(frameDrops.formatted())). Frame data covered \(frameChecks.formatted()) checks."
    }
}

/// Establish a stable baseline before considering a drop. Only a sustained
/// recovery or a fresh run of playback can arm another notice.
struct QualityDropMonitor: Equatable {
    private var baseline: Int?
    private var candidate: Int?
    private var candidateSince: TimeInterval = 0
    private var lowSince: TimeInterval?
    private var announced = false
    private(set) var notice: String?

    mutating func record(width: Int?, at now: TimeInterval) {
        notice = nil
        guard let width else { self = QualityDropMonitor(); return }
        if let baseline, Double(width) <= Double(baseline) * 0.75 {
            candidate = nil
            guard let lowSince else { lowSince = now; return }
            if !announced && now - lowSince >= 10 {
                notice = "Video width fell from \(baseline.formatted()) to \(width.formatted()) px"
                announced = true
            }
            return
        }
        lowSince = nil
        if width != candidate {
            candidate = width
            candidateSince = now
        } else if now - candidateSince >= 10 {
            baseline = width
            announced = false
        }
    }
}

enum QualityRange: Int, CaseIterable {
    case minute = 1, fiveMinutes = 5, fifteenMinutes = 15
}

/// Sixty equal time bins. Missing data stays absent. Use the lowest width
/// and bitrate, any rebuffer and the highest one-poll drop count per bin.
struct QualityTrend {
    let range: QualityRange
    private(set) var widths = [Int?](repeating: nil, count: 60)
    private(set) var bitrates = [Int?](repeating: nil, count: 60)
    private(set) var buffering = [Int?](repeating: nil, count: 60)
    private(set) var drops = [Int?](repeating: nil, count: 60)

    init(_ samples: [QualityHistory.Sample], range: QualityRange) {
        self.range = range
        guard let now = samples.last?.time else { return }
        let step = Double(range.rawValue)
        for sample in samples.reversed() {
            let age = now - sample.time
            guard age >= 0, age < step * 60 else { break }
            let i = 59 - Int(age / step)
            if let width = sample.width { widths[i] = min(width, widths[i] ?? width) }
            if let bitrate = sample.videoKbps { bitrates[i] = min(bitrate, bitrates[i] ?? bitrate) }
            if let stall = sample.rebuffering { buffering[i] = stall ? 1 : (buffering[i] ?? 0) }
            if let dropped = sample.droppedFrames { drops[i] = max(dropped, drops[i] ?? dropped) }
        }
    }

    static func index(at x: Double, width: Double) -> Int? {
        guard width.isFinite, width > 0, x.isFinite else { return nil }
        return min(59, Int(min(1, max(0, x / width)) * 60))
    }

    func intervalLabel(at index: Int) -> String {
        let duration = range.rawValue
        let lower = (59 - index) * duration
        return "\(lower)–\(lower + duration) s ago"
    }

    static func value(_ sample: Int?, unit: String?) -> String {
        guard let sample else { return "No data" }
        guard let unit else { return sample == 1 ? "Yes" : "No" }
        return "\(sample.formatted()) \(unit)"
    }
}
