/// Detect sustained startup and playback stalls within a single document.
package struct PlaybackRecovery {
    package private(set) var shouldOfferRetry = false
    private var starting = true
    private var dismissed = false
    private var previousPosition: Double?
    private var waitingSince: ContinuousClock.Instant?

    package init() {}

    package mutating func observe(state: String?, position: Double?, startupPending: Bool,
                                 now: ContinuousClock.Instant = .now) {
        let active = state == "Playing" || state == "Buffering"
        let position = position.flatMap { active && $0.isFinite && $0 >= 0 ? $0 : nil }

        // A paused player stays paused even after Netflix fades its controls.
        if state == "Playing" || state == "Ended" || (state == "Paused" && !startupPending) {
            starting = false
        }

        // A first measurement or seek starts a fresh interval. Only forward
        // progress between active samples can rearm a dismissed suggestion.
        if position != previousPosition {
            waitingSince = nil
            if let position, let previousPosition, position > previousPosition {
                starting = false
                dismissed = false
            }
        }
        previousPosition = position

        let waitingForPlayer = starting && startupPending && (state == nil || state == "Paused")
        guard waitingForPlayer || position != nil else {
            waitingSince = nil
            shouldOfferRetry = false
            return
        }
        let since = waitingSince ?? now
        waitingSince = since
        let delay: Duration = waitingForPlayer ? .seconds(25) : .seconds(18)
        shouldOfferRetry = !dismissed && now - since >= delay
    }

    package mutating func dismiss() {
        dismissed = true
        shouldOfferRetry = false
    }
}

/// A retry is charged to the watch path, not the WebKit document it reloads.
/// Keep the cap even if the new document immediately stalls again.
package struct RetryBudget {
    package private(set) var path: String?
    package private(set) var attempts = 0
    private var deadline: ContinuousClock.Instant?

    package init() {}

    package mutating func navigate(to path: String?) {
        if self.path != path { attempts = 0 }
        deadline = nil
        self.path = path
    }

    package mutating func charge(limit: Int) -> Bool {
        guard path != nil, attempts < min(3, limit) else { return false }
        attempts += 1
        deadline = nil
        return true
    }

    package enum Decision: Equatable {
        case none, offer, countdown(Int), reload
    }

    package mutating func decide(stalled: Bool, limit: Int, now: ContinuousClock.Instant = .now) -> Decision {
        guard stalled, path != nil else { deadline = nil; return .none }
        guard attempts < min(3, limit) else { deadline = nil; return .offer }
        let target = deadline ?? (now + .seconds(5))
        deadline = target
        if now < target {
            return .countdown(max(1, Int((now.duration(to: target) / .seconds(1)).rounded(.up))))
        }
        attempts += 1
        deadline = nil
        return .reload
    }
}
