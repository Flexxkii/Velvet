import SwiftUI
import Testing
@testable import Velvet

struct AuditInterfaceTests {
    @Test func everyRemappableShortcutSurvivesPersistenceAndUsesTheExpectedMenuKey() {
        for action in PlaybackShortcuts.Action.allCases {
            for option in [false, true] {
                for letter in "abcdefghijklmnopqrstuvwxyz" {
                    var settings = PlaybackShortcuts()
                    let chord = PlaybackShortcuts.Chord(String(letter), option: option)
                    let reserved = option ? "vq" : "ituqzgwy"
                    let usedByOtherAction = PlaybackShortcuts.Action.allCases.contains {
                        $0 != action && $0.standard == chord
                    }
                    let shouldAccept = !reserved.contains(letter) && !usedByOtherAction
                    let assigned = settings.assign(chord, to: action)
                    #expect(assigned == shouldAccept)
                    #expect(PlaybackShortcuts(rawValue: settings.rawValue) == settings)
                    if assigned {
                        #expect(settings.shortcut(action).key == KeyEquivalent(letter))
                        #expect(settings.chord(action) == chord)
                    } else {
                        #expect(settings == PlaybackShortcuts())
                    }
                }
            }
        }
    }

    @Test func sidebarDestinationPreferencesCannotHideAnUnrelatedSection() {
        let sections = SidebarSection.allCases
        let keys = sections.map(\.id) + sections.flatMap(\.destinations).map(\.setting)
        #expect(Set(keys).count == keys.count)
        #expect(keys.joined(separator: ",").split(separator: ",").map(String.init) == keys)
    }

    @Test func settingsSearchPrioritizesVisibleLabelsOverKeywordMatches() {
        let fixtures: [(String, SettingsCategory)] = [
            ("Check for updates at launch", .general),
            ("Keep the display awake", .playback),
            ("Automatic playback", .watching),
            ("Snap near screen corners", .mini),
            ("Hide controls after", .interface),
            ("Remember recent searches", .advanced),
            ("Reset damaged data…", .advanced),
            ("Show or hide menu bar controller", .general),
            ("  LOCK after   inactivity ", .advanced),
            ("Toggle subtitles", .interface),
            ("Private Viewing", .advanced),
            ("Private Viewing shortcut", .interface),
            ("Smart Replay", .playback),
            ("Smart Replay shortcut", .interface),
            ("Clear recent searches for all profiles", .advanced),
            ("Show subtitles while muted", .watching)
        ]
        for (query, expected) in fixtures {
            #expect(SettingsCategory.matches(query) == [expected])
        }
        #expect(SettingsCategory.matches("Recover").contains(.advanced))
        #expect(SettingsCategory.matches("Retry") == [.advanced, .playback])
        #expect(SettingsCategory.matches("retry limit") == [.playback])
        #expect(SettingsCategory.matches("cinema dim") == [.interface])
    }

    @Test func menuBarShortcutMatchesItsReservedChord() {
        let key = PlaybackShortcuts.Chord.menuBar
        #expect(key.label == "⇧⌘U")
        #expect(key.reserved == "Menu Bar Controller")
        #expect(key.shortcut.key == "u")
        #expect(key.shortcut.modifiers == [.command, .shift])
    }

    @Test func homeShortcutAgreesWithSidebarInUniversalSearch() throws {
        let rows = QuickAction.results(query: "", titles: [], bookmarks: [], player: false,
                                       recognized: true, mini: false, fullScreen: false)
        let home = try #require(rows.first { $0.id == .library(.home) })
        #expect(SidebarDestination.local(.home).shortcut == "⌘0")
        #expect(home.shortcut == SidebarDestination.local(.home).shortcut)
    }

    @MainActor
    @Test(arguments: [SettingsRemoval.history(disable: true), .history(disable: false),
                      .searches(disable: true), .searches(disable: false)])
    func destructiveSettingsWaitForConfirmationAndRespectScope(_ request: SettingsRemoval) throws {
        let suite = "AuditInterface-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "libraryBackups")
        let history = WatchHistory(defaults: defaults)
        let viewers = ["Amaranth", "Violet"]
        for viewer in viewers {
            history.select(profile: viewer)
            history.record(path: "/watch/872199", title: viewer,
                           sample: Reading(["state": "Playing", "position": "72", "duration": "3600"]))
            history.recordSearch(viewer)
            history.enqueue(SavedTitle(path: "/watch/21879", name: viewer), at: .next)
        }
        func setting(_ name: String) -> Binding<Bool> {
            defaults.set(true, forKey: name)
            return Binding(get: { defaults.bool(forKey: name) }, set: { defaults.set($0, forKey: name) })
        }
        let titles = setting("rememberTitles")
        let searches = setting("rememberSearches")
        let resume = setting("resumeAtLaunch")
        let clearingHistory: Bool
        switch request {
        case .history: clearingHistory = true
        case .searches: clearingHistory = false
        }
        var pending: SettingsRemoval?
        if request == .history(disable: true) || request == .searches(disable: true) {
            let toggle = request.confirmingDisable(clearingHistory ? titles : searches,
                pending: Binding(get: { pending }, set: { pending = $0 }))
            toggle.wrappedValue = false
            #expect(pending == request)
            pending = nil
            #expect(toggle.wrappedValue)
        }
        for viewer in viewers {
            history.select(profile: viewer)
            #expect(history.titles.count == 1 && history.hasBackup)
            #expect(history.searches == [viewer])
        }
        #expect(titles.wrappedValue && resume.wrappedValue && searches.wrappedValue)
        request.confirm(history, whileWatching: nil, rememberTitles: titles, resumeAtLaunch: resume,
                        rememberSearches: searches)
        #expect(titles.wrappedValue == (request != .history(disable: true)))
        #expect(resume.wrappedValue == titles.wrappedValue)
        #expect(searches.wrappedValue == (request != .searches(disable: true)))
        let reopened = WatchHistory(defaults: defaults)
        for viewer in viewers {
            reopened.select(profile: viewer)
            #expect(reopened.titles.isEmpty == clearingHistory)
            #expect(reopened.hasBackup != clearingHistory)
            #expect(reopened.searches.isEmpty != clearingHistory)
            #expect(reopened.personal.queue.first?.name == viewer)
        }
    }
}
