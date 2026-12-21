import SwiftUI
import Charts
import UniformTypeIdentifiers

struct QualityButton: View {
    let reading: Reading
    let history: QualityHistory
    let showQuality: Bool
    @Binding var showingInfo: Bool

    var body: some View {
        Button {
            showingInfo.toggle()
        } label: {
            if showQuality, let quality = reading.toolbarQuality {
                Text(quality).font(.callout.weight(.semibold)).lineLimit(1)
            } else {
                Image(systemName: "chart.bar.fill")
            }
        }
        .accessibilityLabel("Playback Information")
        .accessibilityValue([reading.resolution, reading.stats?.isDolbyVision == true ? "Dolby Vision" : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .help("Playback information (⌘I)")
        .popover(isPresented: $showingInfo, arrowEdge: .bottom) {
            PlaybackInfo(reading: reading, history: history)
        }
    }
}

private struct PlaybackInfo: View {
    let reading: Reading
    let history: QualityHistory
    @State private var copyResult: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let rows = reading.measurements
        let canCopy = reading.resolution != nil || !rows.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Playback Information").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(copyResult ?? "Copy", systemImage: copyResult == "Copied" ? "checkmark" : "doc.on.doc") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    copyResult = pasteboard.setString(reading.copyText, forType: .string) ? "Copied" : "Copy failed"
                }
                .disabled(!canCopy)
                .help("Copy current measurements without the title or viewing position")
                .task(id: copyResult) {
                    guard copyResult != nil else { return }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    copyResult = nil
                }
                Button("Export…", systemImage: "square.and.arrow.up") {
                    let text = history.report(for: reading)
                    dismiss()
                    Task { await QualityExport.save(text) }
                }
                .disabled(!canCopy && history.timeToFirstPlayback == nil && !history.hasMeasurements)
                .help("Save measurements, playback estimates and recent samples without titles or identifiers")
            }
            .controlSize(.small)
            ViewThatFits(in: .vertical) {
                details(rows).fixedSize(horizontal: false, vertical: true)
                ScrollView { details(rows).padding(.trailing, 10) }
            }
            .frame(maxHeight: 400)
        }
        .padding(16)
        .frame(width: 384)
        .monospacedDigit()
    }

    private func details(_ rows: [(name: String, value: String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let resolution = reading.resolution, let quality = reading.quality {
                    Text(resolution).font(.system(.title, design: .rounded, weight: .semibold))
                    Text(quality)
                        .font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                } else {
                    Text("Waiting for video…").foregroundStyle(.secondary)
                }
                Spacer()
                if let state = reading.state { Text(state).foregroundStyle(.secondary) }
            }
            if !rows.isEmpty {
                Divider()
                measurements(rows)
            } else if reading.resolution != nil {
                Text("For codec, bitrate and HDR details, close this panel, focus the player and press **⌃⌥⇧D**. Reopen with **⌘I**.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if history.timeToFirstPlayback != nil {
                Divider()
                measurements(history.timingMeasurements)
                    .help("Estimated from playback samples. Pauses and detected seeks are excluded.")
            }
            let widths = history.samples.map(\.width)
            let bitrates = history.samples.map(\.videoKbps)
            if widths.compactMap({ $0 }).count >= 2 || bitrates.compactMap({ $0 }).count >= 2 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Recent quality").font(.callout.weight(.medium))
                        Spacer()
                        Text("Last \(history.samples.count) samples").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        Trend(name: "Width", unit: "px", values: widths)
                        Trend(name: "Video", unit: "kbps", values: bitrates)
                    }
                }
            }
        }
    }

    private func measurements(_ rows: [(name: String, value: String)]) -> some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.name) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.name).foregroundStyle(.secondary)
                    Spacer()
                    Text(row.value).fontWeight(.medium).multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Keep the save panel independent of the popover and auto-hiding toolbar.
@MainActor
private enum QualityExport {
    static func save(_ text: String) async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Playback Quality.txt"
        panel.canCreateDirectories = true
        panel.message = "Includes playback measurements and recent samples. Titles, viewing positions and identifiers are omitted."
        let response: NSApplication.ModalResponse
        if let window = NSApp.mainWindow {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = await panel.begin()
        }
        guard response == .OK, let url = panel.url else { return }
        do {
            try await write(text, to: url)
        } catch {
            NSApp.presentError(error)
        }
    }

    @concurrent private static func write(_ text: String, to url: URL) async throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

private struct Trend: View {
    let name: String
    let unit: String
    let values: [Int?]

    var body: some View {
        let known = values.compactMap { $0 }
        if known.count >= 2, let low = known.min(), let high = known.max() {
            let range = low == high ? "\(high.formatted())" : "\(low.formatted())–\(high.formatted())"
            VStack(alignment: .leading, spacing: 5) {
                Chart {
                    ForEach(values.indices, id: \.self) { i in
                        if let value = values[i] {
                            BarMark(x: .value("Sample", Double(i)), y: .value(name, value), width: .ratio(0.8))
                                .foregroundStyle(.blue)
                        }
                    }
                }
                .chartXScale(domain: -0.5...(Double(values.count) - 0.5))
                .chartYScale(domain: 0...max(high, 1))
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 32)
                Text("\(name) · \(range) \(unit)").font(.caption).foregroundStyle(.secondary)
            }
            .help("Last \(values.count) samples, newest on the right. Gaps indicate missing data.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue("\(range) \(unit) across \(known.count) of the last \(values.count) samples")
        }
    }
}
