import Playback
import SwiftUI
import WebKit

/// One sampler per window, independent of toolbar visibility and window size.
@MainActor
final class PlaybackSession: ObservableObject {
    struct Monitor: Equatable {
        let path: String?
        let document: Int
        let details: Bool
        let nowPlaying: Bool
    }

    @Published private(set) var reading = Reading()
    @Published private(set) var history = QualityHistory()
    @Published private(set) var title: String?
    @Published private(set) var offerRetry = false
    private var recovery = PlaybackRecovery()
    private let media = NowPlaying()
    private var current: Monitor?
    private var pauseOnStart = false
    private var starting = true

    func minimizing(_ browser: Browser) {
        guard browser.isPlayer else { return }
        pauseOnStart = starting || reading.state == "Buffering"
        browser.pauseForMinimize()
    }

    func cancelPendingPause() { pauseOnStart = false }

    func monitor(_ request: Monitor, browser: Browser, controls: WindowControls) async {
        if current?.path != request.path || current?.document != request.document {
            let waiting = pauseOnStart && controls.minimized && request.path != nil
            clear()
            pauseOnStart = waiting
        }
        current = request
        guard let path = request.path else { return }
        if !request.nowPlaying { media.clear() }
        let script = PlayerReadout.script(includeDiagnostics: request.details, includeSession: true)
        while !Task.isCancelled {
            let result = try? await browser.webView.evaluateJavaScript(
                script, in: nil, contentWorld: .defaultClient) as? [String: String]
            guard !Task.isCancelled, browser.url?.path == path, browser.document == request.document else { return }
            let data = result ?? [:]
            let sample = Reading(data)
            if sample.playingVideo {
                if pauseOnStart && controls.minimized { browser.pauseForMinimize() }
                pauseOnStart = false
                starting = false
            }
            if let name = sample.title, name != title { title = name }
            if reading != sample { reading = sample }
            if request.details { history.record(sample) }

            let blocked = data["blocked"] != nil || controls.minimized || !browser.canShowInfo
            recovery.observe(state: blocked ? nil : data["state"], position: sample.position,
                             startupPending: !blocked && data["startupPending"] != nil)
            if offerRetry != recovery.shouldOfferRetry { offerRetry = recovery.shouldOfferRetry }

            if request.nowPlaying, let state = data["state"] {
                media.update(title: title ?? "Netflix", position: sample.position, duration: sample.duration,
                             rate: sample.rate, state: state) { [weak browser] action in
                    guard let browser, browser.url?.path == path, browser.document == request.document else { return }
                    browser.transport(action)
                }
            } else {
                media.clear()
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func dismissRetry() {
        recovery.dismiss()
        offerRetry = false
    }

    func clear() {
        current = nil
        starting = true
        pauseOnStart = false
        media.clear()
        recovery = PlaybackRecovery()
        offerRetry = false
        title = nil
        reading = Reading()
        history = QualityHistory()
    }
}

struct RetryNotice: View {
    let waitingForStart: Bool
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Label(waitingForStart ? "Playback hasn’t started" : "Playback seems stuck",
                  systemImage: "exclamationmark.circle")
                .font(.headline)
            Button("Retry", action: retry).buttonStyle(.borderedProminent)
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly).buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.top, 12)
    }
}
