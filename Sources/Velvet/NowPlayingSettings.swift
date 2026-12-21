import SwiftUI

enum MediaKeyMode: String, CaseIterable {
    case off = "Off"
    case playPause = "Play and Pause"
    case skip = "Play, Pause and Skip"
    case track = "Use Track Keys to Skip"

    var supportsSeeking: Bool { self == .skip || self == .track }
}

struct MediaKeyConfiguration: Equatable {
    let mode: MediaKeyMode
    let backward: Int
    let forward: Int
    let canSeek: Bool

    init(defaults: UserDefaults, timeline: Bool) {
        mode = defaults.string(forKey: "nowPlayingKeys").flatMap(MediaKeyMode.init) ?? .playPause
        backward = SkipInterval.seconds(for: .backward, defaults: defaults)
        forward = SkipInterval.seconds(for: .forward, defaults: defaults)
        canSeek = mode.supportsSeeking && timeline
    }

    func allows(_ command: TransportCommand) -> Bool {
        switch command {
        case .toggle, .play, .pause: mode != .off
        case .backward, .forward: mode.supportsSeeking
        default: false
        }
    }
}

struct NowPlayingSettings: View {
    @AppStorage("nowPlayingKeys") private var mode = MediaKeyMode.playPause
    @AppStorage("nowPlayingArtwork") private var artwork = true

    var body: some View {
        Toggle("Show artwork in Now Playing", isOn: $artwork)
            .help("Load the title image from Netflix without cookies. Private Viewing disables Now Playing.")
        Picker("Media keys", selection: $mode) {
            ForEach(MediaKeyMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if mode.supportsSeeking {
            Text(mode == .track
                 ? "Previous and Next seek within the title using your skip intervals. You can also drag the Now Playing timeline."
                 : "Skip buttons use your playback intervals. You can also drag the Now Playing timeline.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
