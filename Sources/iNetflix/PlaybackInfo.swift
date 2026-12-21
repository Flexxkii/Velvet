import SwiftUI
import WebKit
import Playback

struct QualityButton: View {
    let webView: WKWebView
    let showQuality: Bool
    @Binding var showingInfo: Bool
    @State private var reading = Reading()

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
        .accessibilityValue(reading.resolution ?? "")
        .help("Playback information (⌘I)")
        .popover(isPresented: $showingInfo, arrowEdge: .bottom) {
            PlaybackInfo(reading: reading)
        }
        .task(id: showQuality || showingInfo) {
            guard showQuality || showingInfo else {
                reading = Reading()
                return
            }
            while !Task.isCancelled {
                let info = try? await webView.evaluateJavaScript(
                    PlayerReadout.script, in: nil, contentWorld: .defaultClient) as? [String: String]
                guard !Task.isCancelled else { return }
                let update = Reading(info ?? [:])
                if update != reading { reading = update }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct Reading: Equatable {
    let stats: PlaybackStats?
    let width: Int?
    let height: Int?
    let state: String?

    init(_ data: [String: String] = [:]) {
        stats = data["report"].flatMap(PlaybackStats.init)
        width = stats?.width ?? data["width"].flatMap(Int.init)
        height = stats?.height ?? data["height"].flatMap(Int.init)
        state = stats?.renderingState ?? data["state"]
    }

    var resolution: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width) × \(height)"
    }

    var quality: String? {
        guard let width, let height, resolution != nil else { return nil }
        return width >= 3840 ? "4K" : "\(height)p"
    }
}

private struct PlaybackInfo: View {
    let reading: Reading

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Playback Information").font(.headline)
                Spacer()
                if let state = reading.state {
                    Text(state).foregroundStyle(.secondary)
                }
            }
            if let resolution = reading.resolution {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(resolution).font(.system(.title, design: .rounded, weight: .semibold))
                    if let quality = reading.quality {
                        Text(quality)
                            .font(.caption.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            } else {
                Text("Waiting for video…").foregroundStyle(.secondary)
            }
            Divider()
            if let stats = reading.stats {
                VStack(spacing: 9) {
                    if stats.isDolbyVision { row("Format", "Dolby Vision") }
                    if let codec = stats.codec { row("Video codec", codec) }
                    if let kbps = stats.videoKbps {
                        let mbps = (Double(kbps) / 1000).formatted(.number.precision(.fractionLength(2)))
                        row("Video bitrate", "\(mbps) Mbps")
                    }
                    if let rate = stats.frameRate { row("Frame rate", "\(rate.formatted()) fps") }
                    if let dropped = stats.droppedFrames, let total = stats.totalFrames {
                        row("Dropped frames", "\(dropped.formatted()) of \(total.formatted())")
                    }
                    if let hdr = stats.hdrSupported { row("HDR support", hdr ? "Enabled" : "Disabled") }
                }
            } else {
                Text("For codec, bitrate and HDR details, close this panel, focus the player and press **⌃⌥⇧D**. Reopen with **⌘I**.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 336)
        .monospacedDigit()
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium)
        }
        .accessibilityElement(children: .combine)
    }
}
