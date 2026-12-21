import Playback
import SwiftUI
import WebKit

/// One sampler per window, independent of toolbar visibility and window size.
@MainActor
final class PlaybackSession: ObservableObject {
    struct Monitor: Equatable {
        let path: String?
        let document: Int
        let failed: Bool
        let details: Bool
        let nowPlaying: Bool
        let remember: Bool
    }

    @Published private(set) var reading = Reading()
    @Published private(set) var history = QualityHistory()
    @Published private(set) var title: String?
    @Published private(set) var retryMessage: String?
    @Published private(set) var offline = false
    let languages = LanguageController()
    @Published private(set) var volumePercent: Int?
    @Published private(set) var prompt: PlaybackAutomation.Prompt?
    private var automation = PlaybackAutomation()

    func cancelSkip() {
        automation.cancel()
        prompt = nil
    }

    private var recovery = PlaybackRecovery()
    private var budget = RetryBudget()
    private var lastPoint: ResumePoint?
    private var interruptedPath: String?
    private var reconnecting = false
    private var mediaErrorDismissed = false
    private let media = NowPlaying()
    let system = SystemEvents()
    private var current: Monitor?
    private var pauseOnStart = false
    private var starting = true
    private var postplay: (path: String, profile: String, time: TimeInterval)?

    private var limit: Int {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "autoRetry") else { return 0 }
        return max(1, min(3, defaults.object(forKey: "retryLimit") as? Int ?? 1))
    }

    func pause(_ browser: Browser) {
        interruptedPath = nil
        guard browser.isPlayer else { return }
        dismissRetry()
        pauseOnStart = starting || reading.state == "Buffering"
        browser.pausePlayback()
    }

    func cancelPendingPause() { pauseOnStart = false }

    func start(browser: Browser, controls: WindowControls, timer: SleepTimer) {
        offline = false
        interruptedPath = nil
        timer.onExpire = { [weak self, weak browser] in
            if let browser { self?.pause(browser) }
        }
        system.start { [weak self, weak browser, weak controls] event in
            guard let self, let browser, let controls else { return }
            switch event {
            case .locked, .headphonesDisconnected: self.pause(browser)
            case .willSleep, .offline:
                if event == .offline { self.offline = true }
                if self.reading.playingVideo || self.reading.state == "Buffering" {
                    self.interruptedPath = browser.requestedPath
                }
            case .didWake, .online:
                if event == .online { self.offline = false }
                guard !self.system.isLocked, !controls.minimized else {
                    self.interruptedPath = nil
                    return
                }
                guard !self.offline else { return }
                self.reconnecting = browser.failedPlayer
                // A network outage can be followed by a deliberate user pause.
                // WebKit resumes an active buffer. Only wake can warrant an explicit play.
                if event == .didWake, self.interruptedPath != nil, self.interruptedPath == browser.requestedPath,
                   self.limit > 0, browser.failure == nil, !browser.loading {
                    browser.transport(.play)
                }
                self.interruptedPath = nil
            }
        }
    }

    func monitor(_ request: Monitor, browser: Browser, controls: WindowControls,
                 recent: WatchHistory, timer: SleepTimer) async {
        if current?.path != request.path || current?.document != request.document {
            let waiting = pauseOnStart && request.path != nil && budget.path == request.path
            if budget.path != request.path {
                lastPoint = nil
                interruptedPath = nil
                reconnecting = false
            }
            // Netflix can move straight from the postplay card to the next
            // video without an Ended event. Require the watch path to change.
            if let postplay, let path = request.path, path != postplay.path,
               postplay.profile == recent.profileKey, request.remember,
               ProcessInfo.processInfo.systemUptime - postplay.time < 8 {
                recent.complete(postplay.path)
            }
            postplay = nil
            budget.navigate(to: request.path)
            recent.save()
            clear()
            pauseOnStart = waiting
            if request.path != nil { history = QualityHistory(startedAt: ProcessInfo.processInfo.systemUptime) }
        }
        current = request
        timer.observe(path: request.path)
        guard let path = request.path else { return }
        if !request.nowPlaying { media.clear() }
        let script = PlayerReadout.script(includeDiagnostics: request.details, includeSession: true)
        while !Task.isCancelled {
            if browser.failedPlayer {
                media.clear()
                system.setPlaying(false)
                let available = reconnecting && !offline && !controls.minimized && !system.isLocked
                updateRetry(stalled: available, reason: "Connection restored", automatic: true, browser: browser)
            } else {
                let result = try? await browser.webView.evaluateJavaScript(
                    script, in: nil, contentWorld: .defaultClient) as? [String: String]
                guard !Task.isCancelled, browser.url?.path == path, browser.document == request.document else { return }
                let data = result ?? [:]
                let sample = Reading(data)
                let locked = system.isLocked && (UserDefaults.standard.object(forKey: "pauseWhenLocked") as? Bool ?? true)
                let blocked = data["blocked"] != nil || controls.minimized || locked
                if sample.playingVideo && sample.position != lastPoint?.position { mediaErrorDismissed = false }
                if offline && sample.state == "Paused" { interruptedPath = nil }
                if sample.playingVideo {
                    if pauseOnStart || locked { browser.pausePlayback() }
                    pauseOnStart = false
                    starting = false
                }
                if let name = sample.title, name != title, title?.hasPrefix(name + " · ") != true { title = name }
                let volume = data["volume"].flatMap(Int.init)
                if volumePercent != volume { volumePercent = volume }
                if reading != sample { reading = sample }
                var metrics = history
                let pending = data["startupPending"] != nil
                metrics.observe(state: pending && sample.state == "Paused" ? nil : data["state"],
                                at: ProcessInfo.processInfo.systemUptime, blocked: blocked, reading: sample)
                if metrics != history { history = metrics }
                let armed = sample.playingVideo || sample.state == "Buffering" || data["seeking"] != nil
                system.setPlaying(sample.playingVideo && !blocked, monitorAudio: armed)
                timer.observe(path: path, state: data["state"], position: sample.position, duration: sample.duration)
                if pending && starting && !blocked && !pauseOnStart && !system.isLocked && !browser.loading &&
                    browser.sheet == nil && controls.window?.isKeyWindow == true {
                    browser.startRequestedTitleIfPaused(sample)
                }
                let ready = !blocked && !browser.loading && !browser.applyingPosition(to: sample)
                let canAct = ready && sample.playingVideo && browser.sheet == nil && !system.isLocked &&
                    browser.canShowInfo && !controls.showingInfo && !controls.miniPlayer && !offline
                if canAct { languages.restoreIfNeeded(browser: browser, profileKey: recent.profileKey) }
                if data["cue"] == PlayerCue.next.rawValue, sample.playingVideo, let profile = recent.profileKey {
                    postplay = (path, profile, ProcessInfo.processInfo.systemUptime)
                } else if sample.playingVideo && !browser.loading { postplay = nil }
                if let cue = automation.observe(data["cue"].flatMap(PlayerCue.init), at: ProcessInfo.processInfo.systemUptime,
                                                allowed: canAct && controls.window?.isKeyWindow == true && retryMessage == nil,
                                                endsWithEpisode: timer.endsWithEpisode) {
                    browser.webView.callAsyncJavaScript(PlayerCue.confirm, arguments: [
                        "expectedPath": path, "kind": cue.rawValue
                    ], in: nil, in: .defaultClient, completionHandler: nil)
                }
                if prompt != automation.prompt { prompt = automation.prompt }
                if ready {
                    if let point = ResumePoint(path: path, position: sample.position, duration: sample.duration),
                       sample.playingVideo || sample.state == "Paused" {
                        lastPoint = point
                    }
                    if request.remember && (!starting || sample.state == "Ended") {
                        recent.record(path: path, title: title, sample: sample, artwork: data["artwork"])
                    }
                }

                let allowed = !blocked && browser.canShowInfo && !browser.loading && !offline && !pauseOnStart
                recovery.observe(state: allowed ? data["state"] : nil, position: sample.position,
                                 startupPending: allowed && pending)
                let failed = data["mediaError"] != nil && !mediaErrorDismissed && browser.canShowInfo
                let reason = failed ? "The video couldn’t load" :
                    starting ? "Playback hasn’t started" : "Playback has stopped advancing"
                updateRetry(stalled: recovery.shouldOfferRetry || failed, reason: reason,
                               automatic: allowed && browser.sheet == nil, browser: browser)

                if request.nowPlaying, let state = data["state"] {
                    media.update(title: title ?? "Netflix", position: sample.position, duration: sample.duration,
                                 rate: sample.rate, state: state) { [weak browser] action in
                        guard let browser, browser.url?.path == path, browser.document == request.document else { return }
                        browser.transport(action)
                    }
                } else {
                    media.clear()
                }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func updateRetry(stalled: Bool, reason: String, automatic: Bool, browser: Browser) {
        let message: String?
        switch budget.decide(stalled: stalled, limit: automatic ? limit : 0) {
        case .none: message = nil
        case .offer: message = reason
        case .countdown(let seconds): message = "\(reason). Retrying in \(seconds)s"
        case .reload:
            retry(browser)
            return
        }
        if message != retryMessage { retryMessage = message }
    }

    func retry(_ browser: Browser) {
        dismissRetry()
        browser.retry(at: lastPoint)
    }

    func dismissRetry() {
        recovery.dismiss()
        mediaErrorDismissed = true
        reconnecting = false
        retryMessage = nil
        budget.navigate(to: budget.path)
    }

    func clear() {
        current = nil
        languages.reset()
        automation = PlaybackAutomation()
        prompt = nil
        volumePercent = nil
        starting = true
        pauseOnStart = false
        mediaErrorDismissed = false
        media.clear()
        system.setPlaying(false)
        recovery = PlaybackRecovery()
        retryMessage = nil
        title = nil
        reading = Reading()
        history = QualityHistory()
    }
}

struct RetryNotice: View {
    let message: String
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.headline).fixedSize(horizontal: false, vertical: true)
            Button("Retry", action: retry).buttonStyle(.borderedProminent)
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly).buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(12)
    }
}
