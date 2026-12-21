import SwiftUI

enum Appearance: String, CaseIterable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

struct Preferences: View {
    @AppStorage("appearance") private var appearance = Appearance.dark
    @AppStorage("autoHideSidebar") private var autoHideSidebar = true
    @AppStorage("immersivePlayback") private var immersivePlayback = true
    @AppStorage("immersiveDelay") private var immersiveDelay = 2.5
    @AppStorage("pauseWhenMinimized") private var pauseWhenMinimized = true
    @AppStorage("nowPlaying") private var nowPlaying = true
    @AppStorage("showQuality") private var showQuality = true

    var body: some View {
        Form {
            Section("Window") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Toggle("Hide the sidebar when a title starts", isOn: $autoHideSidebar)
                Toggle("Pause when minimized", isOn: $pauseWhenMinimized)
                Toggle("Show video quality in the toolbar", isOn: $showQuality)
                Toggle("Show in Now Playing", isOn: $nowPlaying)
            } header: {
                Text("Playback")
            } footer: {
                Text("Now Playing shares the current title and playback progress with macOS for media keys and Control Center.")
            }
            Section {
                Toggle("Immersive playback", isOn: $immersivePlayback)
                Picker("Hide controls after", selection: $immersiveDelay) {
                    ForEach([1.0, 2.5, 4.0, 6.0, 10.0], id: \.self) { seconds in
                        Text(seconds == 1 ? "1 second" : "\(seconds.formatted()) seconds").tag(seconds)
                    }
                }
                .disabled(!immersivePlayback)
            } header: {
                Text("Window controls")
            } footer: {
                Text("With the sidebar closed, move the pointer to the top edge or pause to reveal the controls.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 446)
        .fixedSize(horizontal: false, vertical: true)
    }
}
