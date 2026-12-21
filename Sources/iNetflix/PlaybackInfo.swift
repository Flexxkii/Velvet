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
    private enum Section { case live, session, trends, events, compare }
    private enum Events { case stream, windows }

    let reading: Reading
    let history: QualityHistory
    @State private var section = Section.live
    @State private var range = QualityRange.minute
    @State private var events = Events.stream
    @State private var explainStability = false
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
                .help("Save the current session without titles, viewing positions or identifiers")
            }
            .controlSize(.small)
            resolution
            Picker("Playback details", selection: $section) {
                Text("Live").tag(Section.live)
                Text("Session").tag(Section.session)
                Text("Trends").tag(Section.trends)
                Text("Events").tag(Section.events)
                Text("Compare").tag(Section.compare)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            ViewThatFits(in: .vertical) {
                details(rows).fixedSize(horizontal: false, vertical: true)
                ScrollView { details(rows).padding(.trailing, 10) }
            }
            .frame(maxHeight: 344)
        }
        .padding(16)
        .frame(width: 384)
        .monospacedDigit()
    }

    private var resolution: some View {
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
    }

    private func details(_ rows: [(name: String, value: String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch section {
            case .live:
                if !rows.isEmpty { measurements(rows) }
                if reading.stats?.videoKbps == nil || reading.knownCodec == nil {
                    Text("Bitrate and codec need visible Netflix diagnostics. Close this panel, focus the player and press **⌃⌥⇧D**. Reopen with **⌘I**.")
                        .foregroundStyle(.secondary)
                    Text("iNetflix confirms Dolby Vision from the video codec. HDR support alone cannot confirm the stream format.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .session:
                HStack(alignment: .firstTextBaseline) {
                    Text("Playback health").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let score = history.stability.score {
                        Text("Stability \(score)/100").font(.headline)
                    }
                }
                Text(history.healthSummary)
                DisclosureGroup("How stability works", isExpanded: $explainStability) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(QualityStability.formula)
                        Text(history.stability.explanation)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                if history.timeToFirstPlayback != nil {
                    Divider()
                    measurements(history.timingMeasurements)
                    Group {
                        Text("Time to 4K starts at first playback, excluding pauses and seeks.")
                        if history.diagnostics.dolbySeconds == nil {
                            Text("Dolby Vision time needs two consecutive codec readings. Keep Netflix diagnostics visible to measure it.")
                        }
                        Text(QualityDiagnostics.durationHelp)
                        Text(QualityDiagnostics.frameHelp)
                    }.font(.caption).foregroundStyle(.secondary)
                }
            case .trends:
                Picker("Time range", selection: $range) {
                    ForEach(QualityRange.allCases, id: \.self) { option in
                        Text(option == .minute ? "Last minute" : "Last \(option.rawValue) minutes").tag(option)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
                let trend = history.trend(range)
                if history.samples.count < 2 || !trend.buffering.contains(where: { $0 != nil }) {
                    Text("Waiting for more samples…").foregroundStyle(.secondary)
                } else {
                    Trend(name: "Video width", unit: "px", values: trend.widths)
                    Trend(name: "Video bitrate", unit: "kbps", values: trend.bitrates)
                    Trend(name: "Rebuffering", unit: nil, values: trend.buffering)
                    Trend(name: "Dropped frames", unit: "per sample", values: trend.drops)
                    Text("Each \(range.rawValue) s interval shows minimum width and bitrate, any rebuffering and peak frame drops. Newest on the right. Gaps indicate missing data.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .events:
                Picker("Event type", selection: $events) {
                    Text("Stream changes").tag(Events.stream)
                    Text("Window transitions").tag(Events.windows)
                }.labelsHidden().pickerStyle(.menu)
                .controlSize(.small)
                if events == .stream {
                    eventList(history.diagnostics.changes, empty: "No changes observed during playback.",
                              hint: "Resolution and bitrate compare the latest available readings. Keep Netflix diagnostics visible to track bitrate.")
                } else {
                    eventList(history.diagnostics.transitions, empty: "Switch window modes during playback to compare quality.",
                              hint: "Each row compares the samples before and after a mode change. Frame deltas require consecutive readings from the same source.")
                }
            case .compare:
                if let previous = history.previousSession {
                    comparison(previous)
                } else {
                    Text("Play another title to compare it with this session.")
                }
                Text("Only the previous session’s anonymous summary stays in memory. Export includes the current session only.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func eventList(_ items: [QualityDiagnostics.Event], empty: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(hint).font(.caption).foregroundStyle(.secondary)
            if items.isEmpty {
                Text(empty)
            } else {
                Text("Most recent first · Last \(items.count)").font(.caption.weight(.medium))
                ForEach(items.reversed()) { item in
                    Divider()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).fontWeight(.medium)
                        Text(item.detail).foregroundStyle(.secondary)
                    }.font(.callout).accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func comparison(_ previous: QualityHistory.Summary) -> some View {
        let currentRows = history.summary.rows
        let previousRows = previous.rows
        return Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text("Measurement").gridColumnAlignment(.leading)
                Text("Current")
                Text("Previous")
            }
            .font(.headline)
            Divider()
            ForEach(previousRows.indices, id: \.self) { i in
                let now = history.timeToFirstPlayback == nil ? "—" : currentRows[i].value
                let prior = previousRows[i]
                GridRow {
                    Text(prior.name).foregroundStyle(.secondary)
                    Text(now).fontWeight(.medium)
                    Text(prior.value)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(prior.name)
                .accessibilityValue("Current \(now), previous \(prior.value)")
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
        panel.nameFieldStringValue = "Playback Session.txt"
        panel.canCreateDirectories = true
        panel.message = "Includes health, stream measurements and recent samples for this session only. Titles, viewing positions and identifiers are omitted."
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
    let unit: String?
    let values: [Int?]

    var body: some View {
        let known = values.compactMap { $0 }
        let summary = summary(for: known)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).fontWeight(.medium)
                Spacer()
                Text(summary).foregroundStyle(.secondary)
            }
            if let high = known.max() {
                Chart {
                    ForEach(values.indices, id: \.self) { i in
                        if let value = values[i] {
                            if value == 0 {
                                PointMark(x: .value("Sample", Double(i)), y: .value(name, 0))
                                    .symbolSize(6)
                            } else {
                                BarMark(x: .value("Sample", Double(i)), y: .value(name, value), width: .ratio(0.8))
                            }
                        }
                    }
                }
                .chartXScale(domain: -0.5...(Double(values.count) - 0.5))
                .chartYScale(domain: 0...max(high, 1))
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 32)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(summary). Measured in \(known.count) of the last \(values.count) intervals.")
    }

    private func summary(for known: [Int]) -> String {
        guard let low = known.min(), let high = known.max() else { return "Unavailable" }
        guard let unit else { return "\(known.filter { $0 == 1 }.count) of \(known.count) intervals" }
        let range = low == high ? low.formatted() : "\(low.formatted())–\(high.formatted())"
        return "\(range) \(unit)"
    }
}
