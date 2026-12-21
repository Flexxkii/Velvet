import SwiftUI
import Testing
import WebKit
@testable import Velvet

@MainActor
struct WindowControlsTests {
    @Test func fullscreenPlayerKeepsItsFrameDuringWindowLayout() throws {
        _ = NSApplication.shared
        let browser = Browser()
        let controls = WindowControls()
        let host = NSHostingView(rootView: PlayerView(browser: browser, controls: controls))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let player = browser.webView
        let parent = try #require(player.superview)
        try #require(player.frame.size == host.bounds.size)

        // WebKit swaps in a placeholder while the player is in its fullscreen window.
        let placeholder = NSView(frame: player.frame)
        placeholder.autoresizingMask = player.autoresizingMask
        parent.replaceSubview(player, with: placeholder)
        let fullscreen = NSView(frame: NSRect(x: 0, y: 0, width: 1512, height: 982))
        fullscreen.addSubview(player)
        player.frame = fullscreen.bounds

        // A playback update can lay out the original window while the player is away.
        window.setContentSize(NSSize(width: 900, height: 548))
        host.layoutSubtreeIfNeeded()
        #expect(player.superview === fullscreen)
        #expect(player.frame == fullscreen.bounds)
        #expect(placeholder.frame.size == host.bounds.size)

        parent.replaceSubview(placeholder, with: player)
        player.frame = placeholder.frame
        window.setContentSize(NSSize(width: 760, height: 450))
        host.layoutSubtreeIfNeeded()
        #expect(player.window === window)
        #expect(player.frame.size == host.bounds.size)
    }

    @Test func miniPlayerCorrectsAHeightClampedByThePreviousLayout() async throws {
        _ = NSApplication.shared
        let suite = "MiniLayout-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        let regular = window.frame
        controls.toggleMiniPlayer()
        controls.applyFrame()
        let compact = window.frame
        var clamped = compact
        clamped.size.height = 502
        window.setFrame(clamped, display: false)
        #expect(window.frame.height > compact.height)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(window.frame.size == compact.size)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame == regular)
    }

    @Test(.timeLimit(.minutes(1))) func miniPlayerShortcutTogglesOncePerPress() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = CinemaWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        let url = try #require(URL(string: "https://www.netflix.com/watch/123"))
        view.loadHTMLString(#"<meta http-equiv="Content-Security-Policy" content="default-src 'none'"><video></video>"#, baseURL: url)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!view.isLoading && view.url == url)
        let controls = WindowControls()
        view.controls = controls
        func shortcut(repeating: Bool) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                                          timestamp: 0, windowNumber: 0, context: nil, characters: "M",
                                          charactersIgnoringModifiers: "M", isARepeat: repeating, keyCode: 46))
        }
        let press = try shortcut(repeating: false)
        let held = try shortcut(repeating: true)
        #expect(view.performKeyEquivalent(with: press))
        #expect(controls.miniPlayer)
        #expect(view.performKeyEquivalent(with: held))
        #expect(controls.miniPlayer)
        #expect(view.performKeyEquivalent(with: press))
        #expect(!controls.miniPlayer)
    }

    @Test func manualSidebarChoicePersistsWithoutAutoHide() throws {
        let suite = "SidebarTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controls = WindowControls(defaults: defaults)
        controls.playerChanged(active: true, hideSidebar: false)
        controls.columns = .detailOnly
        controls.sidebarChanged(whileWatching: true)
        controls.playerChanged(active: false, hideSidebar: false)
        #expect(WindowControls(defaults: defaults).columns == .detailOnly)
    }

    @Test func fullScreenButtonsFollowTheWindowTransition() throws {
        _ = NSApplication.shared
        let suite = "ToolbarTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.toolbar = NSToolbar()
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        let center = NotificationCenter.default
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for _ in 0..<2 {
            center.post(name: NSWindow.willEnterFullScreenNotification, object: window)
            center.post(name: NSWindow.didEnterFullScreenNotification, object: window)
            #expect(window.titlebarAccessoryViewControllers.count == 1)
            let stack = try #require(window.titlebarAccessoryViewControllers.first?.view as? NSStackView)
            let buttons = stack.arrangedSubviews.compactMap { $0 as? NSButton }
            try #require(buttons.count == 3)
            #expect(buttons.allSatisfy { !$0.isHidden })
            #expect(buttons[0].target === window && buttons[0].action == #selector(NSWindow.performClose(_:)))
            #expect(!buttons[1].isEnabled)
            #expect(buttons[2].target === window && buttons[2].action == #selector(NSWindow.toggleFullScreen(_:)))
            for type in types { #expect(window.standardWindowButton(type)?.isHidden == true) }

            center.post(name: NSWindow.willExitFullScreenNotification, object: window)
            center.post(name: NSWindow.didExitFullScreenNotification, object: window)
            #expect(window.titlebarAccessoryViewControllers.isEmpty)
            for type in types { #expect(window.standardWindowButton(type)?.isHidden == false) }
        }
    }

    @Test func separateGeometryAndSidebarRestoration() throws {
        _ = NSApplication.shared
        let suite = "WindowTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        let regular = window.frame
        controls.columns = .detailOnly
        controls.sidebarChanged(whileWatching: false)
        controls.playerChanged(active: true, hideSidebar: true)
        controls.columns = .all
        controls.sidebarChanged(whileWatching: true)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(controls.columns == .detailOnly && window.level == .floating)
        #expect(window.frame.width == 512)
        let compact = window.frame
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame == regular && window.level == .normal && controls.columns == .all)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame == compact)
        controls.playerChanged(active: false, hideSidebar: true)
        controls.applyFrame()
        #expect(!controls.miniPlayer && window.frame == regular)
        #expect(WindowControls(defaults: defaults).columns == .detailOnly)
    }

    @Test func fitsDisconnectedDisplaysAndSmallWindows() {
        let screen = NSRect(x: -1200, y: 24, width: 1200, height: 800)
        let minimum = NSSize(width: 760, height: 450)
        let moved = WindowControls.fitted(NSRect(x: 1800, y: -200, width: 510, height: 310),
                                         minimum: minimum, screen: screen)
        #expect(screen.contains(moved) && moved.size == minimum)
        let large = WindowControls.fitted(NSRect(x: 0, y: 0, width: 1600, height: 900),
                                         minimum: minimum, screen: screen)
        #expect(large == screen)
    }
}
