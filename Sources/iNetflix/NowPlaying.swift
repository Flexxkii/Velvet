import MediaPlayer

enum TransportCommand: String, Sendable {
    case play, pause, toggle, backward, forward, volumeUp, volumeDown, mute
}

@MainActor
final class NowPlaying {
    private let output: any NowPlayingOutput
    private var published: Item?
    private var command: (@MainActor (TransportCommand) -> Void)?
    private var session = 0

    init(output: any NowPlayingOutput = SystemNowPlayingOutput()) {
        self.output = output
    }

    isolated deinit { clear() }

    func update(title: String, position: Double?, duration: Double?, rate: Double?, state: String,
                command: @escaping @MainActor (TransportCommand) -> Void) {
        guard ["Playing", "Paused", "Buffering"].contains(state) else {
            clear()
            return
        }
        self.command = command
        if published == nil {
            output.begin { [weak self, session] action in
                // A media key queued before navigation must not reach the next title.
                guard let self, self.session == session else { return }
                self.command?(action)
            }
        }

        let length = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let elapsed = position.flatMap { $0.isFinite ? min(max(0, $0), length ?? .infinity) : nil }
        let speed = rate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
        let item = Item(title: title, duration: length, position: elapsed,
                        rate: state == "Playing" ? speed : 0,
                        playback: state == "Paused" ? .paused : .playing)
        if published?.matches(item) == true { return }
        published = item
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: item.rate
        ]
        info[MPMediaItemPropertyPlaybackDuration] = length
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        output.publish(info, state: item.playback)
    }

    func clear() {
        guard published != nil else { return }
        session += 1
        command = nil
        published = nil
        output.end()
    }

    private struct Item {
        let title: String
        let duration: Double?
        let position: Double?
        let rate: Double
        let playback: MPNowPlayingPlaybackState
        let sampled = ContinuousClock.now

        func matches(_ next: Item) -> Bool {
            guard title == next.title, duration == next.duration,
                  rate == next.rate, playback == next.playback else { return false }
            guard let position, let current = next.position, rate > 0 else {
                return position == next.position
            }
            // macOS advances the clock between reports. Correct seeks and drift.
            let seconds = sampled.duration(to: next.sampled) / .seconds(1)
            return abs(current - (position + seconds * rate)) < 1
        }
    }
}

@MainActor
protocol NowPlayingOutput {
    func begin(_ command: @escaping @MainActor (TransportCommand) -> Void)
    func publish(_ info: [String: Any], state: MPNowPlayingPlaybackState)
    func end()
}

@MainActor
private final class SystemNowPlayingOutput: NowPlayingOutput {
    private var targets: [(MPRemoteCommand, Any)] = []

    func begin(_ command: @escaping @MainActor (TransportCommand) -> Void) {
        let center = MPRemoteCommandCenter.shared()
        let actions: [(MPRemoteCommand, TransportCommand)] = [
            (center.playCommand, .play), (center.pauseCommand, .pause),
            (center.togglePlayPauseCommand, .toggle)
        ]
        for (remote, action) in actions {
            let token = remote.addTarget { @Sendable _ in
                Task { @MainActor in command(action) }
                return .success
            }
            targets.append((remote, token))
        }
    }

    func publish(_ info: [String: Any], state: MPNowPlayingPlaybackState) {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        if center.playbackState != state { center.playbackState = state }
    }

    func end() {
        for (remote, token) in targets { remote.removeTarget(token) }
        targets.removeAll()
        let center = MPNowPlayingInfoCenter.default()
        center.playbackState = .stopped
        center.nowPlayingInfo = nil
    }
}
