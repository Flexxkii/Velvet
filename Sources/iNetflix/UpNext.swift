import SwiftUI

struct QueuePlayback {
    struct Offer: Equatable {
        let item: SavedTitle
        let profile: String
        let path: String
        let countdown: Int?
    }

    private(set) var offer: Offer?
    private var start: TimeInterval?
    private var dismissed = false
    private var lastTick: TimeInterval?

    mutating func cancel() {
        dismissed = true
        offer = nil
        start = nil
    }

    /// The last 20 seconds are a preview. Only an end card or an actual end
    /// starts the autoplay countdown. Never count background time toward it.
    mutating func observe(path: String, profile: String?, next: SavedTitle?, state: String?,
                          remaining: Double?, postplay: Bool, allowed: Bool, automatic: Bool,
                          now: TimeInterval) -> Offer? {
        let ended = state == "Ended"
        guard !dismissed, allowed, let profile, let next, next.id != path,
              ended || (state == "Playing" && (postplay || (0...20).contains(remaining ?? .infinity)))
        else { offer = nil; start = nil; return nil }

        if offer?.profile != profile || offer?.path != path || offer?.item.id != next.id ||
            !(0...2.5).contains(now - (lastTick ?? now)) { start = nil }
        lastTick = now
        let countdown: Int?
        if automatic && (ended || postplay) {
            let since = start ?? now
            start = since
            countdown = max(0, 5 - Int(now - since))
        } else {
            start = nil
            countdown = nil
        }
        let value = Offer(item: next, profile: profile, path: path, countdown: countdown)
        offer = value
        return countdown == 0 ? value : nil
    }
}

struct QueueNotice: View {
    let offer: QueuePlayback.Offer
    let play: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let art = offer.item.artwork {
                TitleArt(url: art).frame(width: 84, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(offer.countdown.map { "Up Next in \($0)s" } ?? "Up Next")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Text(offer.item.name).font(.headline).lineLimit(2)
                if let seconds = offer.countdown {
                    ProgressView(value: Double(seconds), total: 5).controlSize(.small)
                        .accessibilityLabel("Time until playback")
                }
            }
            Button("Play Now", action: play).buttonStyle(.borderedProminent)
            Button("Cancel", action: cancel)
        }
        .padding(14).frame(maxWidth: 540)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)).padding(16)
    }
}
