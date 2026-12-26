import SwiftUI

/// Store all assignments together so a reset or edit never exposes an
/// intermediate set of duplicate menu shortcuts.
struct PlaybackShortcuts: RawRepresentable, Equatable {
    static let key = "playbackShortcuts.v1"

    enum Action: String, CaseIterable {
        case cinema, mini, replay, languages, subtitles, privateViewing

        var name: String {
            switch self {
            case .cinema: "Cinema Mode"
            case .mini: "Mini Player"
            case .replay: "Smart Replay"
            case .languages: "Audio & Subtitles"
            case .subtitles: "Toggle Subtitles"
            case .privateViewing: "Private Viewing"
            }
        }

        var standard: Chord {
            switch self {
            case .cinema: Chord("c")
            case .mini: Chord("m")
            case .replay: Chord("r")
            case .languages: Chord("a")
            case .subtitles: Chord("s")
            case .privateViewing: Chord("p")
            }
        }
    }

    struct Chord: Hashable, Codable {
        static let menuBar = Chord("u")

        let letter: String
        let option: Bool

        init(_ letter: String, option: Bool = false) {
            self.letter = letter
            self.option = option
        }

        var label: String { (option ? "⌥⇧⌘" : "⇧⌘") + letter.uppercased() }
        var spoken: String { (option ? "Option " : "") + "Shift Command " + letter.uppercased() }

        var shortcut: KeyboardShortcut {
            KeyboardShortcut(KeyEquivalent(Character(letter)),
                             modifiers: option ? [.option, .shift, .command] : [.shift, .command])
        }

        var reserved: String? {
            guard letter.utf8.count == 1, let ascii = letter.utf8.first, (97...122).contains(ascii)
            else { return "Invalid key" }
            if option {
                switch letter {
                case "v": return "Paste and Match Style"
                case "q": return "Log Out"
                default: return nil
                }
            }
            switch letter {
            case "i": return "Immersive Playback"
            case "t": return "Keep on Top"
            case Self.menuBar.letter: return "Menu Bar Controller"
            case "q": return "Log Out"
            case "z": return "Redo"
            case "g": return "Find Previous"
            case "w": return "Close All"
            case "y": return "Services"
            default: return nil
            }
        }
    }

    private var assignments: [String: Chord] = [:]
    init() {}

    init?(rawValue: String) {
        guard let decoded = try? JSONDecoder().decode([String: Chord].self, from: Data(rawValue.utf8)),
              decoded.keys.allSatisfy({ Action(rawValue: $0) != nil }) else { return nil }
        assignments = decoded
        let keys = Action.allCases.map { chord($0) }
        guard keys.allSatisfy({ $0.reserved == nil }), Set(keys).count == keys.count else { return nil }
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(assignments) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    func chord(_ action: Action) -> Chord { assignments[action.rawValue] ?? action.standard }
    func label(_ action: Action) -> String { chord(action).label }

    func conflict(_ candidate: Chord, for action: Action) -> String? {
        candidate.reserved ?? Action.allCases.first { $0 != action && chord($0) == candidate }?.name
    }

    @discardableResult
    mutating func assign(_ candidate: Chord, to action: Action) -> Bool {
        guard conflict(candidate, for: action) == nil else { return false }
        assignments[action.rawValue] = candidate == action.standard ? nil : candidate
        return true
    }

    func shortcut(_ action: Action) -> KeyboardShortcut {
        chord(action).shortcut
    }

    // Match character equivalents, not hardware key codes. This also keeps
    // unmodified Netflix transport keys and normal Command shortcuts separate.
    static func action(key: String, flags: NSEvent.ModifierFlags, defaults: UserDefaults = .standard) -> Action? {
        guard flags == [.shift, .command] || flags == [.option, .shift, .command] else { return nil }
        let bindings = defaults.string(forKey: Self.key).flatMap(Self.init(rawValue:)) ?? Self()
        let candidate = Chord(key.lowercased(), option: flags.contains(.option))
        return Action.allCases.first { bindings.chord($0) == candidate }
    }
}

struct ShortcutsSettings: View {
    @AppStorage(PlaybackShortcuts.key) private var shortcuts = PlaybackShortcuts()

    var body: some View {
        Section {
            ForEach(PlaybackShortcuts.Action.allCases, id: \.self) { action in
                HStack {
                    Text(action.name).accessibilityHidden(true)
                    Spacer()
                    Menu {
                        choices(action, option: false)
                        Menu("With Option") { choices(action, option: true) }
                    } label: {
                        Text(shortcuts.label(action)).monospaced()
                    }
                    .fixedSize()
                    .accessibilityLabel(action.name)
                    .accessibilityValue(shortcuts.chord(action).spoken)
                    .help("Change the shortcut for \(action.name)")
                }
                .accessibilityElement(children: .contain)
            }
            Button("Restore Default Shortcuts") { shortcuts = PlaybackShortcuts() }
                .disabled(shortcuts == PlaybackShortcuts())
        } header: {
            Text("Keyboard shortcuts")
        } footer: {
            Text("Choose Shift–Command and a letter, or add Option. Unavailable choices show which command uses them. Press ⌘/ in the player for the full list.")
        }
    }

    @ViewBuilder
    private func choices(_ action: PlaybackShortcuts.Action, option: Bool) -> some View {
        ForEach(Array("abcdefghijklmnopqrstuvwxyz"), id: \.self) { letter in
            let key = PlaybackShortcuts.Chord(String(letter), option: option)
            let owner = shortcuts.conflict(key, for: action)
            let selected = shortcuts.chord(action) == key
            Button {
                var updated = shortcuts
                if updated.assign(key, to: action) { shortcuts = updated }
            } label: {
                let text = key.label + (owner.map { " · \($0)" } ?? "")
                if selected { Label(text, systemImage: "checkmark") }
                else { Text(text) }
            }
            .disabled(owner != nil)
            .accessibilityLabel(key.spoken + (owner.map { ", used by \($0)" } ?? ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}
