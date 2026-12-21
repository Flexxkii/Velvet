import SwiftUI

struct CinemaProfile {
    let exit: CinemaExit?
    let delay: Double?
    let dim: Bool

    static func key(_ field: String, _ id: String) -> String { "cinema_\(id)_\(field)" }

    init(screenID: String?, defaults: UserDefaults = .standard) {
        guard let id = screenID, !id.isEmpty else {
            exit = nil
            delay = nil
            dim = false
            return
        }
        exit = defaults.string(forKey: Self.key("exit", id)).flatMap(CinemaExit.init)
        let interval = defaults.double(forKey: Self.key("delay", id))
        delay = (1...10).contains(interval) ? interval : nil
        dim = defaults.bool(forKey: Self.key("dim", id))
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
    @AppStorage private var dim: Bool

    init(screen: CinemaDisplay) {
        self.screen = screen
        _exit = AppStorage(wrappedValue: "", CinemaProfile.key("exit", screen.id))
        _delay = AppStorage(wrappedValue: 0.0, CinemaProfile.key("delay", screen.id))
        _dim = AppStorage(wrappedValue: false, CinemaProfile.key("dim", screen.id))
    }

    var body: some View {
        LabeledContent("HDR headroom", value: screen.headroom.summary)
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
        Toggle("Dim other displays during full-screen playback", isOn: $dim)
    }
}
