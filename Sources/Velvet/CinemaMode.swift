import ColorSync
import SwiftUI

enum CinemaExit: String, CaseIterable {
    case leavingPlayer = "When leaving the player"
    case titleEnds = "When the title ends"
    case manual = "Manually"

    static var preference: Self {
        UserDefaults.standard.string(forKey: "cinemaExit").flatMap(Self.init) ?? .leavingPlayer
    }
}

/// Keep the window's offset on its original display if the user rearranges
/// monitors while watching on a different one. Fitting handles disconnection.
struct CinemaOrigin {
    let frame: NSRect
    let screenID: String?
    let visibleFrame: NSRect?

    func restored(on current: NSRect?) -> NSRect {
        guard let current, let visibleFrame else { return frame }
        return frame.offsetBy(dx: current.minX - visibleFrame.minX, dy: current.maxY - visibleFrame.maxY)
    }

    @MainActor func fittedFrame(displays: [(id: String?, bounds: NSRect)], fallback: NSRect, minimum: NSSize) -> NSRect {
        // A resolution change can put the old midpoint on another display.
        // Keep the original display authoritative while it is still connected.
        let current = screenID.flatMap { id in
            displays.first { $0.id == id && !$0.bounds.isEmpty }?.bounds
        }
        let midpoint = NSPoint(x: frame.midX, y: frame.midY)
        let display = current ?? displays.first { $0.bounds.contains(midpoint) }?.bounds ?? fallback
        return WindowControls.fitted(restored(on: current), minimum: minimum, screen: display)
    }
}

enum CinemaFallback: String, CaseIterable {
    case current = "Current Display"
    case hdr = "Most HDR Headroom"
    case largest = "Largest Display"
}

struct CinemaDisplay: Identifiable {
    let id: String
    let name: String
    let frame: NSRect
    let headroom: CinemaHeadroom

    init(id: String, name: String, frame: NSRect, headroom: CinemaHeadroom) {
        self.id = id
        self.name = name
        self.frame = frame
        self.headroom = headroom
    }

    // Screen numbers and ordering can change after reconnecting a display.
    @MainActor static func identifier(_ screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number) else { return nil }
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }

    @MainActor init?(_ screen: NSScreen, index: Int) {
        guard let id = Self.identifier(screen) else { return nil }
        self.id = id
        name = "\(index + 1) · \(screen.localizedName)"
        frame = screen.visibleFrame
        headroom = CinemaHeadroom(current: screen.maximumExtendedDynamicRangeColorComponentValue,
                                  potential: screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
    }

    @MainActor static var available: [Self] {
        NSScreen.screens.enumerated().compactMap { Self($0.element, index: $0.offset) }
    }

    static func select(from screens: [Self], preferred: String?, current: String?, fallback: CinemaFallback) -> Self? {
        let connected = screens.filter { $0.frame.width > 0 && $0.frame.height > 0 }
        if let match = connected.first(where: { $0.id == preferred }) { return match }
        let active = connected.first { $0.id == current } ?? connected.first
        guard fallback != .current else { return active }
        // Prefer stable potential headroom. Instantaneous brightness varies
        // with ambient light and the content currently on screen.
        func score(_ screen: Self) -> Double {
            if fallback == .largest { return screen.frame.width * screen.frame.height }
            return screen.headroom.potential.isFinite ? max(1, screen.headroom.potential) : 1
        }
        return connected.reduce(active) { winner, candidate in
            guard let winner else { return candidate }
            return score(candidate) > score(winner) ? candidate : winner
        }
    }

    @MainActor static func preferred(for screen: NSScreen?, defaults: UserDefaults) -> Self? {
        let fallback = defaults.string(forKey: "cinemaFallback").flatMap(CinemaFallback.init) ?? .current
        return select(from: available, preferred: defaults.string(forKey: "cinemaDisplay"),
                      current: screen.flatMap(identifier), fallback: fallback)
    }
}

private enum CinemaInfoFields: String, CaseIterable {
    case minimal = "Time and quality"
    case all = "Title, progress and quality"
    case title = "Title and progress"
    case quality = "Progress and quality"
    case progress = "Progress only"
}

struct CinemaSettings: View {
    @AppStorage("autoFullScreen") private var automatic = false
    @AppStorage("cinemaDisplay") private var display = ""
    @AppStorage("cinemaFallback") private var fallback = CinemaFallback.current
    @AppStorage("cinemaFade") private var fade = false
    @AppStorage("cinemaExit") private var exit = CinemaExit.leavingPlayer
    @AppStorage("cinemaPointerInfo") private var showInfo = false
    @AppStorage("cinemaInfoFields") private var fields = CinemaInfoFields.all
    @AppStorage("cinemaQuiet") private var quiet = false
    @AppStorage("cinemaKeepCursor") private var keepCursor = false
    @State private var displays = CinemaDisplay.available
    @State private var editingDisplay = ""

    var body: some View {
        Section {
            Toggle("Enter full screen when playback starts", isOn: $automatic)
            Picker("Preferred display", selection: $display) {
                Text("Automatic").tag("")
                ForEach(displays) { screen in
                    Text(screen.name).tag(screen.id)
                }
                if !display.isEmpty && !displays.contains(where: { $0.id == display }) {
                    Text("Disconnected · using fallback").tag(display)
                }
            }
            Picker(display.isEmpty ? "Choose automatically" : "If disconnected", selection: $fallback) {
                ForEach(CinemaFallback.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Exit full screen", selection: $exit) {
                ForEach(CinemaExit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Keep the pointer visible in Cinema Mode", isOn: $keepCursor)
            Toggle("Fade through black during Cinema transitions", isOn: $fade)
                .help("Reduce Motion disables this effect.")
            Toggle("Silence Velvet notices and playback overlays", isOn: $quiet)
            Toggle("Show playback information on pointer movement", isOn: $showInfo)
            if showInfo {
                Picker("Show over video", selection: $fields) {
                    ForEach(CinemaInfoFields.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
        } header: {
            Text("Cinema Mode")
        } footer: {
            Text("Use the Playback menu to enter or exit Cinema Mode. Silencing notices keeps playback prompts available and leaves macOS notifications unchanged.")
        }
        .onAppear { displays = CinemaDisplay.available }
        .onChange(of: display) { editingDisplay = display }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = CinemaDisplay.available
        }
        if let screen = displays.first(where: { $0.id == editingDisplay }) ??
            displays.first(where: { $0.id == display }) ?? displays.first {
            Section {
                Picker("Display", selection: Binding(get: { screen.id }, set: { editingDisplay = $0 })) {
                    ForEach(displays) { Text($0.name).tag($0.id) }
                }
                CinemaDisplaySettings(screen: screen).id(screen.id)
            } header: {
                Text("Settings for each Cinema Mode display")
            } footer: {
                Text("Movie blacks out other displays and exits at the end of the title. Desk keeps other displays visible. Pause, switch apps or press Esc to clear the surround. Check ⌘I for the Netflix stream format.")
            }
        }
    }
}

struct CinemaPointerInfo: View {
    @ObservedObject var immersion: ImmersivePlayback
    let reading: Reading
    let title: String?
    @AppStorage("cinemaPointerInfo") private var enabled = false
    @AppStorage("cinemaInfoFields") private var fields = CinemaInfoFields.all
    @AppStorage("showQualityOverlay") private var qualityOverlay = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let timeline = PlaybackTimeline(reading)
        let minimal = fields == .minimal
        let quality = minimal || (!qualityOverlay && (fields == .all || fields == .quality)) ? reading.toolbarQuality : nil
        let heading = fields == .all || fields == .title ? title : nil
        if enabled, reading.playingVideo, minimal || heading != nil || timeline != nil || quality != nil {
            HStack(spacing: 10) {
                if let heading { Text(heading).lineLimit(1) }
                if minimal {
                    TimelineView(.everyMinute) { context in
                        Text(context.date, style: .time).monospacedDigit().fixedSize()
                    }
                    if quality != nil { Divider().frame(height: 12) }
                } else if let timeline {
                    Text("\(timeline.timestamp(timeline.position)) / \(timeline.timestamp(timeline.duration))")
                        .monospacedDigit().fixedSize()
                }
                if let quality {
                    Text(quality).fixedSize()
                }
            }
            .font(.callout.weight(.medium))
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .frame(maxWidth: 450, alignment: .leading)
            .padding(.leading, 20).padding(.top, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(!immersion.pointerActive)
            .opacity(immersion.pointerActive ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: immersion.pointerActive)
        }
    }
}
