import AppKit
import Combine

/// A pause, a buffering cycle or a manual exit must never trigger re-entry.
enum PlaybackFullScreen {
    case ready, manual, entering, automatic, leaveAfterEntry, cancelledEntry

    mutating func start(eligible: Bool, requested: Bool = false) -> Bool {
        guard self == .ready || (requested && self == .manual) else { return false }
        self = eligible ? .entering : .manual
        return eligible
    }

    mutating func entered() -> Bool {
        if self == .leaveAfterEntry || self == .cancelledEntry {
            self = self == .cancelledEntry ? .manual : .ready
            return true
        }
        if self == .entering { self = .automatic }
        return false
    }

    mutating func relinquish() {
        self = self == .leaveAfterEntry ? .ready : .manual
    }

    mutating func leave(exit: CinemaExit = .leavingPlayer) -> Bool {
        // An explicit cancellation outranks the normal exit preference,
        // including repeated departures while the same Space is entering.
        if self == .cancelledEntry || self == .leaveAfterEntry || (self == .entering && exit != .manual) {
            self = .leaveAfterEntry
            return false
        }
        let restore = self == .automatic && exit != .manual
        self = .ready
        return restore
    }
}

/// Only active while a video is playing in a detail-only window. Let SwiftUI
/// manage the toolbar and use AppKit for the three standard window buttons.
@MainActor
final class ImmersivePlayback: ObservableObject {
    @Published private(set) var hidden = false
    @Published private(set) var pointerActive = false
    private weak var window: NSWindow?
    private var mouseMonitor: Any?
    private var delay: Task<Void, Never>?
    private var lastActivity = ContinuousClock.now
    private var transparentTitlebar = false
    private var hiddenButtons: [NSWindow.ButtonType] = []
    private var titleVisibility = NSWindow.TitleVisibility.visible
    private var idleInterval: Duration
    private var cursorHidden = false
    private var observers: Set<AnyCancellable> = []
    private weak var controls: WindowControls?
    private let dimming = CinemaDimming()
    private let workspace: NotificationCenter
    private var dismissedDimming = false
    private var suspended = false
    private var transitioning = false
    private var trackingMenu = false
    private var sleeping = false
    private var defaultInterval: Duration
    private var fullScreen = PlaybackFullScreen.ready
    private weak var fullScreenWindow: NSWindow?
    private weak var borrowedCinema: WindowControls?
    private var fullScreenObserver: AnyCancellable?
    private weak var fullScreenControls: WindowControls?

    init(idleInterval: Duration = .seconds(2.5), workspace: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.workspace = workspace
        self.idleInterval = idleInterval
        defaultInterval = idleInterval
    }

    func playbackStarted(controls: WindowControls, autoFullScreen: Bool) {
        startCinema(controls: controls, enabled: autoFullScreen, requested: false)
    }

    func toggleCinema(controls: WindowControls) {
        guard let window = controls.window, window.attachedSheet == nil else { return }
        if controls.usingExistingSpace {
            endBorrowedCinema()
            return
        }
        if controls.fullScreen && !controls.cinemaMode {
            controls.borrowFullScreen()
            if controls.usingExistingSpace {
                borrowedCinema = controls
                dismissedDimming = false
                refreshEnvironment()
            }
            return
        }
        guard controls.cinemaMode else {
            startCinema(controls: controls, enabled: true, requested: true)
            return
        }
        // A second press can arrive while AppKit is still creating a Space.
        if fullScreen == .entering || fullScreen == .cancelledEntry {
            fullScreen = .cancelledEntry
        } else if fullScreen == .leaveAfterEntry {
            return
        } else if window.styleMask.contains(.fullScreen) {
            // A manually retained Cinema window can outlive its original title.
            relinquishFullScreen()
            transition(window, entering: false, controls: controls)
        }
    }

    private func startCinema(controls: WindowControls, enabled: Bool, requested: Bool) {
        let window = controls.window
        let eligible = enabled && !controls.miniPlayer && !controls.fullScreen &&
            !controls.cinemaMode && window?.isKeyWindow == true &&
            window?.styleMask.contains(.fullScreen) == false && window?.attachedSheet == nil
        guard fullScreen.start(eligible: eligible, requested: requested), let window else { return }
        controls.prepareCinema(on: controls.preferredCinemaDisplay?.frame)
        guard controls.cinemaMode else {
            fullScreen.relinquish()
            return
        }
        fullScreenWindow = window
        fullScreenControls = controls
        fullScreenObserver = NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification, object: window)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification, object: window))
            .merge(with: NotificationCenter.default.publisher(for: WindowControls.spaceRecovered, object: window))
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window))
            .sink { [weak self, weak window] notification in
                guard let self, let window else { return }
                if notification.name == NSWindow.willExitFullScreenNotification ||
                    notification.name == NSWindow.willCloseNotification ||
                    (notification.name == WindowControls.spaceRecovered && !window.styleMask.contains(.fullScreen)) {
                    self.relinquishFullScreen()
                } else if self.fullScreen.entered() {
                    self.restoreFullScreen()
                }
            }
        transition(window, entering: true, controls: controls)
    }

    // SwiftUI can deliver onChange during NSHostingView.layout. AppKit's
    // full-screen controller must be able to set the window frame outside
    // that layout pass, with the original title bar already restored.
    private func transition(_ target: NSWindow, entering: Bool, controls: WindowControls) {
        if target === window { suspend() }
        DispatchQueue.main.async { [weak target, weak controls, weak self] in
            guard let target, let controls, controls.window === target else { return }
            controls.watchSpaceTransition(on: target)
            guard target.isVisible, target.styleMask.contains(.fullScreen) != entering else { return }
            if entering && self?.fullScreenWindow !== target { return }
            target.toggleFullScreen(nil)
        }
    }

    private func relinquishFullScreen() {
        fullScreen.relinquish()
        clearFullScreenOwner()
    }

    private func clearFullScreenOwner() {
        fullScreenObserver = nil
        fullScreenWindow = nil
        fullScreenControls = nil
    }

    private var exitPreference: CinemaExit {
        let id = (fullScreenWindow ?? borrowedCinema?.window)?.screen.flatMap(CinemaDisplay.identifier)
        return CinemaProfile(screenID: id).exit ?? CinemaExit.preference
    }

    private func endBorrowedCinema() {
        guard let borrowedCinema else { return }
        self.borrowedCinema = nil
        guard borrowedCinema.usingExistingSpace else { return }
        borrowedCinema.releaseFullScreen()
        refreshEnvironment()
    }

    func playbackEnded() {
        guard exitPreference == .titleEnds else { return }
        endBorrowedCinema()
        if fullScreen.leave() { restoreFullScreen() }
    }

    func leavePlayer() {
        let exit = exitPreference
        if exit != .manual { endBorrowedCinema() }
        if fullScreen.leave(exit: exit) { restoreFullScreen() }
        if exit == .manual && fullScreen != .leaveAfterEntry { clearFullScreenOwner() }
    }

    private func restoreFullScreen() {
        defer { clearFullScreenOwner() }
        guard let fullScreenWindow, let fullScreenControls, fullScreenWindow.styleMask.contains(.fullScreen),
              fullScreenWindow.isVisible else { return }
        transition(fullScreenWindow, entering: false, controls: fullScreenControls)
    }

    func setActive(_ active: Bool, window: NSWindow?, seconds: Double? = nil, controls: WindowControls? = nil) {
        stop()
        guard active, let window else { return }
        if let seconds { defaultInterval = .seconds(min(10, max(1, seconds))) }
        self.window = window
        self.controls = controls
        dismissedDimming = false
        sleeping = false
        transitioning = false
        trackingMenu = false
        observeEnvironment(window)
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown,
                                           .scrollWheel, .keyDown]
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, let window = self.window, event.window === window, !self.suspended else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.dismissedDimming = true
                    self.dimming.clear()
                }
                self.activity(revealToolbar: event.keyCode == 48 || event.keyCode == 53)
                return event
            }
            let top = window.frame.height - event.locationInWindow.y
            if event.type == .mouseMoved, window.isKeyWindow {
                let overVideo = top > (self.hidden ? 18 : 64)
                if self.pointerActive != overVideo { self.pointerActive = overVideo }
            }
            self.activity(revealToolbar: top <= (self.hidden ? 18 : 64))
            return event
        }
        refreshEnvironment()
    }

    private func observeEnvironment(_ window: NSWindow) {
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification,
                     NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, WindowControls.spaceRecovered,
                     NSWindow.didChangeScreenNotification, NSWindow.willCloseNotification] {
            center.publisher(for: name, object: window).sink { [weak self] note in
                guard let self else { return }
                switch note.name {
                case NSWindow.willCloseNotification: self.stop()
                case NSWindow.didResignKeyNotification, NSWindow.willBeginSheetNotification: self.suspend()
                case NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification:
                    self.transitioning = true
                    self.suspend()
                case NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, WindowControls.spaceRecovered:
                    self.transitioning = false
                    self.refreshEnvironment()
                default: self.refreshEnvironment()
                }
            }.store(in: &observers)
        }
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            center.publisher(for: name).sink { [weak self] note in
                guard let self else { return }
                self.trackingMenu = note.name == NSMenu.didBeginTrackingNotification
                self.refreshEnvironment()
            }.store(in: &observers)
        }
        workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification).receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshEnvironment() }.store(in: &observers)
        for name in [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification,
                     NSApplication.didChangeScreenParametersNotification] {
            center.publisher(for: name).sink { [weak self] note in
                if note.name == NSApplication.didResignActiveNotification { self?.suspend() }
                else { self?.refreshEnvironment() }
            }.store(in: &observers)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.publisher(for: name).receive(on: RunLoop.main)
                .sink { [weak self] note in
                    guard let self else { return }
                    self.sleeping = note.name == NSWorkspace.willSleepNotification ||
                        note.name == NSWorkspace.screensDidSleepNotification
                    self.refreshEnvironment()
                }.store(in: &observers)
        }
    }

    private func suspend() {
        suspended = true
        delay?.cancel()
        delay = nil
        if pointerActive { pointerActive = false }
        dimming.clear()
        showCursor()
        restore()
    }

    private func refreshEnvironment() {
        suspend()
        guard let window, !sleeping, !transitioning, !trackingMenu, window.attachedSheet == nil,
              !window.isVisible || (window.isKeyWindow && NSApp.isActive && window.isOnActiveSpace) else { return }
        suspended = false
        let id = controls?.cinemaMode == true ? window.screen.flatMap(CinemaDisplay.identifier) : nil
        let profile = CinemaProfile(screenID: id)
        idleInterval = profile.delay.map { .seconds($0) } ?? defaultInterval
        if !dismissedDimming { dimming.apply(to: window, surround: profile.surround, strength: profile.dimStrength) }
        activity(revealToolbar: true)
    }

    private func activity(revealToolbar: Bool) {
        lastActivity = .now
        showCursor()
        if hidden && revealToolbar { restore() }
        guard delay == nil else { return }
        delay = Task { [weak self, idleInterval] in
            while let last = self?.lastActivity {
                do { try await Task.sleep(until: last + idleInterval, clock: .continuous) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                if self.lastActivity != last { continue }
                if self.pointerActive { self.pointerActive = false }
                if self.overToolbar || (self.window?.isKeyWindow == true && NSEvent.pressedMouseButtons != 0) {
                    self.lastActivity = .now
                    continue
                }
                self.delay = nil
                if !self.hidden { self.hide() }
                self.hideCursorIfInsidePlayer()
                return
            }
        }
    }

    private func hideCursorIfInsidePlayer() {
        guard let window, window.isKeyWindow, NSApp.isActive, window.attachedSheet == nil,
              !window.inLiveResize, window.isOnActiveSpace, !trackingMenu,
              !NSWorkspace.shared.isVoiceOverEnabled, !NSWorkspace.shared.isSwitchControlEnabled,
              !(controls?.cinemaMode == true && UserDefaults.standard.bool(forKey: "cinemaKeepCursor")),
              NSEvent.pressedMouseButtons == 0,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
        else { return }
        NSCursor.setHiddenUntilMouseMoves(true)
        cursorHidden = true
    }

    private func showCursor() {
        guard cursorHidden else { return }
        NSCursor.setHiddenUntilMouseMoves(false)
        cursorHidden = false
    }

    private var overToolbar: Bool {
        guard let window, window.isKeyWindow else { return false }
        let frame = window.frame
        let height: CGFloat = hidden ? 18 : 54
        let toolbar = NSRect(x: 0, y: frame.height - height, width: frame.width, height: height)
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
        observers.removeAll()
        suspend()
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        controls = nil
        window = nil
    }
}
