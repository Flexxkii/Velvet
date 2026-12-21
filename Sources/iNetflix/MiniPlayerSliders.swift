import SwiftUI

struct PlaybackTimeline {
    let position: Double
    let duration: Double

    init?(_ reading: Reading) {
        // Match the seven-day limit used by ResumePoint for seek requests.
        guard reading.state != nil, reading.state != "Ended",
              let position = reading.position, let duration = reading.duration,
              duration <= 604_800, position <= duration else { return nil }
        self.position = position
        self.duration = duration
    }

    // Netflix's timeline is open at the right edge. Do not select postplay.
    func destination(_ seconds: Double) -> Double {
        min(max(0, seconds), max(0, duration - 1))
    }

    func timestamp(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(
            .time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

struct MiniPlayerSliders: View {
    let reading: Reading
    let volumePercent: Int?
    let setVolume: (Double) -> Void
    let toggleMute: () -> Void
    let seek: (Double, Double) -> Void
    let expandVolume: Bool
    @Binding var editing: Bool

    @State private var hoveringVolume = false
    @State private var adjustingVolume = false
    @State private var volumePreview: Double?
    @FocusState private var volumeFocused: Bool

    var body: some View {
        let timeline = PlaybackTimeline(reading)
        HStack(spacing: 8) {
            if let volumePercent, (0...100).contains(volumePercent) {
                volume(level: Double(volumePercent) / 100, alwaysExpanded: timeline == nil || expandVolume)
            }
            if let timeline {
                MiniPlayerScrubber(timeline: timeline, seek: seek, editing: $editing)
                    .id(timeline.duration)
            }
        }
        .controlSize(.small)
        .labelsHidden()
        .font(.caption.monospacedDigit())
    }

    private func volume(level: Double, alwaysExpanded: Bool) -> some View {
        let current = volumePreview ?? level
        return HStack(spacing: 4) {
            Button(action: toggleMute) {
                Label("Toggle Mute", systemImage: current == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .labelStyle(.iconOnly)
                    .font(.body)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tint(.primary)
            .help("Toggle Mute")
            if alwaysExpanded || hoveringVolume || volumeFocused || adjustingVolume {
                Slider(value: Binding(get: { current }, set: {
                    let value = ($0 * 100).rounded() / 100
                    guard value != volumePreview else { return }
                    volumePreview = value
                    setVolume(value)
                }), in: 0...1) {
                    Text("Volume")
                } onEditingChanged: { active in
                    adjustingVolume = active
                    editing = active
                }
                .frame(width: 84)
                .accessibilityValue(current.formatted(.percent))
                .task(id: adjustingVolume ? nil : volumePreview) {
                    guard !adjustingVolume, volumePreview != nil else { return }
                    // Let the next player sample catch up after the drag.
                    do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
                    volumePreview = nil
                }
                .onDisappear {
                    if adjustingVolume { editing = false }
                    adjustingVolume = false
                    volumePreview = nil
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { if !editing || adjustingVolume { hoveringVolume = $0 } }
        .focused($volumeFocused)
        .help("Volume \(current.formatted(.percent))")
    }
}

private struct MiniPlayerScrubber: View {
    let timeline: PlaybackTimeline
    let seek: (Double, Double) -> Void
    @Binding var editing: Bool
    @State private var scrubbing = false
    @State private var preview: Double?

    var body: some View {
        let position = preview ?? timeline.position
        let elapsed = timeline.timestamp(position)
        let total = timeline.timestamp(timeline.duration)
        HStack(spacing: 8) {
            Text(elapsed).fixedSize().accessibilityHidden(true)
            Slider(value: Binding(get: { position }, set: { preview = timeline.destination($0) }),
                   in: 0...timeline.duration) {
                Text("Playback position")
            } onEditingChanged: { active in
                scrubbing = active
                editing = active
            }
            .accessibilityValue("\(elapsed) of \(total)")
            .help("Seek to a position in the video")
            .task(id: scrubbing ? nil : preview) {
                // Commit once on release. Keyboard and accessibility changes can
                // also update the binding without beginning a pointer drag.
                guard !Task.isCancelled, !scrubbing, let preview else { return }
                seek(preview, timeline.duration)
                do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
                self.preview = nil
            }
            .onDisappear { if scrubbing { editing = false } }
            Text(total).fixedSize().foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
}
