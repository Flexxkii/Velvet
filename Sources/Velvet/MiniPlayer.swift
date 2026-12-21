import SwiftUI

enum MiniPlayerSize: String, CaseIterable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"

    var width: CGFloat {
        switch self {
        case .small: 384
        case .medium: 512
        case .large: 704
        }
    }
}

enum MiniPlayerCorner: String, CaseIterable {
    case topLeft = "Top Left"
    case topRight = "Top Right"
    case bottomLeft = "Bottom Left"
    case bottomRight = "Bottom Right"

    static func near(_ frame: NSRect, in screen: NSRect, distance: CGFloat = 48) -> Self? {
        let left = frame.midX < screen.midX
        let top = frame.midY > screen.midY
        let dx = left ? frame.minX - screen.minX : screen.maxX - frame.maxX
        let dy = top ? screen.maxY - frame.maxY : frame.minY - screen.minY
        guard abs(dx) <= distance, abs(dy) <= distance else { return nil }
        return top ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight)
    }
}

struct MiniPlayerLayout {
    static let minimum = NSSize(width: 320, height: 80)
    var aspect: CGFloat = 16 / 9

    static func aspect(width: Int?, height: Int?) -> CGFloat? {
        guard let width, let height, height > 0 else { return nil }
        let ratio = CGFloat(width) / CGFloat(height)
        return (0.5...4).contains(ratio) ? ratio : nil
    }

    // Preserve the two closest edges on resize, including on secondary displays.
    func frame(width: CGFloat, relativeTo previous: NSRect, in screen: NSRect,
               corner: MiniPlayerCorner? = nil, inset: CGFloat = 24) -> NSRect {
        let w = min(max(Self.minimum.width, width), screen.width, floor(screen.height * aspect))
        let h = (w / aspect).rounded()
        let x, y: CGFloat
        if let corner {
            let dx = min(inset, (screen.width - w) / 2)
            let dy = min(inset, (screen.height - h) / 2)
            x = corner == .topLeft || corner == .bottomLeft ? screen.minX + dx : screen.maxX - w - dx
            y = corner == .topLeft || corner == .topRight ? screen.maxY - h - dy : screen.minY + dy
        } else {
            x = previous.midX < screen.midX ? previous.minX : previous.maxX - w
            y = previous.midY > screen.midY ? previous.maxY - h : previous.minY
        }
        return NSRect(x: max(screen.minX, min(x, screen.maxX - w)),
                      y: max(screen.minY, min(y, screen.maxY - h)), width: w, height: h)
    }
}

/// Intercept both halves of the second click before WebKit can enter full
/// screen. Restore the window only on release, so the up event can't land
/// on a newly revealed main-window control.
struct MiniPlayerClicks {
    enum Action { case pass, consume, restore }
    private var restoring = false

    mutating func down(count: Int, overVideo: Bool) -> Action {
        restoring = count == 2 && overVideo
        return restoring ? .consume : .pass
    }

    mutating func up() -> Action {
        defer { restoring = false }
        return restoring ? .restore : .pass
    }
}

/// WebKit can consume hover events before SwiftUI sees them. Observe only
/// this window's activity, without placing an input surface over the video.
@MainActor
private final class MiniPlayerPointer: ObservableObject {
    @Published private(set) var visible = true
    private var monitor: Any?
    private var task: Task<Void, Never>?
    private var lastMove = ContinuousClock.now
    private weak var window: NSWindow?
    var overControls = false

    func start(controls: WindowControls) {
        stop()
        window = controls.window
        var clicks = MiniPlayerClicks()
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .mouseEntered]
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self, weak controls] event in
            guard let self, let window = self.window, event.window === window,
                  let controls, controls.miniPlayer else { return event }
            self.reveal()
            switch event.type {
            case .leftMouseDown:
                let overVideo = !self.overControls && !controls.showingInfo && !controls.fullScreen &&
                    window.attachedSheet == nil && Self.hitsPlayer(event, in: window)
                return clicks.down(count: event.clickCount, overVideo: overVideo) == .consume ? nil : event
            case .leftMouseUp where clicks.up() == .restore:
                controls.toggleMiniPlayer()
                return nil
            default:
                return event
            }
        }
        reveal()
    }

    private static func hitsPlayer(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard let content = window.contentView, let parent = content.superview else { return false }
        var hit = content.hitTest(parent.convert(event.locationInWindow, from: nil))
        while let view = hit {
            if view is CinemaWebView { return true }
            hit = view.superview
        }
        return false
    }

    func reveal() {
        lastMove = .now
        if !visible { visible = true }
        guard task == nil else { return }
        task = Task { [weak self] in
            while let last = self?.lastMove {
                do { try await Task.sleep(until: last + .seconds(2.5), clock: .continuous) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                if last != self.lastMove { continue }
                if self.overControls && self.window?.isKeyWindow == true {
                    self.lastMove = .now
                    continue
                }
                self.visible = false
                self.task = nil
                return
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window = nil
        overControls = false
    }
}

struct MiniPlayerOverlay: View {
    @ObservedObject var controls: WindowControls
    let reading: Reading
    let history: QualityHistory
    let transport: (TransportCommand) -> Void
    let volumePercent: Int?
    let setVolume: (Double) -> Void
    let seek: (Double, Double) -> Void
    let browser: Browser
    let recent: WatchHistory
    let session: PlaybackSession
    let showEpisodes: () -> Void

    @AppStorage(PlaybackShortcuts.key) private var shortcuts = PlaybackShortcuts()
    @AppStorage("miniPlayerSize") private var size = MiniPlayerSize.medium
    @AppStorage("miniPlayerCorner") private var corner = MiniPlayerCorner.bottomRight
    @AppStorage("skipBackward") private var backward = 10
    @AppStorage("skipForward") private var forward = 10
    @AppStorage("miniPlayerOpacity") private var opacity = 0.9
    @AppStorage("miniPlayerWindowOpacity") private var windowOpacity = 1.0
    @AppStorage("miniPlayerInset") private var inset = 24.0
    @AppStorage("miniPlayerControls") private var layout = MiniPlayerControls.expanded
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @FocusState private var focused: Bool
    @StateObject private var pointer = MiniPlayerPointer()
    @State private var editing = false

    private var visible: Bool {
        pointer.visible || reading.state == "Paused" || focused || editing || voiceOver || switchControl ||
            controls.showingInfo || controls.showingMiniLanguages
    }

    var body: some View {
        // Clear the draggable title bar while leaving Netflix's bottom
        // transport and captions exposed, including on cinematic crops.
        GeometryReader { proxy in
            VStack(spacing: 2) {
                controlBar
                if layout == .expanded {
                    MiniPlayerSliders(reading: reading, volumePercent: volumePercent, setVolume: setVolume,
                                      toggleMute: { transport(.mute) }, seek: seek,
                                      expandVolume: voiceOver || switchControl, editing: $editing)
                }
            }
            .focusSection()
            .focused($focused)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: layout == .expanded ? 360 : 278)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.regularMaterial)
                    .opacity(reduceTransparency || contrast == .increased ? 1 : min(1, max(0.4, opacity)))
            }
            .contentShape(Rectangle())
            .onHover { pointer.overControls = $0 }
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: visible)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: layout)
            .padding(.horizontal, 8)
            .padding(.top, min(34, max(0, proxy.size.height - 72)))
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onAppear { pointer.start(controls: controls) }
        .onDisappear {
            pointer.stop()
            controls.showingMiniLanguages = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            controls.showingMiniLanguages = false
        }
        .onChange(of: reduceTransparency || contrast == .increased ? 1 : windowOpacity, initial: true) { _, value in
            controls.updateMiniPlayerOpacity(value)
        }
        .onChange(of: inset) { controls.updateMiniPlayerInset() }
        .onChange(of: MiniPlayerLayout.aspect(width: reading.width, height: reading.height), initial: true) { _, aspect in
            if let aspect { controls.updateMiniPlayerAspect(aspect) }
        }
        .onChange(of: size) { controls.resizeMiniPlayer(to: size) }
        .onChange(of: corner) { controls.moveMiniPlayer(to: corner) }
    }

    private var controlBar: some View {
        let playing = reading.playingVideo || reading.state == "Buffering"
        return HStack(spacing: 1) {
            actionButton("Exit Mini Player", symbol: "pip.exit", action: controls.toggleMiniPlayer)
                .help("Exit Mini Player (\(shortcuts.label(.mini)))")
                .disabled(controls.fullScreen)
            options
            QualityButton(reading: reading, history: history, showQuality: false, showingInfo: $controls.showingInfo)
                .frame(width: 26)
            Spacer(minLength: 0)
            Group {
                actionButton("Back \(SkipInterval.valid(backward)) seconds", symbol: SkipInterval.icon(backward, forward: false)) { transport(.backward) }
                actionButton(playing ? "Pause" : "Play", symbol: playing ? "pause.fill" : "play.fill") {
                    transport(.toggle)
                }
                .font(.title2)
                actionButton("Forward \(SkipInterval.valid(forward)) seconds", symbol: SkipInterval.icon(forward, forward: true)) { transport(.forward) }
            }
            .disabled(reading.state == nil || reading.state == "Ended")
            Spacer(minLength: 0)
            actionButton("Smart Replay", symbol: "arrow.counterclockwise.circle") {
                session.startReplay(browser: browser, history: recent)
            }
            .disabled(browser.loading || session.offline || reading.state == nil || reading.state == "Ended")
            actionButton("Audio & Subtitles", symbol: "captions.bubble") { controls.showingMiniLanguages = true }
                .disabled(browser.loading)
                .popover(isPresented: $controls.showingMiniLanguages) {
                    LanguagePicker(browser: browser, history: recent, session: session)
                        .labelStyle(.automatic)
                        .buttonStyle(.automatic)
                        .font(.body)
                }
            if layout == .expanded {
                actionButton("Episodes", symbol: "rectangle.stack", action: showEpisodes)
            }
        }
        .font(.title3)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .tint(.primary)
    }

    private func actionButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .help(title)
    }

    private var options: some View {
        Menu {
            Button("Enter Cinema Mode", systemImage: "film", action: controls.toggleCinema)
            Button("Enter Full Screen", systemImage: "arrow.up.left.and.arrow.down.right", action: controls.toggleFullScreen)
            Divider()
            Picker("Controls", selection: $layout) {
                ForEach(MiniPlayerControls.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if layout == .compact {
                Button("Episodes…", action: showEpisodes)
                Button("Mute or Unmute") { transport(.mute) }
            }
            Menu("Window Opacity") {
                ForEach([1.0, 0.85, 0.7, 0.55, 0.4], id: \.self) { value in
                    Button(value.formatted(.percent)) { windowOpacity = value }
                }
            }
            .disabled(reduceTransparency || contrast == .increased)
            Section("Size") {
                ForEach(MiniPlayerSize.allCases, id: \.self) { size in
                    Button(size.rawValue) { controls.resizeMiniPlayer(to: size) }
                }
            }
            Section("Move to Corner") {
                ForEach(MiniPlayerCorner.allCases, id: \.self) { corner in
                    Button(corner.rawValue) { controls.moveMiniPlayer(to: corner) }
                }
            }
        } label: {
            Label("Mini Player Options", systemImage: "ellipsis.circle")
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Controls, opacity, size and position")
    }
}

/// Leave AppKit's draggable title bar in place but show only the video beneath it.
@MainActor
struct MiniPlayerStyle {
    private let title: NSWindow.TitleVisibility
    private let transparent: Bool
    private let buttons: [NSWindow.ButtonType]
    private let aspectRatio: NSSize
    private let increments: NSSize
    private let alpha: CGFloat
    private let previousBehavior: NSWindow.CollectionBehavior?

    init(_ window: NSWindow, followApplications: Bool = false) {
        title = window.titleVisibility
        transparent = window.titlebarAppearsTransparent
        aspectRatio = window.aspectRatio
        increments = window.resizeIncrements
        alpha = window.alphaValue
        previousBehavior = followApplications ? window.collectionBehavior : nil
        if let previousBehavior {
            // Replace mutually exclusive AppKit roles only for the automatic
            // floating window. A normal window stays on its original Space.
            window.collectionBehavior = previousBehavior
                .subtracting([.primary, .auxiliary, .moveToActiveSpace, .fullScreenPrimary, .fullScreenNone])
                .union([.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary])
        }
        buttons = [.closeButton, .miniaturizeButton, .zoomButton]
            .filter { window.standardWindowButton($0)?.isHidden == false }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        for button in buttons { window.standardWindowButton(button)?.isHidden = true }
    }

    func restore(_ window: NSWindow) {
        if let previousBehavior { window.collectionBehavior = previousBehavior }
        window.alphaValue = alpha
        // An unconstrained window reports a zero ratio. Assigning it as
        // a constraint can produce a non-finite frame on full-screen exit.
        if aspectRatio.width > 0 && aspectRatio.height > 0 {
            window.aspectRatio = aspectRatio
        } else {
            window.resizeIncrements = increments.width > 0 && increments.height > 0
                ? increments : NSSize(width: 1, height: 1)
        }
        window.titleVisibility = title
        window.titlebarAppearsTransparent = transparent
        for button in buttons { window.standardWindowButton(button)?.isHidden = false }
    }
}
