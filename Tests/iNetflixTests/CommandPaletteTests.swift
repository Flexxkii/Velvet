import Playback
import Testing
@testable import iNetflix

struct CommandPaletteTests {
    @Test func searchesAcrossTitlesScenesAndNetflixWithoutCollisions() throws {
        let point = try #require(ResumePoint(path: "/watch/42", position: 85, duration: 7200))
        let title = RecentTitle(name: "Planète bleue", point: point)
        let scene = SceneBookmark(item: title, name: "Deep Dive")
        func actions(_ query: String) -> [QuickAction] {
            QuickAction.results(query: query, titles: [title], bookmarks: [scene],
                                player: false, recognized: true, mini: false, fullScreen: false)
        }
        let all = actions("")
        #expect(all.first?.id == .title(title.id))
        #expect(all.count == Set(all.map(\.id)).count)
        #expect(!all.contains { $0.id == .sheet(.episodes) })
        #expect(actions("DEEP planète").first?.id == .scene(scene.id))
        #expect(actions("bleue").first?.id == .title(title.id))
        #expect(actions("series").first?.id == .catalogue(.series))
        #expect(actions("settings").first?.id == .settings)
        let term = "C++ & TV"
        let url = try #require(Catalogue.search(term))
        #expect(actions(term).map(\.id) == [.search(url)])
    }

    @Test func keyboardSelectionSkipsDisabledActionsAndWraps() throws {
        let rows = QuickAction.results(query: "", titles: [], bookmarks: [],
                                       player: true, recognized: false, mini: false, fullScreen: true)
        let bookmark = try #require(rows.first { $0.id == .sheet(.bookmark) })
        #expect(!bookmark.enabled && !bookmark.detail.isEmpty)
        #expect(rows.contains { $0.id == .mini })
        #expect(rows.contains { $0.id == .cinema })
        #expect(QuickAction.selection(in: rows, current: nil)?.id == .transport(.toggle))
        #expect(QuickAction.selection(in: rows, current: .sheet(.episodes), step: 1)?.id == .languages)
        #expect(QuickAction.selection(in: rows, current: nil, step: -1)?.id == rows.last?.id)
        #expect(QuickAction.selection(in: rows, current: rows.last?.id, step: 1)?.id == rows.first?.id)
        #expect(QuickAction.selection(in: [bookmark], current: nil) == nil)
    }

    @Test func paletteReflectsCustomKeysAndCinemaState() {
        var shortcuts = PlaybackShortcuts()
        shortcuts.assign(.init("d", option: true), to: .replay)
        shortcuts.assign(.init("j"), to: .cinema)
        func actions(cinema: Bool) -> [QuickAction] {
            QuickAction.results(query: "", titles: [], bookmarks: [], player: true, recognized: true,
                                mini: false, fullScreen: cinema, shortcuts: shortcuts, cinema: cinema)
        }
        let normal = actions(cinema: false)
        #expect(normal.first { $0.id == .replay }?.shortcut == "⌥⇧⌘D")
        #expect(normal.first { $0.id == .cinema }?.shortcut == "⇧⌘J")
        #expect(normal.first { $0.id == .mini }?.shortcut == "⇧⌘M")
        let cinema = actions(cinema: true)
        #expect(cinema.first { $0.id == .cinema }?.name == "Exit Cinema Mode")
        #expect(cinema.contains { $0.id == .mini })
    }
}
