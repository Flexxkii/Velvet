import Testing
import WebKit
@testable import Velvet

@MainActor
struct BrowserLifetimeTests {
    private func fixture(_ test: (NSWindow, WatchHistory, WindowControls) async throws -> Void) async throws {
        _ = NSApplication.shared
        let suite = "BrowserLifetime-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        try await test(window, WatchHistory(defaults: defaults), WindowControls(defaults: defaults))
    }

    @Test func closedWindowDropsIdleViewAndRequiresFreshProfile() async throws {
        try await fixture { window, history, controls in
            let owner = BrowserLifetime()
            history.select(profile: "Viewer")
            try #require(history.recognized)
            let released = { [weak browser = owner.browser, weak view = owner.browser.webView] in
                browser == nil && view == nil
            }
            window.contentView?.addSubview(owner.browser.webView)
            controls.columns = .all
            controls.playerChanged(active: true, hideSidebar: true)
            controls.toggleMiniPlayer()
            owner.windowClosed(window, history: history, controls: controls, delay: .zero)
            await owner.cleanup?.value
            #expect(!controls.miniPlayer)
            #expect(controls.columns == .all)
            #expect(owner.browser.loadedView == nil)
            #expect(owner.browser.accessLocked)
            #expect(!history.recognized)
            #expect(!history.consumeLaunch(ready: true, sheet: nil))
            #expect(released())
        }
    }

    @Test func pressureOnlyDiscardsInactiveClosedPlayer() async throws {
        try await fixture { window, history, controls in
            let state = PlaybackProbe()
            let owner = BrowserLifetime { _ in state.value }
            let original = owner.browser.webView
            owner.memoryPressure()
            #expect(owner.cleanup == nil)
            owner.windowClosed(window, history: history, controls: controls)
            owner.memoryPressure()
            await owner.cleanup?.value
            #expect(owner.browser.loadedView === original)
            #expect(owner.cleanup != nil)
            state.value = .paused
            owner.editingSettings = true
            owner.memoryPressure()
            await owner.cleanup?.value
            #expect(owner.browser.loadedView === original)
            owner.editingSettings = false
            owner.memoryPressure()
            await owner.cleanup?.value
            #expect(owner.browser.loadedView == nil)
        }
    }

    @MainActor private final class PlaybackProbe {
        var value = WKMediaPlaybackState.playing
    }

    @Test func reopeningCancelsBothSleepingAndInFlightCleanup() async throws {
        try await fixture { window, history, controls in
            var reopen: (() -> Void)?
            let owner = BrowserLifetime { _ in
                reopen?()
                return .none
            }
            reopen = { [weak owner] in owner?.cancelCleanup() }
            let original = owner.browser.webView
            owner.windowClosed(window, history: history, controls: controls)
            let sleeping = try #require(owner.cleanup)
            owner.cancelCleanup()
            await sleeping.value
            #expect(sleeping.isCancelled)
            owner.windowClosed(window, history: history, controls: controls, delay: .zero)
            await owner.cleanup?.value
            #expect(owner.cleanup == nil)
            #expect(owner.browser.loadedView === original)
        }
    }

    @Test func pressureDiscardsCachedPreviewsWithoutOpeningWebKitOrLosingRows() throws {
        let owner = BrowserLifetime()
        let home = owner.browser.homeState
        let card = DiscoverRow.Card(path: "/title/12", name: "Stone", artwork: "")
        let request = PreviewRequest(item: try #require(card.item), profile: "a", play: false)
        let row = DiscoverRow(name: "New", items: [card])
        home.store([row], profile: "a")
        home.storePreview(PreviewInfo(description: "", year: "", length: "", maturity: "", artwork: "",
                                      season: "", watchPath: "", formats: [], canChoose: false,
                                      canPlay: true, resume: false, episodes: []), request: request)
        try #require(home.preview(request) != nil)
        owner.memoryPressure()
        #expect(home.preview(request) == nil)
        #expect(home.rows(for: "a") == [row])
        #expect(owner.browser.loadedView == nil)
    }
}
