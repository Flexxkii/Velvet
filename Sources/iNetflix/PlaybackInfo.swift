import SwiftUI
import Charts

struct QualityButton: View {
    let reading: Reading
    let history: QualityHistory
    let showQuality: Bool
    @Binding var showingInfo: Bool

    var body: some View {
        Button {
            showingInfo.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill")
                if showQuality, let quality = reading.quality {
                    Text(quality).font(.callout.weight(.semibold))
                    if reading.stats?.isDolbyVision == true {
                        Text("Dolby Vision").font(.callout)
                    }
                }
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

    var body: some View {
        let rows = reading.measurements
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Playback Information").font(.headline)
                Spacer()
                Button(copyResult ?? "Copy", systemImage: copyResult == "Copied" ? "checkmark" : "doc.on.doc") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    copyResult = pasteboard.setString(reading.copyText, forType: .string) ? "Copied" : "Copy failed"
                }
                .controlSize(.small)
                .disabled(reading.resolution == nil && rows.isEmpty)
                .help("Copy current measurements without the title or viewing position")
                .task(id: copyResult) {
                    guard copyResult != nil else { return }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    copyResult = nil
                }
            }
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
                VStack(spacing: 7) {
                    ForEach(rows, id: \.name) { row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.name).foregroundStyle(.secondary)
                            Spacer()
                            Text(row.value).fontWeight(.medium).multilineTextAlignment(.trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } else if reading.resolution != nil {
                Text("For codec, bitrate and HDR details, close this panel, focus the player and press **⌃⌥⇧D**. Reopen with **⌘I**.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
        .padding(18)
        .frame(width: 364)
        .monospacedDigit()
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
