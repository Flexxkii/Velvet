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
                Toggle("Immersive playback", isOn: $immersivePlayback)
                Toggle("Show video quality in the toolbar", isOn: $showQuality)
            } header: {
                Text("Playback")
            } footer: {
                Text("With the sidebar closed, immersive playback hides window controls while video plays. Move the pointer to the top edge or pause to reveal them.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 446)
        .fixedSize(horizontal: false, vertical: true)
    }
}
