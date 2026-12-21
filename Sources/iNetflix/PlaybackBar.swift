import SwiftUI
import WebKit
import Playback

struct PlaybackBar: View {
    let browser: Browser
    @State private var stats: PlaybackStats?
    @State private var dimensions: String?

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 16) {
                if let stats {
                    if let playing = stats.isPlaying {
                        Label(playing ? "Playing" : "Inactive", systemImage: playing ? "play.fill" : "pause.fill")
                    }
                    if let width = stats.width, let height = stats.height {
                        Text(verbatim: "\(width) × \(height)").bold()
                        if stats.is4K { Text("4K").bold() }
                    } else if let dimensions {
                        Text("Video \(dimensions)").bold()
                    }
                    if let codec = stats.codec {
                        Text(stats.isDolbyVision ? "Dolby Vision" : codec)
                    }
                    if let rate = stats.videoKbps { Text("\(rate) kbps") }
                    Spacer()
                    if let hdr = stats.hdrSupported {
                        Text(hdr ? "HDR supported" : "HDR disabled").foregroundStyle(.secondary)
                    }
                } else {
                    if let dimensions { Text("Video \(dimensions)").bold() } else { Text("Playback stats") }
                    Spacer()
                    Text("Focus the player and press ⌃⌥⇧D for Netflix diagnostics.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout).monospacedDigit()
            .padding(.horizontal, 18).frame(height: 36)
        }
        .background(.bar)
        .task {
            while !Task.isCancelled {
                let info = try? await browser.webView.evaluateJavaScript(
                    PlayerReadout.script, in: nil, contentWorld: .defaultClient) as? [String: String]
                guard !Task.isCancelled else { return }
                stats = info?["report"].flatMap(PlaybackStats.init)
                dimensions = info?["dimensions"]
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
