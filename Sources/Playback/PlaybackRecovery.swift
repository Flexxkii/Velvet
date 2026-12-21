/// Detect sustained startup and playback stalls within a single document.
package struct PlaybackRecovery {
    private enum Wait: Equatable { case startup, empty, layout, stalled, loading(Int) }
    private var waitingFor: Wait?
    package private(set) var shouldOfferRetry = false
    package private(set) var shouldOfferPlay = false
    package var permitsAutomaticRetry: Bool { waitingFor == .stalled }
    package var frozenStartup: Bool {
        if case .loading = waitingFor { return shouldOfferRetry }
        return false
    }
    package var guidance: String? {
        guard shouldOfferRetry else { return nil }
        if shouldOfferPlay { return "The video is paused. Try starting it without reloading." }
        switch waitingFor {
        case .loading(let percent): return "Netflix stopped loading at \(percent)%"
        case .layout: return "iNetflix can’t recognize this player layout. Try Netflix’s controls first."
        case .empty, .startup: return "No video yet. Check for a Netflix prompt or Play button before retrying."
        case .stalled, nil: return nil
        }
    }
    private var starting = true
    private var wasActive = false
    private var dismissed = false
    private var previousPosition: Double?
    private var waitingSince: ContinuousClock.Instant?
    private var lastSample: ContinuousClock.Instant?

    package init() {}

    package mutating func observe(state: String?, position: Double?, startupPending: Bool,
                                 unknownLayout: Bool = false, emptyPlayer: Bool = false, loadingPercent: Int? = nil,
                                 now: ContinuousClock.Instant = .now) {
        let active = state == "Playing" || state == "Buffering"
        let pausedAtStart = state == "Paused" && starting && (startupPending || position == 0)
        let position = position.flatMap { active && $0.isFinite && $0 >= 0 ? $0 : nil }
        shouldOfferPlay = false
        if active { wasActive = true }
        else if state == "Paused" || state == "Ended" { wasActive = false }

        // A paused player stays paused even after Netflix fades its controls.
        if state == "Playing" || state == "Ended" || (state == "Paused" && !pausedAtStart) {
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

        let reason: Wait?
        if starting, !unknownLayout, let loadingPercent, (0..<100).contains(loadingPercent),
           state == nil || state == "Buffering" || pausedAtStart {
            reason = .loading(loadingPercent)
            // Require regular fresh samples, never a delayed reply on wake.
            if let lastSample, now - lastSample > .seconds(3) { waitingSince = nil }
        } else if position != nil { reason = .stalled }
        else if state == nil && unknownLayout && (starting || wasActive) { reason = .layout }
        else if starting && ((state == nil && startupPending) || pausedAtStart) { reason = .startup }
        else if state == nil && emptyPlayer && (starting || wasActive) { reason = .empty }
        else { reason = nil }
        lastSample = now
        if waitingFor != reason { waitingSince = nil }
        waitingFor = reason
        guard let reason else {
            waitingSince = nil
            shouldOfferRetry = false
            return
        }
        let since = waitingSince ?? now
        waitingSince = since
        if case .loading = reason {
            shouldOfferRetry = !dismissed && now - since >= .seconds(15)
            return
        }
        let delay: Duration = reason == .stalled ? .seconds(18) : .seconds(25)
        shouldOfferRetry = !dismissed && now - since >= delay
        shouldOfferPlay = shouldOfferRetry && pausedAtStart
    }

    package mutating func dismiss() {
        dismissed = true
        shouldOfferRetry = false
        shouldOfferPlay = false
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
        if let deadline, now - deadline > .seconds(2) { self.deadline = nil }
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
