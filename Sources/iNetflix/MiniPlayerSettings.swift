import SwiftUI

enum MiniPlayerControls: String, CaseIterable {
    case compact = "Compact"
    case expanded = "Expanded"
}

struct MiniPlayerSettings: View {
    @AppStorage("miniPlayerAuto") private var automatic = false
    @AppStorage("miniPlayerControls") private var layout = MiniPlayerControls.expanded
    @AppStorage("miniPlayerWindowOpacity") private var opacity = 1.0
    @AppStorage("miniPlayerSnap") private var snap = true
    @AppStorage("miniPlayerSnapDistance") private var distance = 48.0
    @AppStorage("miniPlayerInset") private var inset = 24.0

    var body: some View {
        Section {
            Toggle("Enter Mini Player when switching apps", isOn: $automatic)
            Picker("Controls", selection: $layout) {
                ForEach(MiniPlayerControls.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Slider(value: $opacity, in: 0.4...1, step: 0.05) {
                Text("Window opacity")
            } minimumValueLabel: { Text("40%") } maximumValueLabel: { Text(opacity.formatted(.percent)) }
            Slider(value: $distance, in: 16...96, step: 8) {
                Text("Snap distance")
            } minimumValueLabel: { Text("16 pt") } maximumValueLabel: { Text("\(Int(distance)) pt") }
            .disabled(!snap)
            Slider(value: $inset, in: 0...48, step: 4) {
                Text("Corner inset")
            } minimumValueLabel: { Text("0 pt") } maximumValueLabel: { Text("\(Int(inset)) pt") }
        } header: {
            Text("Mini Player behavior")
        } footer: {
            Text("Automatic entry applies to windowed playback outside Private Viewing. Double-click the video to return. Reduce Transparency and Increase Contrast keep the window opaque.")
        }
    }
}
