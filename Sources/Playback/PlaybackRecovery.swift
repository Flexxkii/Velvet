/// Tracks one watch navigation. A retry is always the viewer's choice.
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
