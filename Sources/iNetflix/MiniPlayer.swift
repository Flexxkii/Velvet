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

    static func near(_ frame: NSRect, in screen: NSRect) -> Self? {
        let left = frame.midX < screen.midX
        let top = frame.midY > screen.midY
        let dx = left ? frame.minX - screen.minX : screen.maxX - frame.maxX
        let dy = top ? screen.maxY - frame.maxY : frame.minY - screen.minY
        guard abs(dx) <= 48, abs(dy) <= 48 else { return nil }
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
               corner: MiniPlayerCorner? = nil) -> NSRect {
        let w = min(max(Self.minimum.width, width), screen.width, floor(screen.height * aspect))
        let h = (w / aspect).rounded()
        let x, y: CGFloat
        if let corner {
            let dx = min(24, (screen.width - w) / 2)
            let dy = min(24, (screen.height - h) / 2)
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

    func start(window: NSWindow?) {
        stop()
        self.window = window
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .mouseEntered]) { [weak self] event in
            if let self, let window = self.window, event.window === window { self.reveal() }
            return event
        }
        reveal()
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

    @AppStorage("miniPlayerSize") private var size = MiniPlayerSize.medium
    @AppStorage("miniPlayerCorner") private var corner = MiniPlayerCorner.bottomRight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @FocusState private var focused: Bool
    @StateObject private var pointer = MiniPlayerPointer()

    private var visible: Bool {
        pointer.visible || reading.state == "Paused" || focused || voiceOver || switchControl || controls.showingInfo
    }

    var body: some View {
        // Clear the draggable title bar while leaving Netflix's bottom
        // transport and captions exposed, including on cinematic crops.
        GeometryReader { proxy in
            controlBar
                .onHover { pointer.overControls = $0 }
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: visible)
                .padding(.top, min(34, max(0, (proxy.size.height - 42) / 2)))
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .onAppear { pointer.start(window: controls.window) }
        .onDisappear { pointer.stop() }
        .onChange(of: MiniPlayerLayout.aspect(width: reading.width, height: reading.height), initial: true) { _, aspect in
            if let aspect { controls.updateMiniPlayerAspect(aspect) }
        }
        .onChange(of: size) { controls.resizeMiniPlayer(to: size) }
        .onChange(of: corner) { controls.moveMiniPlayer(to: corner) }
    }

    private var controlBar: some View {
        let playing = reading.playingVideo || reading.state == "Buffering"
        return HStack(spacing: 6) {
            Button("Exit Mini Player", systemImage: "pip.exit", action: controls.toggleMiniPlayer)
                .help("Exit Mini Player (⇧⌘M)")
                .disabled(controls.fullScreen)
            options
            Divider().frame(height: 18)
            Group {
                transportButton("Back 10 seconds", symbol: "gobackward.10", command: .backward)
                transportButton(playing ? "Pause" : "Play", symbol: playing ? "pause.fill" : "play.fill", command: .toggle)
                    .font(.title2)
                transportButton("Forward 10 seconds", symbol: "goforward.10", command: .forward)
            }
            .disabled(reading.state == nil || reading.state == "Ended")
            Divider().frame(height: 18)
            QualityButton(reading: reading, history: history, showQuality: false, showingInfo: $controls.showingInfo)
        }
        .font(.title3)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .tint(.primary)
        .focusSection()
        .focused($focused)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
    }

    private func transportButton(_ title: String, symbol: String, command: TransportCommand) -> some View {
        Button {
            transport(command)
        } label: {
            Label(title, systemImage: symbol)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .help(title)
    }

    private var options: some View {
        Menu {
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
            Label("Size and Position", systemImage: "rectangle.expand.vertical")
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Size and position")
    }
}

/// Leave AppKit's draggable title bar in place but show only the video beneath it.
@MainActor
struct MiniPlayerStyle {
    private let title: NSWindow.TitleVisibility
    private let transparent: Bool
    private let buttons: [NSWindow.ButtonType]
    private let aspectRatio: NSSize

    init(_ window: NSWindow) {
        title = window.titleVisibility
        transparent = window.titlebarAppearsTransparent
        aspectRatio = window.aspectRatio
        buttons = [.closeButton, .miniaturizeButton, .zoomButton]
            .filter { window.standardWindowButton($0)?.isHidden == false }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        for button in buttons { window.standardWindowButton(button)?.isHidden = true }
    }

    func restore(_ window: NSWindow) {
        window.aspectRatio = aspectRatio
        window.titleVisibility = title
        window.titlebarAppearsTransparent = transparent
        for button in buttons { window.standardWindowButton(button)?.isHidden = false }
    }
}
