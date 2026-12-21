import AppKit

/// Temporary app-owned shades. Never change display settings or cover the
/// playback screen, including when displays are mirrored or being rearranged.
@MainActor
final class CinemaDimming {
    private var panels: [NSPanel] = []

    static func targets(screens: [NSRect], playback: NSRect, window: NSRect) -> [NSRect] {
        guard screens.contains(playback), playback.intersects(window) else { return [] }
        var frames: [NSRect] = []
        for frame in screens where !frame.intersects(playback) && !frame.intersects(window) {
            if !frames.contains(frame) { frames.append(frame) }
        }
        return frames
    }

    static func shade(frame: NSRect, black: Bool = false) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = black
        panel.backgroundColor = NSColor.black.withAlphaComponent(black ? 1 : 0.65)
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        return panel
    }

    func apply(to window: NSWindow, surround: CinemaSurround) {
        clear()
        guard surround != .off, NSApp.isActive, window.isKeyWindow, window.isVisible, window.isOnActiveSpace,
              window.styleMask.contains(.fullScreen), window.attachedSheet == nil,
              let screen = window.screen else { return }
        let targets = Self.targets(screens: NSScreen.screens.map(\.frame), playback: screen.frame, window: window.frame)
        for frame in targets {
            let panel = Self.shade(frame: frame, black: surround == .black)
            panels.append(panel)
            panel.orderFront(nil)
        }
    }

    func clear() {
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
    }

    isolated deinit { clear() }
}
