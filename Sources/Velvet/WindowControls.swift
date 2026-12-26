import SwiftUI

@MainActor
final class WindowControls: NSObject, ObservableObject {
    @Published var columns: NavigationSplitViewVisibility
    @Published var showingInfo = false
    @Published var showingMiniLanguages = false
    @Published var floating = false
    @Published private(set) var miniPlayer = false
    @Published private(set) var fullScreen = false
    @Published private(set) var cinemaMode = false
    @Published private(set) var cinemaRequest = 0
    @Published private(set) var cinemaBlack = false
    var quietCinema: Bool { cinemaMode && defaults.bool(forKey: "cinemaQuiet") }
    @Published private(set) var minimized = false
    private(set) weak var window: NSWindow?
    let fullScreenToolbar = FullScreenToolbar()

    private let defaults: UserDefaults
    private var beforePlayback: NavigationSplitViewVisibility?
    private var beforeCinema: NavigationSplitViewVisibility?
    private var cinemaOrigin: CinemaOrigin?
    private var beforeMini: NavigationSplitViewVisibility?
    private var changingSize = false
    private var miniLayout = MiniPlayerLayout()
    private var miniStyle: MiniPlayerStyle?
    private var followApplications = false
    private var pendingSnap: Task<Void, Never>?
    private var displayRecovery: Task<Void, Never>?
    private enum Destination { case mini, cinema, fullScreen }
    private var destination: Destination?
    private var switchRevision = 0
    private var changingSpace = false
    private var spaceTimeout: Task<Void, Never>?
    static let spaceRecovered = Notification.Name("Velvet.WindowControls.spaceRecovered")
    private var switchTimeout: Task<Void, Never>?
    private var revealTask: Task<Void, Never>?
    private(set) var usingExistingSpace = false
    private var frameKey: String { miniPlayer ? "miniPlayerFrame" : "playerFrame" }
    var minimum: CGSize { miniPlayer ? MiniPlayerLayout.minimum : CGSize(width: 760, height: 450) }
    private var miniSize: MiniPlayerSize {
        defaults.string(forKey: "miniPlayerSize").flatMap(MiniPlayerSize.init) ?? .medium
    }
    private var miniCorner: MiniPlayerCorner {
        defaults.string(forKey: "miniPlayerCorner").flatMap(MiniPlayerCorner.init) ?? .bottomRight
    }
    private var miniInset: CGFloat {
        min(48, max(0, defaults.object(forKey: "miniPlayerInset") as? Double ?? 24))
    }

    func toggleCinema() {
        guard !minimized, window?.attachedSheet == nil else { return }
        if !cinemaMode && (miniPlayer || changingSize || changingSpace ||
            (fullScreen && preferredCinemaDisplay?.frame != window?.screen?.visibleFrame)) {
            switchThroughWindow(to: .cinema)
            return
        }
        cinemaRequest += 1
    }

    var preferredCinemaDisplay: CinemaDisplay? {
        CinemaDisplay.preferred(for: window?.screen, defaults: defaults)
    }

    func toggleFullScreen() {
        guard !minimized, window?.attachedSheet == nil else { return }
        if miniPlayer || changingSize {
            switchThroughWindow(to: .fullScreen)
        } else if !changingSpace, let window {
            requestFullScreen(!fullScreen, on: window)
        }
    }

    private func requestFullScreen(_ enter: Bool, on target: NSWindow) {
        // A menu action or a SwiftUI layout callback can run inside AppKit's
        // frame update. Never ask the Space controller to resize reentrantly.
        DispatchQueue.main.async { [weak self, weak target, switchRevision] in
            guard let self, self.switchRevision == switchRevision, let target,
                  self.window === target, target.isVisible,
                  target.attachedSheet == nil, !target.isMiniaturized, !self.miniPlayer,
                  !self.changingSpace, !self.changingSize,
                  target.styleMask.contains(.fullScreen) != enter else { return }
            target.toggleFullScreen(nil)
        }
    }

    /// Only one operation may own the window frame at a time. Mini restores
    /// its aspect constraint and normal frame first. A full-screen Space
    /// releases the window only on didExit, even if its style mask changed.
    private func switchThroughWindow(to mode: Destination) {
        guard let window, !minimized, window.attachedSheet == nil else { return }
        destination = mode
        switchTimeout?.cancel()
        switchTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.cancelModeSwitch()
        }
        if miniPlayer { changeMiniPlayer() }
        else if !changingSize && !changingSpace && fullScreen { requestFullScreen(false, on: window) }
    }

    private func resumeModeSwitch() {
        guard destination != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let mode = self.destination, let window = self.window,
                  !self.changingSize, !self.changingSpace, !self.miniPlayer, !self.fullScreen,
                  !self.cinemaMode, !self.minimized, window.attachedSheet == nil else { return }
            self.cancelModeSwitch()
            switch mode {
            case .mini: self.changeMiniPlayer()
            case .cinema: self.cinemaRequest += 1
            case .fullScreen: self.requestFullScreen(true, on: window)
            }
        }
    }

    func cancelModeSwitch() {
        switchRevision += 1
        destination = nil
        switchTimeout?.cancel()
        switchTimeout = nil
        revealVideo()
    }

    private func fadeVideo() {
        guard cinemaMode, defaults.bool(forKey: "cinemaFade"),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        revealTask?.cancel()
        cinemaBlack = true
        // A rejected or interrupted AppKit toggle may omit the did notification.
        revealTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.revealVideo()
        }
    }

    private func revealVideo() {
        revealTask?.cancel()
        revealTask = nil
        if cinemaBlack { cinemaBlack = false }
    }

    // AppKit can omit completion after an interrupted Space animation. A
    // Cinema request also needs coverage if AppKit never even sends "will".
    func watchSpaceTransition(on target: NSWindow) {
        guard window === target else { return }
        spaceTimeout?.cancel()
        spaceTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.recoverInterruptedSpace()
        }
    }

    private func endSpaceTransition() {
        spaceTimeout?.cancel()
        spaceTimeout = nil
        changingSpace = false
        revealVideo()
    }

    func recoverInterruptedSpace() {
        guard spaceTimeout != nil, let window else { return }
        // Drop queued shortcuts rather than replaying them after a timeout.
        cancelModeSwitch()
        settleSpace(on: window, fullScreen: window.styleMask.contains(.fullScreen))
        NotificationCenter.default.post(name: Self.spaceRecovered, object: window)
    }

    private func settleSpace(on window: NSWindow, fullScreen: Bool) {
        endSpaceTransition()
        self.fullScreen = fullScreen
        if fullScreen {
            fullScreenToolbar.install(on: window)
            if destination != nil { requestFullScreen(false, on: window) }
        } else {
            fullScreenToolbar.remove()
            if cinemaMode { finishCinema() }
            else if changingSize { applyFrame() }
            resumeModeSwitch()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        columns = defaults.bool(forKey: "sidebarCollapsed") ? .detailOnly : .all
        super.init()
    }

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        fullScreenToolbar.remove()
        cancelModeSwitch()
        endSpaceTransition()
        usingExistingSpace = false
        pendingSnap?.cancel()
        displayRecovery?.cancel()
        if let oldWindow = self.window { miniStyle?.restore(oldWindow) }
        miniStyle = nil
        cinemaMode = false
        cinemaOrigin = nil
        restoreCinemaSidebar()
        let center = NotificationCenter.default
        center.removeObserver(self)
        center.addObserver(self, selector: #selector(displaysChanged(_:)),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.removeObserver(self)
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(displaysChanged(_:)), name: event, object: nil)
        }
        self.window = window
        minimized = window.isMiniaturized
        fullScreen = window.styleMask.contains(.fullScreen)
        if fullScreen { fullScreenToolbar.install(on: window) }
        for notification in [NSWindow.didEndLiveResizeNotification, NSWindow.didMoveNotification,
                             NSWindow.didResizeNotification, NSWindow.willCloseNotification,
                             NSWindow.willEnterFullScreenNotification, NSWindow.didEnterFullScreenNotification,
                             NSWindow.willExitFullScreenNotification, NSWindow.didExitFullScreenNotification,
                             NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            center.addObserver(self, selector: #selector(windowChanged(_:)), name: notification, object: window)
        }
        applyFrame()
    }

    @objc private func windowChanged(_ notification: Notification) {
        guard let window else { return }
        switch notification.name {
        case NSWindow.willEnterFullScreenNotification:
            watchSpaceTransition(on: window)
            changingSpace = true
            fullScreen = true
            fadeVideo()
        case NSWindow.didEnterFullScreenNotification:
            settleSpace(on: window, fullScreen: true)
        case NSWindow.willExitFullScreenNotification:
            watchSpaceTransition(on: window)
            changingSpace = true
            fullScreenToolbar.remove()
            fadeVideo()
        case NSWindow.didExitFullScreenNotification:
            settleSpace(on: window, fullScreen: false)
        case NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification:
            minimized = window.isMiniaturized
        case NSWindow.didMoveNotification where miniPlayer && !changingSize && !window.inLiveResize:
            saveFrame()
            snapAfterDrag(window)
        case NSWindow.willCloseNotification:
            fullScreenToolbar.remove()
            endSpaceTransition()
            cancelModeSwitch()
            pendingSnap?.cancel()
            displayRecovery?.cancel()
            saveFrame()
        default:
            if !window.inLiveResize { saveFrame() }
        }
    }

    // Let AppKit migrate a full-screen space first. If that leaves the
    // player stranded, exit the owned space and restore a fitted window.
    @objc private func displaysChanged(_ notification: Notification) {
        guard cinemaMode else { return }
        displayRecovery?.cancel()
        displayRecovery = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            guard let self, self.cinemaMode, !self.changingSpace,
                  let window = self.window, !window.isMiniaturized else { return }
            guard !NSScreen.screens.isEmpty else { return }
            if !window.styleMask.contains(.fullScreen) {
                self.finishCinema()
            } else if Self.needsDisplayFallback(window.frame, displays: NSScreen.screens.map(\.frame)) {
                self.switchThroughWindow(to: .cinema)
            }
        }
    }

    static func needsDisplayFallback(_ frame: NSRect, displays: [NSRect]) -> Bool {
        let midpoint = NSPoint(x: frame.midX, y: frame.midY)
        return !displays.isEmpty && !displays.contains { $0.contains(midpoint) }
    }

    func saveFrame() {
        guard let window, !fullScreen, !cinemaMode, !changingSize, !window.isMiniaturized,
              !window.styleMask.contains(.fullScreen), window.frame.width >= minimum.width,
              window.frame.height >= minimum.height else { return }
        defaults.set(NSStringFromRect(window.frame), forKey: frameKey)
        if miniPlayer {
            // A new preference overrides just that part of a saved custom frame.
            defaults.set(miniSize.rawValue, forKey: "miniPlayerFrameSize")
            defaults.set(miniCorner.rawValue, forKey: "miniPlayerFrameCorner")
            defaults.set(miniInset, forKey: "miniPlayerFrameInset")
        }
    }

    static func fitted(_ frame: NSRect, minimum: NSSize, screen: NSRect) -> NSRect {
        let w = min(screen.width, max(frame.width, minimum.width))
        let h = min(screen.height, max(frame.height, minimum.height))
        return NSRect(x: max(screen.minX, min(frame.minX, screen.maxX - w)),
                      y: max(screen.minY, min(frame.minY, screen.maxY - h)), width: w, height: h)
    }

    // Keep temporary display moves out of the regular and Mini Player frame
    // preferences. AppKit restores the frame on the *destination* display.
    func prepareCinema(on display: NSRect?) {
        guard let window, !miniPlayer, !fullScreen, !cinemaMode, !changingSize else { return }
        saveFrame()
        showingInfo = false
        cinemaOrigin = CinemaOrigin(frame: window.frame, screenID: window.screen.flatMap(CinemaDisplay.identifier),
                                    visibleFrame: window.screen?.visibleFrame)
        cinemaMode = true
        beforeCinema = columns
        columns = .detailOnly
        guard let display, display != window.screen?.visibleFrame else { return }
        let frame = window.frame
        let centered = NSRect(x: display.midX - frame.width / 2, y: display.midY - frame.height / 2,
                              width: frame.width, height: frame.height).integral
        window.setFrame(Self.fitted(centered, minimum: minimum, screen: display), display: true)
    }

    /// If macOS is already full screen on the selected display, borrow that
    /// Space. Toggling Cinema off should leave the user's original Space open.
    func borrowFullScreen() {
        guard fullScreen, !changingSpace, !cinemaMode, !miniPlayer else { return }
        showingInfo = false
        beforeCinema = columns
        columns = .detailOnly
        usingExistingSpace = true
        cinemaMode = true
    }

    func releaseFullScreen() {
        guard usingExistingSpace else { return }
        usingExistingSpace = false
        cinemaMode = false
        restoreCinemaSidebar()
    }

    func finishCinema() {
        guard cinemaMode, window?.styleMask.contains(.fullScreen) == false else { return }
        displayRecovery?.cancel()
        changingSpace = false
        usingExistingSpace = false
        revealVideo()
        fullScreen = false
        cinemaMode = false
        restoreCinemaSidebar()
        applyFrame()
        cinemaOrigin = nil
        saveFrame()
    }

    private func restoreCinemaSidebar() {
        guard let previous = beforeCinema else { return }
        beforeCinema = nil
        columns = previous
    }

    // Resize the same window and web view. The split view needs one layout
    // cycle to release its full-size minimum before shrinking the player.
    func applyFrame() {
        guard let window, !fullScreen, !cinemaMode else { return }
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0 == window.screen }) ?? screens.first else { return }
        changingSize = true
        defer {
            changingSize = false
            resumeModeSwitch()
        }
        let saved = defaults.string(forKey: frameKey).map(NSRectFromString)
        let target = saved ?? window.frame
        let display = screens.first { $0.visibleFrame.contains(NSPoint(x: target.midX, y: target.midY)) } ?? screen
        let fitted: NSRect
        if miniPlayer {
            if miniStyle == nil { miniStyle = MiniPlayerStyle(window, followApplications: followApplications) }
            updateMiniPlayerOpacity(defaults.object(forKey: "miniPlayerWindowOpacity") as? Double ?? 1)
            let oldSize = defaults.string(forKey: "miniPlayerFrameSize") ?? MiniPlayerSize.medium.rawValue
            let oldCorner = defaults.string(forKey: "miniPlayerFrameCorner") ?? MiniPlayerCorner.bottomRight.rawValue
            let useSize = saved == nil || oldSize != miniSize.rawValue
            let oldInset = defaults.object(forKey: "miniPlayerFrameInset") as? Double ?? 24
            let useCorner = saved == nil || oldCorner != miniCorner.rawValue || oldInset != miniInset
            window.aspectRatio = NSSize(width: miniLayout.aspect, height: 1)
            fitted = miniLayout.frame(width: useSize ? miniSize.width : target.width, relativeTo: target,
                                      in: display.visibleFrame, corner: useCorner ? miniCorner : nil, inset: miniInset)
        } else if let cinemaOrigin {
            fitted = cinemaOrigin.fittedFrame(
                displays: screens.map { (CinemaDisplay.identifier($0), $0.visibleFrame) },
                fallback: screen.visibleFrame, minimum: minimum
            )
        } else {
            fitted = Self.fitted(target, minimum: minimum, screen: display.visibleFrame)
        }
        window.level = miniPlayer || floating ? .floating : .normal
        // A synchronous resize animation blocks playback controls and forces
        // the video surface through intermediate sizes on every mode change.
        transition(window, to: fitted, animate: false)
        if miniPlayer {
            // SwiftUI can briefly apply the outgoing toolbar's minimum height
            // after a title change. Recheck once after the new layout commits.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, self.miniPlayer,
                      !self.changingSize, !self.changingSpace, !self.fullScreen, !self.cinemaMode,
                      !window.inLiveResize, window.frame.width == fitted.width,
                      window.frame.height > fitted.height + 1 else { return }
                self.adjustMiniPlayer(animate: false)
            }
        }
    }

    private func transition(_ window: NSWindow, to frame: NSRect, animate: Bool) {
        guard window.frame != frame else { return }
        let smooth = animate && window.isVisible && window.isOnActiveSpace &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(frame, display: true, animate: smooth)
    }

    func updateMiniPlayerOpacity(_ value: Double) {
        guard miniPlayer, miniStyle != nil, let window else { return }
        let workspace = NSWorkspace.shared
        let opaque = workspace.accessibilityDisplayShouldReduceTransparency ||
            workspace.accessibilityDisplayShouldIncreaseContrast
        window.alphaValue = opaque || !value.isFinite ? 1 : min(1, max(0.4, value))
    }

    func updateMiniPlayerInset() {
        guard let window, let screen = window.screen else { return }
        let nearest = MiniPlayerCorner.near(window.frame, in: screen.visibleFrame)
        adjustMiniPlayer(corner: nearest ?? miniCorner, animate: false)
    }

    func applicationSwitched(playing: Bool) {
        guard playing, defaults.bool(forKey: "miniPlayerAuto"), !NSApp.isHidden, destination == nil,
              !miniPlayer, !fullScreen, !cinemaMode, !minimized, !changingSize, !showingInfo,
              let window, window.isVisible, !window.isMiniaturized, !window.inLiveResize,
              window.attachedSheet == nil, !window.styleMask.contains(.fullScreen) else { return }
        followApplications = true
        toggleMiniPlayer()
    }

    func updateMiniPlayerAspect(_ aspect: CGFloat) {
        guard miniPlayer, aspect != miniLayout.aspect else { return }
        miniLayout.aspect = aspect
        adjustMiniPlayer()
    }

    func resizeMiniPlayer(to size: MiniPlayerSize) {
        defaults.set(size.rawValue, forKey: "miniPlayerSize")
        adjustMiniPlayer(width: size.width)
    }

    func moveMiniPlayer(to corner: MiniPlayerCorner) {
        defaults.set(corner.rawValue, forKey: "miniPlayerCorner")
        adjustMiniPlayer(corner: corner)
    }

    private func adjustMiniPlayer(width: CGFloat? = nil, corner: MiniPlayerCorner? = nil, animate: Bool = true) {
        guard miniPlayer, !changingSize, !fullScreen, let window, let screen = window.screen else { return }
        let target = miniLayout.frame(width: width ?? window.frame.width, relativeTo: window.frame,
                                      in: screen.visibleFrame, corner: corner, inset: miniInset)
        changingSize = true
        window.aspectRatio = NSSize(width: miniLayout.aspect, height: 1)
        transition(window, to: target, animate: animate)
        changingSize = false
        saveFrame()
    }

    private func snapAfterDrag(_ window: NSWindow) {
        pendingSnap?.cancel()
        let distance = min(96, max(16, defaults.object(forKey: "miniPlayerSnapDistance") as? Double ?? 48))
        guard !fullScreen, !minimized, defaults.object(forKey: "miniPlayerSnap") as? Bool != false,
              let screen = window.screen,
              let corner = MiniPlayerCorner.near(window.frame, in: screen.visibleFrame, distance: distance) else { return }
        // AppKit can post didMove before the user releases the title bar.
        pendingSnap = Task { [weak self, weak window, frame = window.frame] in
            while NSEvent.pressedMouseButtons & 1 != 0 {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            guard !Task.isCancelled, let window, window.frame == frame, !window.inLiveResize else { return }
            self?.adjustMiniPlayer(corner: corner)
        }
    }

    func toggleMiniPlayer() {
        if !miniPlayer && (fullScreen || cinemaMode || changingSpace) {
            switchThroughWindow(to: .mini)
            return
        }
        cancelModeSwitch()
        changeMiniPlayer()
    }

    private func changeMiniPlayer() {
        pendingSnap?.cancel()
        saveFrame()
        changingSize = true
        showingInfo = false
        showingMiniLanguages = false
        if miniPlayer {
            followApplications = false
            if let window { miniStyle?.restore(window) }
            miniStyle = nil
            miniLayout = MiniPlayerLayout()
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
        if (!whileWatching || beforePlayback == nil) && beforeCinema == nil && !miniPlayer {
            defaults.set(columns == .detailOnly, forKey: "sidebarCollapsed")
        }
    }

    func playerChanged(active: Bool, hideSidebar: Bool) {
        showingInfo = false
        if !active { cancelModeSwitch() }
        if !active && miniPlayer { toggleMiniPlayer() }
        if !active { restoreCinemaSidebar() }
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
