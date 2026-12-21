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
    private var networkDeadline: ContinuousClock.Instant?
    private(set) var sleeping = false

    mutating func lostNetwork(path: String?, document: Int, active: Bool) {
        disconnected = active ? path.map { Target(path: $0, document: document) } : nil
        networkDeadline = nil
    }

    mutating func connected(now: ContinuousClock.Instant = .now) {
        networkDeadline = now + .seconds(30)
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
        networkDeadline = nil
    }

    mutating func shouldResume(path: String, document: Int, state: String?, online: Bool, allowed: Bool,
                               now: ContinuousClock.Instant = .now) -> Bool {
        guard !sleeping, let wakeDeadline else { return false }
        guard allowed, now < wakeDeadline, target == Target(path: path, document: document) else {
            self.wakeDeadline = nil
            return false
        }
        guard online, let state else { return false }
        self.wakeDeadline = nil
        return state == "Paused"
    }
}
