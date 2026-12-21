import AppKit
import Testing
@testable import iNetflix

@MainActor
struct ImmersivePlaybackTests {
    // Never order the test window onscreen. Use real AppKit title bar buttons.
    private func testWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.toolbar = NSToolbar()
        window.titlebarAppearsTransparent = false
        return window
    }

    @Test(.timeLimit(.minutes(1))) func restoresWindowAfterPlayback() async throws {
        let window = testWindow()
        let controls = ImmersivePlayback(idleInterval: .milliseconds(30))
        defer { controls.stop() }
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for type in buttons { #expect(window.standardWindowButton(type)?.isHidden == false) }
        controls.setActive(true, window: window)
        #expect(!controls.hidden)
        let deadline = ContinuousClock.now + .seconds(2)
        while !controls.hidden && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(controls.hidden)
        window.toolbar?.isVisible = false
        #expect(window.titlebarAppearsTransparent)
        for type in buttons { #expect(window.standardWindowButton(type)?.isHidden == true) }
        controls.setActive(false, window: nil)
        window.toolbar?.isVisible = true
        #expect(!controls.hidden)
        #expect(!window.titlebarAppearsTransparent)
        for type in buttons { #expect(window.standardWindowButton(type)?.isHidden == false) }
    }

    @Test(.timeLimit(.minutes(1))) func pauseCancelsPendingHide() async throws {
        let window = testWindow()
        let controls = ImmersivePlayback(idleInterval: .milliseconds(30))
        controls.setActive(true, window: window)
        controls.stop()
        try await Task.sleep(for: .milliseconds(80))
        #expect(!controls.hidden)
        #expect(window.standardWindowButton(.closeButton)?.isHidden == false)
    }
}
