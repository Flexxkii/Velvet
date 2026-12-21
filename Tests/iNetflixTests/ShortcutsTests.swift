import SwiftUI
import Testing
@testable import iNetflix

struct ShortcutsTests {
    @Test func standardBindingsAreUniqueAndMatchTheMenu() {
        let shortcuts = PlaybackShortcuts()
        #expect(PlaybackShortcuts.Action.allCases.map { shortcuts.label($0) } ==
                ["⇧⌘C", "⇧⌘M", "⇧⌘R", "⇧⌘A", "⇧⌘S", "⇧⌘P"])
        for action in PlaybackShortcuts.Action.allCases {
            #expect(shortcuts.conflict(action.standard, for: action) == nil)
            #expect(shortcuts.shortcut(action).modifiers == [.command, .shift])
        }
    }

    @Test func duplicateAndReservedKeysNeverReplaceAssignments() {
        var shortcuts = PlaybackShortcuts()
        #expect(shortcuts.conflict(.init("a"), for: .replay) == "Audio & Subtitles")
        for letter in ["a", "m", "u", "i", "t", "z", "q", "aa", "A", "/", "1", ""] {
            let accepted = shortcuts.assign(.init(letter), to: .replay)
            #expect(!accepted)
        }
        let collision = shortcuts.assign(.init("v", option: true), to: .replay)
        #expect(!collision)
        #expect(shortcuts == PlaybackShortcuts())
        #expect(PlaybackShortcuts(rawValue: #"{"mini":{"letter":"c","option":false}}"#) == nil)
        #expect(PlaybackShortcuts(rawValue: #"{"mini":{"letter":"u","option":false}}"#) == nil)
        #expect(PlaybackShortcuts(rawValue: "invalid") == nil)
    }

    @Test func WebKitRoutingUsesCurrentBindingsAndPreservesOrdinaryCommands() throws {
        let suite = "Shortcuts-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var shortcuts = PlaybackShortcuts()
        let newKey = PlaybackShortcuts.Chord("d", option: true)
        let updated = shortcuts.assign(newKey, to: .mini)
        #expect(updated)
        #expect(shortcuts.chord(.mini).spoken == "Option Shift Command D")
        #expect(shortcuts.shortcut(.mini).modifiers == [.command, .option, .shift])
        #expect(shortcuts.shortcut(.mini).key == "d")
        #expect(PlaybackShortcuts(rawValue: shortcuts.rawValue) == shortcuts)
        defaults.set(shortcuts.rawValue, forKey: PlaybackShortcuts.key)
        func route(_ key: String, _ flags: NSEvent.ModifierFlags) -> PlaybackShortcuts.Action? {
            PlaybackShortcuts.action(key: key, flags: flags, defaults: defaults)
        }
        #expect(route("D", [.command, .shift, .option]) == .mini)
        #expect(route("m", [.command, .shift]) == nil)
        #expect(route("m", []) == nil)
        #expect(route("m", .command) == nil)
        #expect(route("d", [.control, .option, .shift]) == nil)
        #expect(route("f", [.control, .command]) == nil)
        defaults.set(PlaybackShortcuts().rawValue, forKey: PlaybackShortcuts.key)
        #expect(route("M", [.command, .shift]) == .mini)
        #expect(route("D", [.command, .shift, .option]) == nil)
    }
}
