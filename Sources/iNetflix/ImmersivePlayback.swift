import AppKit
import Combine

/// Only active while a video is playing in a detail-only window. Let SwiftUI
/// manage the toolbar and use AppKit for the three standard window buttons.
@MainActor
final class ImmersivePlayback: ObservableObject {
    @Published private(set) var hidden = false
    private weak var window: NSWindow?
    private var mouseMonitor: Any?
    private var delay: Task<Void, Never>?
    private var lastActivity = ContinuousClock.now
    private var transparentTitlebar = false
    private var hiddenButtons: [NSWindow.ButtonType] = []
    private var titleVisibility = NSWindow.TitleVisibility.visible
    private var idleInterval: Duration

    init(idleInterval: Duration = .seconds(2.5)) {
        self.idleInterval = idleInterval
    }

    func setActive(_ active: Bool, window: NSWindow?, seconds: Double? = nil) {
        stop()
        guard active, let window else { return }
        if let seconds { idleInterval = .seconds(min(10, max(1, seconds))) }
        self.window = window
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            let top = window.frame.height - event.locationInWindow.y
            if top <= (self.hidden ? 18 : 64) { self.reveal() }
            return event
        }
        reveal()
    }

    private func reveal() {
        lastActivity = .now
        if hidden { restore() }
        guard delay == nil else { return }
        delay = Task { [weak self, idleInterval] in
            while let last = self?.lastActivity {
                do { try await Task.sleep(until: last + idleInterval, clock: .continuous) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                if self.lastActivity != last { continue }
                if self.overToolbar {
                    self.lastActivity = .now
                    continue
                }
                self.delay = nil
                self.hide()
                return
            }
        }
    }

    private var overToolbar: Bool {
        guard let window, window.isKeyWindow else { return false }
        let frame = window.frame
        let toolbar = NSRect(x: 0, y: frame.height - 54, width: frame.width, height: 54)
        return toolbar.contains(window.mouseLocationOutsideOfEventStream)
    }

    private func hide() {
        guard let window else { return }
        titleVisibility = window.titleVisibility
        window.titleVisibility = .hidden
        transparentTitlebar = window.titlebarAppearsTransparent
        window.titlebarAppearsTransparent = true
        hiddenButtons = [.closeButton, .miniaturizeButton, .zoomButton]
            .filter { window.standardWindowButton($0)?.isHidden == false }
        for type in hiddenButtons { window.standardWindowButton(type)?.isHidden = true }
        hidden = true
    }

    private func restore() {
        guard hidden else { return }
        hidden = false
        window?.titleVisibility = titleVisibility
        window?.titlebarAppearsTransparent = transparentTitlebar
        // AppKit can replace the buttons when the toolbar changes.
        for type in hiddenButtons { window?.standardWindowButton(type)?.isHidden = false }
        hiddenButtons.removeAll()
    }

    func stop() {
        delay?.cancel()
        delay = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        restore()
        window = nil
    }
}
