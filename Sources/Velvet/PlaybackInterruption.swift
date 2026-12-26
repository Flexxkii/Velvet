/// Netflix's own Pause button does not go through Browser.transport.
/// Preserve that pause across a missing read or a failed media element.
enum PlaybackIntent {
    case starting, playing, paused

    mutating func observe(state: String?, mediaError: Bool) {
        guard !mediaError else { return }
        switch state {
        case "Playing": self = .playing
        case "Paused" where self != .starting: self = .paused
        case "Ended": self = .paused
        default: break
        }
    }
}

/// Sleep and a network outage can arrive and resolve in either order. Only
/// a previously active video on the same document can be resumed on wake.
struct PlaybackInterruption {
    private struct Target: Equatable {
        let path: String
        let document: Int
    }

    private var target: Target?
    private var wakeDeadline: ContinuousClock.Instant?
    private var disconnected: Target?
    private var failedLoad: Target?
    private var networkDeadline: ContinuousClock.Instant?
    private(set) var sleeping = false

    mutating func lostNetwork(path: String?, document: Int, active: Bool) {
        disconnected = active ? path.map { Target(path: $0, document: document) } : nil
        failedLoad = nil
        networkDeadline = nil
    }

    // Only the offline → online transition can arm a failed navigation.
    // A wake or a WebKit process exit alone is not evidence of reconnection.
    mutating func connected(failedLoadPath: String? = nil, document: Int = 0,
                            now: ContinuousClock.Instant = .now) {
        failedLoad = failedLoadPath.map { Target(path: $0, document: document) }
        networkDeadline = now + .seconds(30)
    }

    func canRetryFailedLoad(path: String, document: Int, now: ContinuousClock.Instant = .now) -> Bool {
        guard !sleeping, let networkDeadline, now < networkDeadline else { return false }
        return failedLoad == Target(path: path, document: document)
    }

    /// Network recovery alone never presses Play. An explicit network error
    /// on the interrupted player can use the normal cancellable retry budget.
    mutating func canRetryNetworkError(path: String, document: Int, state: String?, networkError: Bool,
                                       now: ContinuousClock.Instant = .now) -> Bool {
        guard disconnected == Target(path: path, document: document) else { return false }
        if !networkError && (state == "Paused" || state == "Ended" || (state == "Playing" && networkDeadline != nil)) {
            disconnected = nil
        }
        guard let networkDeadline, now < networkDeadline, !sleeping else { return false }
        return networkError && disconnected != nil
    }

    mutating func sleep(path: String?, document: Int, playing: Bool) {
        sleeping = true
        target = playing ? path.map { Target(path: $0, document: document) } : nil
        wakeDeadline = nil
    }

    mutating func wake(now: ContinuousClock.Instant = .now) {
        guard sleeping else { return }
        sleeping = false
        wakeDeadline = now + .seconds(15)
    }

    mutating func cancel() {
        target = nil
        wakeDeadline = nil
        disconnected = nil
        failedLoad = nil
        networkDeadline = nil
    }

    mutating func shouldResume(path: String, document: Int, state: String?, online: Bool, allowed: Bool,
                               now: ContinuousClock.Instant = .now) -> Bool {
        guard !sleeping, let wakeDeadline else { return false }
        guard allowed, now < wakeDeadline, target == Target(path: path, document: document) else {
            self.wakeDeadline = nil
            return false
        }
        // Buffered media may already have resumed without a connection.
        // A later user pause must survive the eventual reconnect.
        guard let state, online || state == "Playing" || state == "Ended" else { return false }
        self.wakeDeadline = nil
        return online && state == "Paused"
    }
}
