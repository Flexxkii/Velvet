import AppKit

/// AppKit separates the toolbar from the content in a full-screen Space and
/// fades the window buttons with the menu bar, even when the toolbar stays up.
@MainActor
final class FullScreenToolbar {
    private final class SidebarFill: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private weak var window: NSWindow?
    private var accessory: NSTitlebarAccessoryViewController?
    private var hiddenButtons: [NSWindow.ButtonType] = []
    private var background: NSView?
    var oledSidebarWidth: CGFloat = 0 {
        didSet { updateBackground() }
    }

    func install(on window: NSWindow) {
        guard accessory == nil,
              let close = NSWindow.standardWindowButton(.closeButton, for: window.styleMask),
              let minimize = NSWindow.standardWindowButton(.miniaturizeButton, for: window.styleMask),
              let zoom = NSWindow.standardWindowButton(.zoomButton, for: window.styleMask) else { return }

        close.target = window
        close.action = #selector(NSWindow.performClose(_:))
        close.setAccessibilityLabel("Close")
        minimize.target = window
        minimize.action = #selector(NSWindow.performMiniaturize(_:))
        minimize.isEnabled = false // A full-screen Space can't be minimized.
        minimize.setAccessibilityLabel("Minimize")
        zoom.target = window
        zoom.action = #selector(NSWindow.toggleFullScreen(_:))
        zoom.setAccessibilityLabel("Exit Full Screen")

        let stack = NSStackView(views: [close, minimize, zoom])
        if let red = window.standardWindowButton(.closeButton),
           let green = window.standardWindowButton(.zoomButton) {
            stack.spacing = max(0, abs(green.frame.midX - red.frame.midX) / 2 - red.frame.width)
        }
        let rtl = window.windowTitlebarLayoutDirection == .rightToLeft
        stack.edgeInsets = NSEdgeInsets(top: 0, left: rtl ? 24 : 1, bottom: 0, right: rtl ? 1 : 24)
        stack.frame.size = stack.fittingSize
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .leading
        accessory.view = stack
        self.window = window
        self.accessory = accessory

        // Avoid a second set when the menu bar slides down.
        hiddenButtons = [.closeButton, .miniaturizeButton, .zoomButton]
            .filter { window.standardWindowButton($0)?.isHidden == false }
        for type in hiddenButtons { window.standardWindowButton(type)?.isHidden = true }
        window.addTitlebarAccessoryViewController(accessory)
        updateBackground()
    }

    private func updateBackground() {
        guard oledSidebarWidth > 0, let window,
              let bar = window.standardWindowButton(.closeButton)?.superview,
              bar.bounds.width >= oledSidebarWidth else {
            background?.removeFromSuperview()
            background = nil
            return
        }
        // Extend just the OLED surface behind the detached toolbar, leaving
        // the sidebar toggle and the other toolbar items above it.
        let fill = background ?? SidebarFill()
        let width = oledSidebarWidth - 1 / window.backingScaleFactor
        let rtl = window.contentView?.userInterfaceLayoutDirection == .rightToLeft
        fill.frame = NSRect(x: rtl ? bar.bounds.width - width : 0, y: 0, width: width, height: bar.bounds.height)
        if fill.superview !== bar {
            fill.autoresizingMask = [.height, rtl ? .minXMargin : .maxXMargin]
            fill.wantsLayer = true
            fill.layer?.backgroundColor = NSColor.black.cgColor
            bar.addSubview(fill, positioned: .below, relativeTo: nil)
            background = fill
        }
    }

    func remove() {
        background?.removeFromSuperview()
        background = nil
        accessory?.removeFromParent()
        accessory = nil
        for type in hiddenButtons { window?.standardWindowButton(type)?.isHidden = false }
        hiddenButtons.removeAll()
        window = nil
    }
}
