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
                Toggle("Show video quality in the toolbar", isOn: $showQuality)
            } header: {
                Text("Playback")
            } footer: {
                Text("Use ⌘I during playback to check the resolution and stream details.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 446)
        .fixedSize(horizontal: false, vertical: true)
    }
}
