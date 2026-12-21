import Foundation
import Testing
@testable import iNetflix

@MainActor
struct ReleaseTests {
    @Test func profileLayoutAndCaptionsSurviveRestartWithoutLeaking() throws {
        let suite = "Release-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("Large", forKey: "shelfSize")
        defaults.set(true, forKey: "autoFullScreen")
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Viewer A")
        #expect(defaults.string(forKey: "shelfSize") == "Large")
        defaults.set("Compact", forKey: "shelfSize")
        defaults.set(true, forKey: "hideSpoilers")
        defaults.set("Yellow", forKey: "captionColor")
        defaults.set(15, forKey: "skipForward")
        defaults.set(true, forKey: "cinemaFade")
        defaults.set("Black", forKey: "cinema_external_surround")
        history.select(profile: "Viewer B")
        #expect(defaults.string(forKey: "shelfSize") == "Large")
        #expect(!defaults.bool(forKey: "hideSpoilers"))
        #expect(defaults.object(forKey: "captionColor") == nil)
        #expect(defaults.integer(forKey: "skipForward") == 0)
        #expect(!defaults.bool(forKey: "cinemaFade") && defaults.bool(forKey: "autoFullScreen"))
        #expect(defaults.object(forKey: "cinema_external_surround") == nil)
        defaults.set(30, forKey: "skipForward")

        let relaunched = WatchHistory(defaults: defaults)
        #expect(defaults.integer(forKey: "skipForward") == 0)
        relaunched.select(profile: "Viewer A")
        #expect(defaults.integer(forKey: "skipForward") == 15)
        #expect(defaults.string(forKey: "shelfSize") == "Compact")
        #expect(defaults.bool(forKey: "hideSpoilers"))
        #expect(defaults.string(forKey: "captionColor") == "Yellow")
        #expect(defaults.string(forKey: "cinema_external_surround") == "Black")
        relaunched.select(profile: "Viewer B")
        #expect(defaults.integer(forKey: "skipForward") == 30)
        relaunched.signedOut()
        #expect(defaults.string(forKey: "shelfSize") == "Large")
        #expect(defaults.integer(forKey: "skipForward") == 0)
        #expect(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("viewerSettings.") })
    }

    @Test func duplicateProfileNamesMustHaveDistinctRecognizedAvatars() throws {
        let suite = "Names-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let viewer = ViewerPreferences(defaults: defaults)
        let a = "https://occ.nflximg.net/avatar1"
        let b = "https://occ.nflximg.net/avatar2"
        #expect(viewer.identity("Chris", avatar: a) == "Chris")
        viewer.observePicker([["name":"Chris","avatar":a],["name":"Chris","avatar":b]])
        let first = try #require(viewer.identity("Chris", avatar: a))
        let second = try #require(viewer.identity("Chris", avatar: b))
        #expect(first == "Chris" && first != second)
        #expect(viewer.identity("Chris", avatar: nil) == nil)
        #expect(viewer.identity("Chris", avatar: "https://other.invalid/avatar2") == nil)
        viewer.observePicker([["name":"Chris","avatar":a],["name":"Chris","avatar":a]])
        #expect(viewer.identity("Chris", avatar: a) == nil)
        viewer.erase()
        #expect(viewer.identity("Chris", avatar: nil) == "Chris")
    }

    @Test func shelvesAndOffsetsAreBoundToOneSession() {
        let store = HomeState()
        let row = DiscoverRow(name: "For You", items: [.init(path: "/title/12", name: "One", artwork: "")])
        store.store(Array(repeating: row, count: 25), profile: "A")
        #expect(store.rows(for: "A").count == 24)
        store.save(CGPoint(x: -1, y: 430), row: "vertical", owner: "A")
        #expect(store.offset("vertical", owner: "A") == CGPoint(x: 0, y: 430))
        #expect(store.rows(for: nil).isEmpty && store.rows(for: "B").isEmpty)
        store.bind("B")
        #expect(store.rows(for: "A").isEmpty && store.offset("vertical", owner: "A") == nil)
        store.save(CGPoint(x: 9, y: 12), row: "vertical", owner: "B")
        store.reset()
        #expect(store.offset("vertical", owner: "B") == nil)
    }

    @Test func settingsSearchMatchesFullKeywords() {
        #expect(SettingsCategory.matches(" HDR  quality") == [.advanced])
        #expect(SettingsCategory.matches("subtitle") == [.watching])
        #expect(SettingsCategory.matches("cinema dim") == [.interface])
        #expect(SettingsCategory.matches("missing phrase").isEmpty)
        #expect(SettingsCategory.matches("") == SettingsCategory.allCases)
    }
}
