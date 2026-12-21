import Accessibility
import SwiftUI

struct QualityMonitorSettings: View {
    @AppStorage("showQualityOverlay") private var showOverlay = false
    @AppStorage("qualityDropAlerts") private var alerts = false

    var body: some View {
        Section {
            Toggle("Show quality over the video", isOn: $showOverlay)
            Toggle("Notify me when resolution drops", isOn: $alerts)
        } header: {
            Text("Quality Monitor")
        } footer: {
            Text("An in-player notice appears when video width stays at least 25% below a stable width for 10 seconds. Open Playback Information with ⌘I for details.")
        }
    }
}

/// Independent of the toolbar, with no hit surface over Netflix controls.
struct QualityOverlay: View {
    let reading: Reading
    let history: QualityHistory
    @AppStorage("showQualityOverlay") private var showOverlay = false
    @AppStorage("qualityDropAlerts") private var alerts = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showOverlay, let text = reading.overlayQuality {
                Text(text)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
            }
            if alerts, let notice, reading.playingVideo {
                Text(notice)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .transition(.opacity)
            }
        }
        .font(.callout.weight(.medium))
        .monospacedDigit()
        .padding(.leading, 20).padding(.top, 72)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: notice)
        .onChange(of: history.dropMonitor.notice) { _, event in
            guard alerts, let event else { return }
            notice = event
            if voiceOver && NSApp.isActive { AccessibilityNotification.Announcement(event).post() }
        }
        .onChange(of: alerts && reading.playingVideo) { _, enabled in
            if !enabled { notice = nil }
        }
        .task(id: notice) {
            guard notice != nil else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            notice = nil
        }
    }
}
