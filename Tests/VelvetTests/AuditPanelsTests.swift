import SwiftUI
import Testing
@testable import Velvet

@MainActor
struct AuditPanelsTests {
    // Exercise SwiftUI layout with no attached NSWindow or active playback.
    @Test(arguments: [false, true])
    func offscreenPanelLayout(dark: Bool) throws {
        _ = NSApplication.shared
        let suite = "AuditPanels-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(true, forKey: "cinemaFade")
        prefs.set(true, forKey: "showQualityOverlay")
        let browser = Browser()
        let history = WatchHistory(defaults: prefs)
        history.select(profile: "Demo")
        let session = PlaybackSession()
        let lock = AppLock(defaults: prefs, domain: suite, forcedPolicy: { false })
        let controls = WindowControls(defaults: prefs)
        let item = SavedTitle(path: "/title/9700231", name: String(repeating: "A long title ", count: 20))
        let request = PreviewRequest(item: item, profile: try #require(history.profileKey), play: false)
        let reading = Reading(["state": "Playing", "width": "3840", "height": "2160"])
        func check<V: View>(_ label: String, _ panel: V) {
            let host = NSHostingView(rootView: panel.defaultAppStorage(prefs).environment(\.colorScheme, dark ? .dark : .light))
            let size = host.fittingSize
            #expect(size.width.isFinite && size.width > 0 && size.width <= 760)
            #expect(size.height.isFinite && size.height > 0 && size.height <= 660)
        }
        check("Welcome", WelcomePanel(welcome: true))
        check("About", WelcomePanel(welcome: false))
        check("Keyboard", ShortcutSheet())
        check("Open link", LinkSheet(open: { _ in Issue.record("Unexpected open") }))
        check("Settings", Preferences(history: history, browser: browser, lock: lock))
        check("Collection", CollectionEditor(browser: browser, history: history))
        check("Up Next", QueueLink(history: history))
        check("Details", TitleDetails(browser: browser, history: history, request: request))
        check("Languages", LanguagePicker(browser: browser, history: history, session: session))
        check("Episodes", EpisodeNavigator(browser: browser, session: session, history: history))
        check("Mini Player preferences", Form { MiniPlayerSettings() }.frame(width: 520, height: 440))
        check("Quality button", QualityButton(reading: reading, history: .init(), showQuality: true, showingInfo: .constant(false)))
        check("Player overlays", Color.black
            .overlay { CinemaTransitionCurtain(controls: controls) }
            .overlay { QualityOverlay(reading: reading, history: .init()) }
            .modifier(LibraryPlayer(browser: browser, playing: false, title: nil))
            .frame(width: 760, height: 450))
        #expect(browser.accessLocked && !browser.hasStartedNavigation && browser.url == nil)
    }
}
