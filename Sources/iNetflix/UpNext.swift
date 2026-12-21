import SwiftUI

struct QueuePlayback {
    enum Choice { case queue, episode }

    struct Episode: Equatable {
        let title: String
        let artwork: URL?
    }

    struct Offer: Equatable {
        let item: SavedTitle?
        let profile: String?
        let path: String
        let countdown: Int?
        let episode: Episode?
        let primary: Choice
        let watchCredits: Bool
        let queueSeconds: Double?

        var alternate: Choice? {
            guard item != nil, episode != nil else { return nil }
            return primary == .queue ? .episode : .queue
        }

        func name(_ choice: Choice) -> String {
            switch choice {
            case .episode: episode?.title ?? "Next Episode"
            case .queue: item?.name ?? "Queued Title"
            }
        }

        var artwork: URL? { primary == .episode ? episode?.artwork : item?.artwork }

        var detail: String {
            if primary == .episode { return "Next Episode" }
            guard let queueSeconds, queueSeconds > 0 else { return "From Your Queue" }
            let time = Duration.seconds(ceil(queueSeconds / 60) * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
            return "From Queue · \(time) left"
        }
    }

    private(set) var offer: Offer?
    private var start: TimeInterval?
    private var dismissed = false
    private var lastTick: TimeInterval?

    mutating func cancel() {
        dismissed = true
        suspend()
    }

    mutating func suspend() {
        offer = nil
        start = nil
    }

    /// The last 20 seconds are a preview. Only an end card or an actual end
    /// starts the autoplay countdown. Never count background time toward it.
    mutating func observe(path: String, profile: String?, next: SavedTitle?, state: String?,
                          remaining: Double?, postplay: Bool, allowed: Bool, automatic: Bool,
                          now: TimeInterval, episode: Episode? = nil, advanceEpisodes: Bool = false,
                          watchCredits: Bool = false, queueSeconds: Double? = nil) -> Offer? {
        let ended = state == "Ended"
        let item = profile != nil && next?.id != path ? next : nil
        let episode = postplay ? episode : nil
        guard !dismissed, allowed, item != nil || episode != nil,
              ended || (state == "Playing" && (postplay || (0...20).contains(remaining ?? .infinity)))
        else { suspend(); return nil }

        let primary: Choice = item != nil && (automatic || episode == nil || !advanceEpisodes) ? .queue : .episode
        if offer?.profile != profile || offer?.path != path || offer?.item?.id != item?.id ||
            offer?.primary != primary || (primary == .episode && offer?.episode?.title != episode?.title) ||
            !(0...2.5).contains(now - (lastTick ?? now)) { start = nil }
        lastTick = now
        let countdown: Int?
        if (primary == .queue ? automatic : advanceEpisodes) && (ended || postplay) {
            let since = start ?? now
            start = since
            countdown = max(0, 5 - Int(now - since))
        } else {
            start = nil
            countdown = nil
        }
        let value = Offer(item: item, profile: profile, path: path, countdown: countdown,
                          episode: episode, primary: primary, watchCredits: watchCredits,
                          queueSeconds: item == nil ? nil : queueSeconds)
        offer = value
        return countdown == 0 ? value : nil
    }
}

struct QueueNotice: View {
    let offer: QueuePlayback.Offer
    let play: (QueuePlayback.Choice) -> Void
    let watchCredits: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let art = offer.artwork {
                    TitleArt(url: art).frame(width: 92, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(offer.detail).font(.caption).foregroundStyle(.secondary)
                    Text(offer.name(offer.primary)).font(.headline).lineLimit(2)
                }
                Spacer(minLength: 0)
                if let seconds = offer.countdown {
                    ProgressView(value: Double(seconds), total: 5)
                        .progressViewStyle(.circular)
                        .overlay { Text("\(seconds)").font(.caption.bold()).monospacedDigit() }
                        .accessibilityLabel("Playing in \(seconds) seconds")
                }
            }
            if let other = offer.alternate {
                Button { play(other) } label: {
                    Label("\(other == .episode ? "Next Episode" : "From Queue") · \(offer.name(other))",
                          systemImage: other == .episode ? "forward.end.fill" : "text.line.first.and.arrowtriangle.forward")
                        .lineLimit(1)
                }
                .buttonStyle(.link)
            }
            HStack {
                Button("Play Now") { play(offer.primary) }.buttonStyle(.borderedProminent)
                    .accessibilityLabel("Play \(offer.name(offer.primary)) now")
                if offer.watchCredits { Button("Watch Credits", action: watchCredits) }
                Spacer(minLength: 0)
                Button(offer.countdown == nil ? "Dismiss" : "Cancel", action: cancel)
                    .help("Dismiss Up Next and cancel iNetflix autoplay. Netflix may still advance.")
            }
            .controlSize(.small)
        }
        .padding(14).frame(maxWidth: 480)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)).padding(12)
    }
}
