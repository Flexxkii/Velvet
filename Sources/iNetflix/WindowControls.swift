import SwiftUI

@MainActor
final class WindowControls: NSObject, ObservableObject {
    @Published var columns: NavigationSplitViewVisibility
    @Published var showingInfo = false
    @Published var floating = false
    @Published var searchRequested = false
    @Published private(set) var miniPlayer = false
    @Published private(set) var fullScreen = false
    @Published private(set) var minimized = false
    private(set) weak var window: NSWindow?

    private let defaults: UserDefaults
    private var beforePlayback: NavigationSplitViewVisibility?
    private var beforeMini: NavigationSplitViewVisibility?
    private var changingSize = false
    private var frameKey: String { miniPlayer ? "miniPlayerFrame" : "playerFrame" }
    var minimum: CGSize { miniPlayer ? CGSize(width: 400, height: 240) : CGSize(width: 760, height: 450) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        columns = defaults.bool(forKey: "sidebarCollapsed") ? .detailOnly : .all
        super.init()
    }

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        let center = NotificationCenter.default
        center.removeObserver(self)
        self.window = window
        minimized = window.isMiniaturized
        fullScreen = window.styleMask.contains(.fullScreen)
        for notification in [NSWindow.didEndLiveResizeNotification, NSWindow.didMoveNotification,
                             NSWindow.didResizeNotification, NSWindow.willCloseNotification,
                             NSWindow.willEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                             NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            center.addObserver(self, selector: #selector(windowChanged(_:)), name: notification, object: window)
        }
        applyFrame()
    }

    @objc private func windowChanged(_ notification: Notification) {
        guard let window else { return }
        switch notification.name {
        case NSWindow.willEnterFullScreenNotification:
            fullScreen = true
        case NSWindow.didExitFullScreenNotification:
            fullScreen = false
            if changingSize { applyFrame() }
        case NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification:
            minimized = window.isMiniaturized
        default:
            if !window.inLiveResize { saveFrame() }
        }
    }

    func saveFrame() {
        guard let window, !fullScreen, !changingSize, !window.isMiniaturized,
              !window.styleMask.contains(.fullScreen), window.frame.width >= minimum.width,
              window.frame.height >= minimum.height else { return }
        defaults.set(NSStringFromRect(window.frame), forKey: frameKey)
    }

    static func fitted(_ frame: NSRect, minimum: NSSize, screen: NSRect) -> NSRect {
        let w = min(screen.width, max(frame.width, minimum.width))
        let h = min(screen.height, max(frame.height, minimum.height))
        return NSRect(x: max(screen.minX, min(frame.minX, screen.maxX - w)),
                      y: max(screen.minY, min(frame.minY, screen.maxY - h)), width: w, height: h)
    }

    // Resize the same window and web view. The split view needs one layout
    // cycle to release its full-size minimum before shrinking the player.
    func applyFrame() {
        guard let window, !fullScreen, let screen = window.screen ?? NSScreen.main else { return }
        changingSize = true
        defer { changingSize = false }
        let target: NSRect
        if let saved = defaults.string(forKey: frameKey) {
            target = NSRectFromString(saved)
        } else if miniPlayer {
            let frame = screen.visibleFrame
            target = NSRect(x: frame.maxX - 536, y: frame.minY + 24, width: 512, height: 320)
        } else {
            target = window.frame
        }
        let display = NSScreen.screens.first { $0.visibleFrame.contains(NSPoint(x: target.midX, y: target.midY)) } ?? screen
        let fitted = Self.fitted(target, minimum: minimum, screen: display.visibleFrame)
        window.level = miniPlayer || floating ? .floating : .normal
        if fitted != window.frame { window.setFrame(fitted, display: true) }
    }

    func toggleMiniPlayer() {
        guard !fullScreen || miniPlayer else { return }
        saveFrame()
        changingSize = true
        showingInfo = false
        if miniPlayer {
            if let beforeMini { columns = beforeMini }
            beforeMini = nil
        } else {
            beforeMini = columns
            columns = .detailOnly
        }
        miniPlayer.toggle()
    }

    func sidebarChanged(whileWatching: Bool) {
        if miniPlayer && columns != .detailOnly {
            toggleMiniPlayer()
            columns = .all
        }
        if (!whileWatching || beforePlayback == nil) && !miniPlayer {
            defaults.set(columns == .detailOnly, forKey: "sidebarCollapsed")
        }
    }

    func focusSearch() {
        let wasMini = miniPlayer
        if wasMini { toggleMiniPlayer() }
        // The split view restores its old first responder when revealing a column.
        guard wasMini || columns == .detailOnly else { searchRequested = true; return }
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(animate ? .default : nil, completionCriteria: .removed) {
            columns = .all
        } completion: {
            if self.columns == .all { self.searchRequested = true }
        }
    }

    func playerChanged(active: Bool, hideSidebar: Bool) {
        showingInfo = false
        if !active && miniPlayer { toggleMiniPlayer() }
        if active, hideSidebar {
            beforePlayback = columns
            columns = .detailOnly
        } else if !active, let previous = beforePlayback {
            columns = previous
            beforePlayback = nil
        }
    }
}

/// Observe the application window independently of WebKit's full-screen window.
struct WindowReader: NSViewRepresentable {
    let attach: (NSWindow) -> Void

    final class Probe: NSView {
        var attach: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            Task { @MainActor [weak self] in
                if let self, let window { attach?(window) }
            }
        }
    }
    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.attach = attach
        return probe
    }
    func updateNSView(_ view: Probe, context: Context) {}
}
