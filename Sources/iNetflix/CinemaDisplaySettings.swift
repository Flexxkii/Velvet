import SwiftUI

enum CinemaSurround: String, CaseIterable {
    case off = "Off"
    case dim = "Dim"
    case black = "Black"
}

enum CinemaPreset: String, CaseIterable {
    case desk = "Desk"
    case movie = "Movie"
    case defaults = "Use Defaults"

    var exit: CinemaExit? {
        switch self {
        case .desk: .leavingPlayer
        case .movie: .titleEnds
        case .defaults: nil
        }
    }

    var delay: Double {
        switch self {
        case .desk: 6
        case .movie: 2.5
        case .defaults: 0
        }
    }

    var surround: CinemaSurround { self == .movie ? .black : .off }
}

struct CinemaProfile {
    let exit: CinemaExit?
    let delay: Double?
    let surround: CinemaSurround
    let dimStrength: Double
    let keepVisible: Bool
    var dim: Bool { surround != .off }

    static func key(_ field: String, _ id: String) -> String { "cinema_\(id)_\(field)" }

    init(screenID: String?, defaults: UserDefaults = .standard) {
        guard let id = screenID, !id.isEmpty else {
            exit = nil
            delay = nil
            surround = .off
            dimStrength = 0.65
            keepVisible = false
            return
        }
        exit = defaults.string(forKey: Self.key("exit", id)).flatMap(CinemaExit.init)
        let interval = defaults.double(forKey: Self.key("delay", id))
        delay = (1...10).contains(interval) ? interval : nil
        // v0.8 stored a Boolean. Keep the existing choice until the first edit.
        surround = defaults.string(forKey: Self.key("surround", id)).flatMap(CinemaSurround.init)
            ?? (defaults.bool(forKey: Self.key("dim", id)) ? .dim : .off)
        let strength = defaults.double(forKey: Self.key("dimStrength", id))
        dimStrength = (0.25...0.9).contains(strength) ? strength : 0.65
        keepVisible = defaults.bool(forKey: Self.key("keepVisible", id))
    }
}

struct CinemaHeadroom {
    let current: Double
    let potential: Double

    var summary: String {
        guard potential.isFinite, potential >= 1, current.isFinite, current >= 1 else { return "Unavailable" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1...2))
        return "\(current.formatted(format))× now · \(potential.formatted(format))× potential"
    }
}

struct CinemaDisplaySettings: View {
    let screen: CinemaDisplay
    @AppStorage private var exit: String
    @AppStorage private var delay: Double
    @AppStorage private var surround: CinemaSurround
    @AppStorage private var dimStrength: Double
    @AppStorage private var keepVisible: Bool

    init(screen: CinemaDisplay) {
        self.screen = screen
        _exit = AppStorage(wrappedValue: "", CinemaProfile.key("exit", screen.id))
        _delay = AppStorage(wrappedValue: 0.0, CinemaProfile.key("delay", screen.id))
        _surround = AppStorage(wrappedValue: CinemaProfile(screenID: screen.id).surround,
                               CinemaProfile.key("surround", screen.id))
        _dimStrength = AppStorage(wrappedValue: 0.65, CinemaProfile.key("dimStrength", screen.id))
        _keepVisible = AppStorage(wrappedValue: false, CinemaProfile.key("keepVisible", screen.id))
    }

    var body: some View {
        LabeledContent("HDR headroom", value: screen.headroom.summary)
        LabeledContent("Playback preset") {
            Menu {
                ForEach(CinemaPreset.allCases, id: \.self) { preset in
                    Button(preset.rawValue) {
                        exit = preset.exit?.rawValue ?? ""
                        delay = preset.delay
                        surround = preset.surround
                    }
                }
            } label: {
                let active = CinemaPreset.allCases.first {
                    ($0.exit?.rawValue ?? "") == exit && $0.delay == delay && $0.surround == surround
                }
                Text(active?.rawValue ?? "Custom")
            }
            .fixedSize()
        }
        Picker("Exit full screen", selection: $exit) {
            Text("Use Cinema Mode default").tag("")
            ForEach(CinemaExit.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
        }
        Picker("Hide controls after", selection: $delay) {
            Text("Use window default").tag(0.0)
            ForEach([1.0, 2.5, 4.0, 6.0, 10.0], id: \.self) { seconds in
                Text(seconds == 1 ? "1 second" : "\(seconds.formatted()) seconds").tag(seconds)
            }
        }
        Picker("Other displays", selection: $surround) {
            ForEach(CinemaSurround.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        if surround == .dim {
            Slider(value: $dimStrength, in: 0.25...0.9, step: 0.05) {
                Text("Dim by \(dimStrength.formatted(.percent))")
            }
        }
        Toggle("Keep this display visible when watching on another", isOn: $keepVisible)
    }
}
