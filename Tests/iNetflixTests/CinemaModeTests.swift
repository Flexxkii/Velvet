import SwiftUI
import Testing
@testable import iNetflix

@MainActor
struct CinemaModeTests {
    @Test func manualExitKeepsAutomaticFullScreenUntilTheUserLeaves() {
        var state = PlaybackFullScreen.automatic
        let restore = state.leave(exit: .manual)
        #expect(!restore && state == .ready)
        state = .entering
        let pending = [state.leave(exit: .manual), state.entered()]
        #expect(pending == [false, false])
        state = .manual
        let manual = state.leave(exit: .titleEnds)
        #expect(!manual)
    }

    @Test func displayMoveKeepsBrowsingAndMiniFramesSeparate() throws {
        _ = NSApplication.shared
        let suite = "CinemaTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        let original = window.frame
        controls.toggleMiniPlayer()
        controls.applyFrame()
        let mini = window.frame
        controls.prepareCinema(on: nil)
        #expect(!controls.cinemaMode && controls.miniPlayer)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        controls.columns = .all
        controls.floating = true
        controls.playerChanged(active: true, hideSidebar: false)
        let destination = NSRect(x: original.minX + 30, y: original.minY + 30, width: 760, height: 450)
        controls.prepareCinema(on: destination)
        controls.sidebarChanged(whileWatching: true)
        #expect(controls.columns == .detailOnly)
        #expect(controls.cinemaMode)
        #expect(window.frame.size == destination.size)
        controls.saveFrame()
        controls.toggleMiniPlayer()
        #expect(!controls.miniPlayer)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        #expect(controls.fullScreen)
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
        #expect(!controls.fullScreen && !controls.cinemaMode)
        #expect(controls.columns == .all && window.level == .floating)
        #expect(window.frame == original)
        #expect(!defaults.bool(forKey: "sidebarCollapsed"))
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame == mini)
    }

    @Test func leavingPlayerDuringCinemaRestoresSidebarOnlyOnce() throws {
        _ = NSApplication.shared
        let suite = "CinemaTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        controls.columns = .all
        controls.playerChanged(active: true, hideSidebar: true)
        controls.prepareCinema(on: nil)
        #expect(controls.columns == .detailOnly)
        controls.playerChanged(active: false, hideSidebar: true)
        #expect(controls.columns == .all)
        controls.finishCinema()
        #expect(controls.columns == .all)
    }
}
