import SwiftUI

@MainActor
final class SleepTimer: ObservableObject {
    @Published private(set) var remainingMinutes: Int?
    @Published private(set) var endsWithEpisode = false
    @Published private(set) var canStart = false
    var onExpire: (@MainActor () -> Void)?

    private let now: () -> ContinuousClock.Instant
    private let quitIfRequested: () -> Void
    private var countdown: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    private var path: String?
    private var nearCredits = false
    private var episodeMinutes: Int?
    private var nextEpisode: (previous: String, until: ContinuousClock.Instant)?

    // Published minutes can be stale during wake. Check the deadline again
    // at dispatch, including while waiting to catch a Netflix transition.
    var permitsAdvance: Bool {
        !endsWithEpisode && nextEpisode == nil && (deadline.map { $0 - now() > .seconds(60) } ?? true)
    }

    init(now: @escaping () -> ContinuousClock.Instant = { .now },
         quitIfRequested: @escaping @MainActor () -> Void = {
             if UserDefaults.standard.bool(forKey: "quitAfterSleepTimer") { NSApp.terminate(nil) }
         }) {
        self.now = now
        self.quitIfRequested = quitIfRequested
    }

    isolated deinit { countdown?.cancel() }

    func start(minutes: Int) {
        guard canStart, minutes > 0 else { return }
        cancel()
        deadline = now() + .seconds(60 * minutes)
        tick()
    }

    var canExtend: Bool {
        guard let deadline else { return false }
        return deadline > now()
    }

    func addFifteenMinutes() {
        guard let deadline else { return }
        guard deadline > now() else { expire(); return }
        countdown?.cancel()
        self.deadline = deadline + .seconds(15 * 60)
        tick()
    }

    private func tick() {
        guard let deadline else { return }
        let seconds = now().duration(to: deadline) / .seconds(1)
        guard seconds > 0 else {
            expire()
            return
        }
        let minutes = Int(ceil(seconds / 60))
        remainingMinutes = minutes
        // Wake only when the displayed minute changes. ContinuousClock includes sleep.
        let next = deadline - .seconds(60 * (minutes - 1))
        countdown = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.tick()
        }
    }

    func endAfterEpisode() {
        guard canStart else { return }
        cancel()
        endsWithEpisode = true
        remainingMinutes = episodeMinutes
    }

    func cancel() {
        countdown?.cancel()
        countdown = nil
        deadline = nil
        nextEpisode = nil
        remainingMinutes = nil
        endsWithEpisode = false
    }

    private func expire() {
        cancel()
        guard path != nil, let onExpire else { return }
        onExpire()
        quitIfRequested()
    }

    func observe(path: String?, state: String? = nil, position: Double? = nil, duration: Double? = nil,
                 postplay: Bool = false) {
        let previous = self.path
        self.path = path
        let available = path != nil && state != "Ended"
        if canStart != available { canStart = available }
        guard let path else {
            nearCredits = false
            episodeMinutes = nil
            nextEpisode = nil
            if endsWithEpisode { cancel() }
            return
        }
        if let deadline, now() >= deadline {
            expire()
            return
        }

        if endsWithEpisode, let previous, previous != path {
            // Netflix can advance during the credits without reporting Ended.
            // A manual switch is indistinguishable here, so never quit on navigation.
            cancel()
            if nearCredits { nextEpisode = (previous, now() + .seconds(30)) }
        }
        if previous != path {
            nearCredits = false
            episodeMinutes = nil
        }
        if state == "Ended", endsWithEpisode {
            expire()
            nextEpisode = (path, now() + .seconds(30))
        }
        if let pending = nextEpisode {
            if now() >= pending.until || (previous != path && previous != pending.previous) {
                nextEpisode = nil
            } else if state == "Playing" {
                nextEpisode = nil
                if path != pending.previous { onExpire?() }
            }
        }
        if postplay { nearCredits = true }
        if let position, let duration, duration > 0 {
            episodeMinutes = Int(exactly: ceil(max(0, duration - position) / 60))
            if endsWithEpisode, remainingMinutes != episodeMinutes { remainingMinutes = episodeMinutes }
            nearCredits = postplay || ((state == "Playing" || state == "Buffering")
                && position >= duration - min(300, duration * 0.15))
        }
    }
}

struct SleepTimerMenu: View {
    @ObservedObject var timer: SleepTimer
    @AppStorage("quitAfterSleepTimer") private var quitAfterSleepTimer = false

    private var title: String {
        let label = timer.endsWithEpisode ? "Sleep Timer — End of Episode" : "Sleep Timer"
        guard let minutes = timer.remainingMinutes else { return label }
        return "\(label) (\(minutes) min left)"
    }

    var body: some View {
        Menu(title) {
            ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                Button("\(minutes) Minutes") { timer.start(minutes: minutes) }
                    .disabled(!timer.canStart)
            }
            Button("End of Current Episode", action: timer.endAfterEpisode)
                .disabled(!timer.canStart)
            Divider()
            if timer.canExtend {
                Button("Add 15 Minutes", action: timer.addFifteenMinutes)
            }
            Toggle("Quit After Sleep Timer", isOn: $quitAfterSleepTimer)
            if timer.endsWithEpisode || timer.remainingMinutes != nil {
                Button("Cancel Sleep Timer", action: timer.cancel)
            }
        }
    }
}
