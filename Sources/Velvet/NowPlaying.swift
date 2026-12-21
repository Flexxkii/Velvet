import AppKit
import MediaPlayer

enum TransportCommand: String, Sendable {
    case play, pause, toggle, backward, forward, volumeUp, volumeDown, mute
}

@MainActor
final class NowPlaying {
    private let output: any NowPlayingOutput
    private let defaults: UserDefaults
    private let loadArtwork: @Sendable (URL) async -> CGImage?
    private var artworkTask: Task<Void, Never>?
    private var artworkURL: URL?
    private var cover: MPMediaItemArtwork?
    private var published: Item?
    private var keys: MediaKeyConfiguration?
    private var command: (@MainActor (TransportCommand) -> Void)?
    private var seek: (@MainActor (Double, Double) -> Void)?
    private var session = 0

    init(output: any NowPlayingOutput = SystemNowPlayingOutput(), defaults: UserDefaults = .standard,
         loadArtwork: @escaping @Sendable (URL) async -> CGImage? = { await ArtworkLoader.load($0) }) {
        self.output = output
        self.defaults = defaults
        self.loadArtwork = loadArtwork
    }

    isolated deinit { clear() }

    func update(title: String, position: Double?, duration: Double?, rate: Double?, state: String,
                artwork: URL? = nil, seek: (@MainActor (Double, Double) -> Void)? = nil,
                command: @escaping @MainActor (TransportCommand) -> Void) {
        guard ["Playing", "Paused", "Buffering"].contains(state) else {
            clear()
            return
        }
        let length = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let elapsed = position.flatMap { $0.isFinite ? min(max(0, $0), length ?? .infinity) : nil }
        let speed = rate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
        let item = Item(title: title, duration: length, position: elapsed,
                        rate: state == "Playing" ? speed : 0,
                        playback: state == "Paused" ? .paused : .playing)
        self.command = command
        self.seek = seek
        let timeline = seek != nil && elapsed != nil && (length ?? .infinity) <= 604_800
        configureKeys(MediaKeyConfiguration(defaults: defaults, timeline: timeline))
        let showCover = defaults.object(forKey: "nowPlayingArtwork") as? Bool ?? true
        let url = showCover ? RecentTitle.imageURL(artwork?.absoluteString) : nil
        if url != artworkURL { updateArtwork(url) }
        else if published?.matches(item) == true { return }
        published = item
        publish(item, elapsed: elapsed)
    }

    private func configureKeys(_ configuration: MediaKeyConfiguration) {
        guard keys != configuration else { return }
        session += 1
        keys = configuration
        output.begin(configuration, command: { [weak self, session] action in
            // A queued media key must not reach a later title or a disabled handler.
            guard let self, self.session == session, configuration.allows(action) else { return }
            self.command?(action)
        }, seek: { [weak self, session] seconds in
            guard let self, self.session == session, configuration.canSeek,
                  let duration = self.published?.duration, (0...duration).contains(seconds) else { return }
            self.seek?(min(seconds, max(0, duration - 1)), duration)
        })
    }

    private func updateArtwork(_ url: URL?) {
        artworkTask?.cancel()
        artworkTask = nil
        artworkURL = url
        cover = nil
        guard let url else { return }
        artworkTask = Task { [weak self, loadArtwork] in
            guard !Task.isCancelled, let image = await loadArtwork(url), !Task.isCancelled,
                  let self, self.artworkURL == url, let item = self.published,
                  self.defaults.object(forKey: "nowPlayingArtwork") as? Bool != false else { return }
            let bounds = CGSize(width: image.width, height: image.height)
            self.cover = MPMediaItemArtwork(boundsSize: bounds) { @Sendable size in
                NSImage(cgImage: image, size: size == .zero ? bounds : size)
            }
            // Attaching a slow poster must not rewind the system clock.
            let age = item.sampled.duration(to: .now) / .seconds(1)
            let elapsed = item.position.map { min($0 + age * item.rate, item.duration ?? .infinity) }
            self.publish(item, elapsed: elapsed)
        }
    }

    private func publish(_ item: Item, elapsed: Double?) {
        let parts = item.title.components(separatedBy: " · ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : item.title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: item.rate
        ]
        if parts.count > 1 {
            info[MPMediaItemPropertyArtist] = parts[0]
            info[MPMediaItemPropertyAlbumTitle] = parts[0]
        }
        info[MPMediaItemPropertyArtwork] = cover
        info[MPMediaItemPropertyPlaybackDuration] = item.duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        output.publish(info, state: item.playback)
    }

    func clear() {
        guard published != nil else { return }
        session += 1
        updateArtwork(nil)
        seek = nil
        keys = nil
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
    func begin(_ keys: MediaKeyConfiguration, command: @escaping @MainActor (TransportCommand) -> Void,
               seek: @escaping @MainActor (Double) -> Void)
    func publish(_ info: [String: Any], state: MPNowPlayingPlaybackState)
    func end()
}

@MainActor
private final class SystemNowPlayingOutput: NowPlayingOutput {
    private var targets: [(MPRemoteCommand, Any)] = []
    private var restoreIntervals: [() -> Void] = []

    func begin(_ keys: MediaKeyConfiguration, command: @escaping @MainActor (TransportCommand) -> Void,
               seek: @escaping @MainActor (Double) -> Void) {
        removeTargets()
        guard keys.mode != .off else { return }
        let center = MPRemoteCommandCenter.shared()
        var actions: [(MPRemoteCommand, TransportCommand)] = [
            (center.playCommand, .play), (center.pauseCommand, .pause),
            (center.togglePlayPauseCommand, .toggle)
        ]
        if keys.mode == .skip {
            for (remote, seconds) in [(center.skipBackwardCommand, keys.backward), (center.skipForwardCommand, keys.forward)] {
                let old = remote.preferredIntervals
                let intervals = [NSNumber(value: seconds)]
                remote.preferredIntervals = intervals
                restoreIntervals.append {
                    if remote.preferredIntervals == intervals { remote.preferredIntervals = old }
                }
            }
            actions += [(center.skipBackwardCommand, .backward), (center.skipForwardCommand, .forward)]
        } else if keys.mode == .track {
            actions += [(center.previousTrackCommand, .backward), (center.nextTrackCommand, .forward)]
        }
        if keys.canSeek {
            let remote = center.changePlaybackPositionCommand
            let token = remote.addTarget { @Sendable event in
                guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime,
                      seconds.isFinite, seconds >= 0 else { return .commandFailed }
                Task { @MainActor in seek(seconds) }
                return .success
            }
            targets.append((remote, token))
        }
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

    private func removeTargets() {
        for (remote, token) in targets { remote.removeTarget(token) }
        targets.removeAll()
        for restore in restoreIntervals { restore() }
        restoreIntervals.removeAll()
    }

    func end() {
        removeTargets()
        let center = MPNowPlayingInfoCenter.default()
        center.playbackState = .stopped
        center.nowPlayingInfo = nil
    }
}
