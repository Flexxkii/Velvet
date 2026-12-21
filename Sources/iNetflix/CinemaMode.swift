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

    @MainActor var restoredFrame: NSRect {
        let current = screenID.flatMap { id in
            NSScreen.screens.first { CinemaDisplay.identifier($0) == id }?.visibleFrame
        }
        return restored(on: current)
    }
}

struct CinemaDisplay: Identifiable {
    let id: String
    let name: String
    let frame: NSRect
    let headroom: CinemaHeadroom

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

    @MainActor static var preferred: Self? {
        guard let id = UserDefaults.standard.string(forKey: "cinemaDisplay"), !id.isEmpty else { return nil }
        return available.first { $0.id == id }
    }
}

private enum CinemaInfoFields: String, CaseIterable {
    case all = "Title, progress and quality"
    case title = "Title and progress"
    case quality = "Progress and quality"
    case progress = "Progress only"
}

struct CinemaSettings: View {
    @AppStorage("autoFullScreen") private var automatic = false
    @AppStorage("cinemaDisplay") private var display = ""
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
                Text("Current display").tag("")
                ForEach(displays) { screen in
                    Text(screen.name).tag(screen.id)
                }
                if !display.isEmpty && !displays.contains(where: { $0.id == display }) {
                    Text("Disconnected · using current display").tag(display)
                }
            }
            Picker("Exit full screen", selection: $exit) {
                ForEach(CinemaExit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Keep the pointer visible in Cinema Mode", isOn: $keepCursor)
            Toggle("Silence iNetflix notices and playback overlays", isOn: $quiet)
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
        let quality = !qualityOverlay && (fields == .all || fields == .quality) ? reading.toolbarQuality : nil
        let heading = fields == .all || fields == .title ? title : nil
        if enabled, reading.playingVideo, heading != nil || timeline != nil || quality != nil {
            HStack(spacing: 10) {
                if let heading { Text(heading).lineLimit(1) }
                if let timeline {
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
