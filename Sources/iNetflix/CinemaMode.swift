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

struct CinemaDisplay: Identifiable {
    let id: String
    let name: String
    let frame: NSRect

    // Screen numbers and ordering can change after reconnecting a display.
    @MainActor init?(_ screen: NSScreen, index: Int) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number) else { return nil }
        id = CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
        name = "\(index + 1) · \(screen.localizedName)"
        frame = screen.visibleFrame
    }

    @MainActor static var available: [Self] {
        NSScreen.screens.enumerated().compactMap { Self($0.element, index: $0.offset) }
    }

    @MainActor static var preferred: Self? {
        guard let id = UserDefaults.standard.string(forKey: "cinemaDisplay"), !id.isEmpty else { return nil }
        return available.first { $0.id == id }
    }
}

struct CinemaSettings: View {
    @AppStorage("autoFullScreen") private var automatic = false
    @AppStorage("cinemaDisplay") private var display = ""
    @AppStorage("cinemaExit") private var exit = CinemaExit.leavingPlayer
    @AppStorage("cinemaPointerInfo") private var showInfo = false
    @State private var displays = CinemaDisplay.available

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
            .disabled(!automatic)
            Picker("Exit full screen", selection: $exit) {
                ForEach(CinemaExit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .disabled(!automatic)
            Toggle("Show playback information on pointer movement", isOn: $showInfo)
        } header: {
            Text("Cinema Mode")
        } footer: {
            Text("Automatic full screen hides the sidebar and idle controls. Exit to restore your window. Optional pointer information shows the title, progress and quality during Cinema Mode and immersive playback.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = CinemaDisplay.available
        }
    }
}

struct CinemaPointerInfo: View {
    @ObservedObject var immersion: ImmersivePlayback
    let reading: Reading
    let title: String?
    @AppStorage("cinemaPointerInfo") private var enabled = false
    @AppStorage("showQualityOverlay") private var qualityOverlay = false

    var body: some View {
        let timeline = PlaybackTimeline(reading)
        let quality = qualityOverlay ? nil : reading.toolbarQuality
        if enabled, immersion.pointerActive, reading.playingVideo, title != nil || timeline != nil || quality != nil {
            HStack(spacing: 10) {
                if let title { Text(title).lineLimit(1) }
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
        }
    }
}
