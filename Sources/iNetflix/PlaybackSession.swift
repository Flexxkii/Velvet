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
    let replay = SmartReplay()
    @Published private(set) var artwork: URL?

    func startReplay(browser: Browser, history: WatchHistory) {
        guard browser.canShowInfo, !browser.loading, browser.episodeRequest == nil,
              !system.isLocked, !offline else { return }
        browser.cancelPendingSeek()
        replay.start(browser: browser, session: self, profileKey: history.profileKey)
    }

    func privateModeChanged(_ active: Bool) {
        // Preserve the temporary track so Smart Replay can restore it on this player.
        postplay = nil
        queue = QueuePlayback()
        nextOffer = nil
        if active { pendingSeason = nil; media.clear() }
    }
    @Published private(set) var volumePercent: Int?
    @Published private(set) var prompt: PlaybackAutomation.Prompt?
    private var automation = PlaybackAutomation()

    func cancelSkip() {
        automation.cancel()
        prompt = nil
    }

    private var recovery = PlaybackRecovery()
    var budget = RetryBudget()
    private(set) var lastPlayerResponse: ContinuousClock.Instant?
    private(set) var playerBlocked = false
    @Published private(set) var nextOffer: QueuePlayback.Offer?
    private var queue = QueuePlayback()
    private var playbackProfile: String?
    private var pendingSeason: SeasonProgress?
    private var awaitingPlayback = true

    func cancelQueue() {
        queue.cancel()
        nextOffer = nil
    }

    func playNext(_ offer: QueuePlayback.Offer, browser: Browser, recent: WatchHistory, timer: SleepTimer) {
        guard !recent.privateViewing, offer == queue.offer, offer.profile == recent.profileKey, offer.profile == playbackProfile,
              offer.path == browser.requestedPath, offer.item == recent.personal.next(after: offer.path),
              !timer.endsWithEpisode, (timer.remainingMinutes ?? 2) > 1, !system.isLocked, !offline, browser.canShowInfo, !browser.loading,
              browser.sheet == nil, !browser.transportPaused else { return }
        cancelQueue()
        recent.play(offer.item, in: browser)
    }

    private func observeQueue(browser: Browser, recent: WatchHistory, timer: SleepTimer, path: String,
                              postplay: Bool, allowed: Bool) -> Bool {
        let next = recent.privateViewing ? nil : recent.personal.next(after: path)
        let auto = UserDefaults.standard.bool(forKey: "playQueue")
        let remaining = reading.duration.flatMap { duration in reading.position.map { duration - $0 } }
        let ready = allowed && !browser.transportPaused && !timer.endsWithEpisode &&
            (timer.remainingMinutes ?? 2) > 1 && recent.profileKey == playbackProfile
        let due = queue.observe(path: path, profile: playbackProfile, next: next, state: reading.state,
                                remaining: remaining, postplay: postplay, allowed: ready, automatic: auto,
                                now: ProcessInfo.processInfo.systemUptime)
        if let due { playNext(due, browser: browser, recent: recent, timer: timer) }
        if nextOffer != queue.offer { nextOffer = queue.offer }
        return next != nil && auto
    }
    private var lastPoint: ResumePoint?
    private var interruptedPath: String?
    private var reconnecting = false
    private var mediaErrorDismissed = false
    private let media = NowPlaying()
    let system = SystemEvents()
    private var current: Monitor?
    private(set) var pauseOnStart = false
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
        browser.replay = replay
        offline = false
        interruptedPath = nil
        timer.onExpire = { [weak self, weak browser] in
            self?.cancelQueue()
            if let browser { self?.pause(browser) }
        }
        system.start { [weak self, weak browser, weak controls] event in
            guard let self, let browser, let controls else { return }
            switch event {
            case .locked, .headphonesDisconnected: self.pause(browser)
            case .willSleep, .offline:
                self.replay.interruptStart()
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
            playbackProfile = recent.profileKey
            if request.path != nil { history = history.nextSession(startedAt: ProcessInfo.processInfo.systemUptime) }
        }
        current = request
        timer.observe(path: request.path)
        guard let path = request.path else { return }
        if !request.nowPlaying { media.clear() }
        guard path.wholeMatch(of: /\/watch\/[0-9]{1,16}/) != nil else { return }
        // A provisional navigation may still have the outgoing title in the page.
        let readout = PlayerReadout.script(includeDiagnostics: request.details, includeSession: true)
        let script = "location.pathname === '\(path)' ? (\(readout)) : null"
        while !Task.isCancelled {
            if browser.failedPlayer {
                media.clear()
                system.setPlaying(false)
                let available = reconnecting && controls.window?.isKeyWindow == true && browser.library == nil && browser.sheet == nil && !offline && !controls.minimized && !system.isLocked
                updateRetry(stalled: available, reason: "Connection restored", automatic: true, browser: browser)
            } else {
                let result = try? await browser.webView.evaluateJavaScript(
                    script, in: nil, contentWorld: .defaultClient) as? [String: String]
                guard !Task.isCancelled, browser.url?.path == path, browser.document == request.document else { return }
                if result != nil { lastPlayerResponse = .now }
                let data = result ?? [:]
                let sample = Reading(data)
                let locked = system.isLocked && (UserDefaults.standard.object(forKey: "pauseWhenLocked") as? Bool ?? true)
                let resolving = browser.episodeRequest != nil
                let blocked = data["blocked"] != nil || controls.minimized || locked || browser.library != nil || resolving
                replay.observe(browser: browser, sample: sample, blocked: blocked || offline || system.isLocked || browser.sheet != nil)
                if let image = RecentTitle.imageURL(data["artwork"]), image != artwork { artwork = image }
                playerBlocked = blocked
                browser.observeTransport(sample)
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
                                at: ProcessInfo.processInfo.systemUptime, blocked: blocked, reading: sample,
                                window: QualityWindow(controls: controls, browser: browser))
                if metrics != history { history = metrics }
                let armed = sample.playingVideo || sample.state == "Buffering" || data["seeking"] != nil
                system.setPlaying(sample.playingVideo && !blocked, monitorAudio: armed)
                timer.observe(path: path, state: data["state"], position: sample.position, duration: sample.duration)
                if sample.playingVideo && !blocked && !browser.loading &&
                    !browser.transportPaused && !system.isLocked && playbackProfile == recent.profileKey {
                    browser.consumeEpisode(path: path, history: recent)
                    if let item = browser.cataloguePlayback {
                        browser.cataloguePlayback = nil
                        if item.path == path && item.profile == recent.profileKey && ContinuousClock.now < item.expires {
                            recent.beginPlayback(item.id)
                            if !recent.privateViewing { pendingSeason = item.season }
                        }
                    }
                    if awaitingPlayback {
                        recent.beginPlayback(path)
                        awaitingPlayback = false
                    }
                }
                if pending && starting && !blocked && !pauseOnStart && !system.isLocked && !browser.loading &&
                    browser.sheet == nil && controls.window?.isKeyWindow == true {
                    browser.startRequestedTitleIfPaused(sample)
                }
                let ready = !blocked && !browser.loading && !browser.applyingPosition(to: sample)
                let canAct = ready && sample.playingVideo && browser.sheet == nil && !system.isLocked &&
                    browser.canShowInfo && !controls.showingInfo && !controls.miniPlayer && !offline
                if canAct { languages.restoreIfNeeded(browser: browser, profileKey: recent.profileKey, title: title) }
                languages.observeCaptions(browser: browser, profileKey: recent.profileKey, title: title,
                    muted: data["muted"].map { $0 == "1" },
                    blocked: !ready || offline || system.isLocked || browser.sheet != nil, replaying: replay.isActive)
                if data["cue"] == PlayerCue.next.rawValue, sample.playingVideo, let profile = recent.profileKey {
                    postplay = (path, profile, ProcessInfo.processInfo.systemUptime)
                } else if sample.playingVideo && !browser.loading { postplay = nil }
                let hasQueue = observeQueue(browser: browser, recent: recent, timer: timer, path: path,
                    postplay: data["cue"] == PlayerCue.next.rawValue,
                    allowed: ready && browser.sheet == nil && browser.canShowInfo && !controls.showingInfo &&
                        !offline && !system.isLocked && !pauseOnStart && retryMessage == nil &&
                        controls.window?.isKeyWindow == true)
                if let cue = automation.observe(data["cue"].flatMap(PlayerCue.init), at: ProcessInfo.processInfo.systemUptime,
                                                allowed: canAct && controls.window?.isKeyWindow == true && retryMessage == nil,
                                                endsWithEpisode: timer.endsWithEpisode || hasQueue) {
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
                        if let pendingSeason, recent.titles.first?.id == path, !recent.privateViewing {
                            recent.rememberSeason(pendingSeason, path: path)
                            self.pendingSeason = nil
                        }
                    }
                }

                let allowed = !blocked && browser.canShowInfo && !browser.loading && !offline && !pauseOnStart && !browser.transportPaused
                recovery.observe(state: allowed ? data["state"] : nil, position: sample.position,
                                 startupPending: allowed && pending, unknownLayout: allowed && sample.unknownLayout,
                                 emptyPlayer: allowed && result != nil && data["state"] == nil)
                let failed = data["mediaError"] != nil && !mediaErrorDismissed && browser.canShowInfo
                let reason = failed ? "The video couldn’t load" :
                    recovery.guidance ?? (starting ? "Playback hasn’t started" : "Playback has stopped advancing")
                updateRetry(stalled: recovery.shouldOfferRetry || failed, reason: reason,
                               automatic: allowed && recovery.permitsAutomaticRetry && browser.sheet == nil && !system.isLocked && controls.window?.isKeyWindow == true, browser: browser)

                if request.nowPlaying, !recent.privateViewing, !resolving, let state = data["state"] {
                    media.update(title: title ?? "Netflix", position: sample.position, duration: sample.duration,
                                 rate: sample.rate, state: state,
                                 artwork: artwork ?? recent.titles.first(where: { $0.id == path })?.artwork,
                                 seek: { [weak browser] seconds, duration in
                        guard let browser, browser.url?.path == path, browser.document == request.document else { return }
                        browser.seek(to: seconds, duration: duration)
                    }) { [weak browser] action in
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

    var shouldOfferPlay: Bool { recovery.shouldOfferPlay && reading.state == "Paused" }

    func recoverPlayer(_ browser: Browser) {
        guard shouldOfferPlay else { retry(browser); return }
        guard browser.canShowInfo && !browser.loading && !system.isLocked && !offline else { return }
        dismissRetry()
        browser.transport(.play)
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
        replay.cancel()
        artwork = nil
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
        history = history.nextSession()
        playerBlocked = false
        lastPlayerResponse = nil
        playbackProfile = nil
        pendingSeason = nil
        awaitingPlayback = true
        queue = QueuePlayback()
        nextOffer = nil
    }
}

struct RetryNotice: View {
    let message: String
    let retry: () -> Void
    let dismiss: () -> Void
    var offerPlay = false

    var body: some View {
        HStack(spacing: 12) {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.headline).fixedSize(horizontal: false, vertical: true)
            Button(offerPlay ? "Play" : "Retry", action: retry).buttonStyle(.borderedProminent)
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly).buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(12)
    }
}
