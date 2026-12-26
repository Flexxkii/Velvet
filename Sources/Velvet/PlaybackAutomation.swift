import Playback
import SwiftUI

extension PlayerCue {
    var setting: String {
        switch self {
        case .intro: "skipIntros"
        case .recap: "skipRecaps"
        case .next: "advanceEpisodes"
        }
    }

    var action: String {
        switch self {
        case .intro: "Skipping intro"
        case .recap: "Skipping recap"
        case .next: "Starting next episode"
        }
    }
}

struct PlaybackAutomation {
    struct Prompt: Equatable {
        let cue: PlayerCue
        let seconds: Int
    }

    private var countdown: (cue: PlayerCue, start: TimeInterval, last: TimeInterval)?
    private var handled = Set<PlayerCue>()
    private(set) var prompt: Prompt?

    mutating func cancel() {
        if let countdown { handled.insert(countdown.cue) }
        suspend()
    }

    mutating func suspend() {
        countdown = nil
        prompt = nil
    }

    /// One offer per cue and title. Pausing, hiding the app or opening a
    /// sheet interrupts the countdown. A delayed poll must never click on wake.
    mutating func observe(_ cue: PlayerCue?, at now: TimeInterval, allowed: Bool,
                          endsWithEpisode: Bool, defaults: UserDefaults = .standard) -> PlayerCue? {
        guard allowed, let cue, !handled.contains(cue), defaults.bool(forKey: cue.setting),
              !(cue == .next && endsWithEpisode) else {
            countdown = nil
            prompt = nil
            return nil
        }
        if let countdown, countdown.cue == cue, (0...2.5).contains(now - countdown.last),
           (0...4.5).contains(now - countdown.start) {
            self.countdown?.last = now
            let remaining = 3 - Int(now - countdown.start)
            if remaining <= 0 {
                cancel()
                return cue
            }
            prompt = Prompt(cue: cue, seconds: remaining)
        } else {
            countdown = (cue, now, now)
            prompt = Prompt(cue: cue, seconds: 3)
        }
        return nil
    }
}

struct SkipNotice: View {
    let prompt: PlaybackAutomation.Prompt
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Label("\(prompt.cue.action) in \(prompt.seconds)s", systemImage: "forward.end.fill")
                .monospacedDigit()
            Button("Cancel", action: cancel)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .padding(.top, 18)
    }
}
