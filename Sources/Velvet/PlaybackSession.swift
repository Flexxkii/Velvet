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
        let seekRevision: Int

        @MainActor func matches(_ browser: Browser) -> Bool {
            path == browser.requestedPath && document == browser.document &&
            failed == browser.failedPlayer && seekRevision == browser.seekRevision
        }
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
    @Published private(set) var playerReadTimedOut = false
    private(set) var playerBlocked = false
    @Published private(set) var nextOffer: QueuePlayback.Offer?
    private var queue = QueuePlayback()
    private var playbackProfile: String?
    private var pendingSeason: SeasonProgress?
    private enum QueueStart { case direct, verifying, handled }
    private var queueStart = QueueStart.direct

    /// The player may report Playing before the title sheet has verified a
    /// linkless selection. Its watch path is not a second queue selection.
    func consumePlayback(path: String, browser: Browser, recent: WatchHistory) {
        if browser.episodeRequest != nil || (browser.sheet == .title && browser.previewRequest != nil) {
            if queueStart == .direct { queueStart = .verifying }
            return
        }
        let selection = browser.cataloguePlayback
        browser.cataloguePlayback = nil
        let start = queueStart
        queueStart = .handled
        guard !recent.privateViewing else {
            browser.episodeSelection = nil
            return
        }
        // An explicit resume can target this document again after its first
        // Playing sample. consumeEpisode verifies and clears that request once.
        if browser.episodeSelection != nil {
            browser.consumeEpisode(path: path, history: recent)
            return
        }
        guard start != .handled else { return }
        if let selection {
            guard selection.matches(path: path, profile: recent.profileKey, document: browser.document) else { return }
            recent.beginPlayback(selection.id)
            pendingSeason = selection.season
        } else if start == .direct {
            recent.beginPlayback(path)
        }
    }

    func cancelQueue() {
        queue.cancel()
        nextOffer = nil
    }

    private func canUse(_ offer: QueuePlayback.Offer, browser: Browser) -> Bool {
        offer == queue.offer && offer.profile == playbackProfile && offer.path == browser.requestedPath &&
        browser.document == current?.document && browser.webView.url?.path == offer.path &&
        !system.isLocked && !offline && !browser.loading && browser.canShowInfo && !browser.transportPaused &&
        browser.sheet == nil && !playerBlocked && !pauseOnStart && !replay.isActive
    }

    func watchCredits(_ offer: QueuePlayback.Offer, browser: Browser) {
        guard offer.watchCredits, canUse(offer, browser: browser) else { return }
        cancelQueue()
        browser.webView.callAsyncJavaScript(PlayerCue.watchCredits, arguments: ["expectedPath": offer.path],
                                            in: nil, in: .defaultClient) { [weak browser] result in
            guard let browser, browser.requestedPath == offer.path else { return }
            if case .success(let value) = result, value as? Bool == true { return }
            browser.showNotice("Velvet autoplay canceled. Check Netflix’s controls to watch the credits.")
        }
    }

    func playNext(_ offer: QueuePlayback.Offer, choice: QueuePlayback.Choice, browser: Browser,
                  recent: WatchHistory, timer: SleepTimer) {
        guard canUse(offer, browser: browser), offer.profile == recent.profileKey, timer.permitsAdvance else { return }
        switch choice {
        case .queue:
            guard !recent.privateViewing, let item = offer.item,
                  item == recent.personal.next(after: offer.path) else { return }
            cancelQueue()
            recent.play(item, in: browser)
        case .episode:
            guard offer.episode != nil else { return }
            cancelQueue()
            browser.webView.callAsyncJavaScript(PlayerCue.confirm, arguments: [
                "expectedPath": offer.path, "kind": PlayerCue.next.rawValue
            ], in: nil, in: .defaultClient) { [weak browser] result in
                guard let browser, browser.requestedPath == offer.path else { return }
                if case .success(let value) = result, value as? Bool == true { return }
                browser.showNotice("The next episode button changed. Use Netflix’s controls.")
            }
        }
    }

    private func observeQueue(browser: Browser, recent: WatchHistory, timer: SleepTimer, path: String,
                              data: [String: String], allowed: Bool) {
        let next = recent.privateViewing ? nil : recent.personal.next(after: path)
        let defaults = UserDefaults.standard
        let remaining = reading.duration.flatMap { duration in reading.position.map { duration - $0 } }
        let ready = allowed && !browser.transportPaused && timer.permitsAdvance &&
            recent.profileKey == playbackProfile && !replay.isActive
        let episode = data["cue"] == PlayerCue.next.rawValue
        let credits = data["watchCredits"] != nil
        let name = data["nextTitle"].flatMap { $0.isEmpty ? nil : $0 } ??
            title?.components(separatedBy: " · ").first ?? "Next Episode"
        let details = episode ? QueuePlayback.Episode(title: name, artwork: RecentTitle.imageURL(data["nextArtwork"]) ?? artwork) : nil
        var estimate: Double?
        if ready, let next, episode || credits || reading.state == "Ended" || (remaining ?? .infinity) <= 20 {
            let time = QueueEstimate(queue: [next], titles: recent.titles)
            if time.unknown == 0 { estimate = time.seconds }
        }
        let due = queue.observe(path: path, profile: playbackProfile, next: next, state: reading.state,
                                remaining: remaining, postplay: episode || credits, allowed: ready,
                                automatic: defaults.bool(forKey: "playQueue"), now: ProcessInfo.processInfo.systemUptime,
                                episode: details, advanceEpisodes: defaults.bool(forKey: "advanceEpisodes"),
                                watchCredits: credits, queueSeconds: estimate)
        if let due { playNext(due, choice: due.primary, browser: browser, recent: recent, timer: timer) }
        if nextOffer != queue.offer { nextOffer = queue.offer }
    }
    private var lastPoint: ResumePoint?
    private var interruption = PlaybackInterruption()
    private var mediaErrorDismissed = false
    private let media = NowPlaying()
    let system = SystemEvents()
    private var current: Monitor?
    private(set) var pauseOnStart = false
    private var intent = PlaybackIntent.starting
    private var starting: Bool { intent == .starting }
    private var postplay: (path: String, profile: String, time: TimeInterval)?

    private var limit: Int {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "autoRetry") else { return 0 }
        return max(1, min(3, defaults.object(forKey: "retryLimit") as? Int ?? 1))
    }

    func pause(_ browser: Browser) {
        interruption.cancel()
        guard browser.isPlayer else { return }
        dismissRetry()
        pauseOnStart = starting || reading.state == "Buffering"
        browser.pausePlayback()
    }

    func cancelPendingPause() { pauseOnStart = false }

    private func suspendCountdowns() {
        queue.suspend()
        nextOffer = nil
        automation.suspend()
        prompt = nil
        budget.navigate(to: budget.path)
        retryMessage = nil
        recovery.observe(state: nil, position: nil, startupPending: false)
    }

    func start(browser: Browser, controls: WindowControls, timer: SleepTimer) {
        browser.replay = replay
        offline = false
        interruption = PlaybackInterruption()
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
                self.suspendCountdowns()
                let eligible = self.current?.document == browser.document && self.current?.path == browser.requestedPath &&
                    !self.pauseOnStart && self.intent != .paused && !browser.transportPaused && !browser.accessLocked &&
                    !self.system.isLocked && !controls.minimized
                if event == .offline {
                    self.offline = true
                    self.interruption.lostNetwork(path: browser.requestedPath, document: browser.document,
                        active: eligible && (self.reading.playingVideo || self.reading.state == "Buffering"))
                }
                if event == .willSleep {
                    self.interruption.sleep(path: browser.requestedPath, document: browser.document,
                                            playing: eligible && !self.playerReadTimedOut && self.reading.playingVideo)
                }
            case .didWake, .online:
                if event == .online {
                    self.offline = false
                    let failed = browser.failedNetworkLoad && !browser.transportPaused && !self.pauseOnStart &&
                        self.intent != .paused
                    self.interruption.connected(failedLoadPath: failed ? browser.requestedPath : nil,
                                                document: browser.document)
                }
                if event == .didWake { self.interruption.wake() }
                if self.system.isLocked || browser.accessLocked || controls.minimized {
                    self.interruption.cancel()
                }
            }
        }
    }

    func monitor(_ request: Monitor, browser: Browser, controls: WindowControls,
                 recent: WatchHistory, timer: SleepTimer) async {
        guard !Task.isCancelled, request.matches(browser) else { return }
        if current?.path != request.path || current?.document != request.document {
            let waiting = pauseOnStart && request.path != nil && budget.path == request.path
            let start = current?.path == request.path && playbackProfile == recent.profileKey ? queueStart : .direct
            if budget.path != request.path {
                lastPoint = nil
                interruption.cancel()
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
            queueStart = start
            pauseOnStart = waiting
            playbackProfile = recent.profileKey
            if request.path != nil { history = history.nextSession(startedAt: ProcessInfo.processInfo.systemUptime) }
        }
        current = request
        if browser.episodeRequest != nil { queueStart = .verifying }
        timer.observe(path: request.path)
        guard let path = request.path else { return }
        if !request.nowPlaying { media.clear() }
        guard NetflixURL.isWatchPath(path) else { return }
        // A provisional navigation may still have the outgoing title in the page.
        let readout = PlayerReadout.script(includeDiagnostics: request.details, includeSession: true)
        let script = "location.pathname === '\(path)' ? (\(readout)) : null"
        while !Task.isCancelled, current == request, request.matches(browser) {
            if browser.failedPlayer {
                media.clear()
                system.setPlaying(false)
                let available = browser.failedNetworkLoad &&
                    interruption.canRetryFailedLoad(path: path, document: request.document) &&
                    controls.window?.isKeyWindow == true && browser.library == nil &&
                    browser.sheet == nil && !offline && !controls.minimized && !system.isLocked && !browser.accessLocked &&
                    !interruption.sleeping && !browser.transportPaused && !pauseOnStart && !browser.loading &&
                    playbackProfile == recent.profileKey && browser.requestedPath == path && browser.document == request.document
                updateRetry(stalled: available, reason: "Connection restored", attempts: limit, browser: browser)
            } else {
                let requested = ContinuousClock.now
                let result = await Self.readPlayer(start: { reply in
                    browser.webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                        reply((try? result.get()) as? [String: String])
                    }
                }, onTimeout: {
                    guard self.current == request, request.matches(browser) else { return }
                    self.suspendCountdowns()
                    self.playerReadTimedOut = true
                    self.media.clear()
                    self.system.setPlaying(false)
                })
                guard !Task.isCancelled, current == request, request.matches(browser), browser.url?.path == path else { return }
                guard !interruption.sleeping, ContinuousClock.now - requested < .seconds(3) else {
                    suspendCountdowns()
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                if let lastPlayerResponse, ContinuousClock.now - lastPlayerResponse > .seconds(3) {
                    suspendCountdowns()
                }
                if result != nil {
                    lastPlayerResponse = .now
                    if playerReadTimedOut { playerReadTimedOut = false }
                }
                let data = result ?? [:]
                let sample = Reading(data)
                let locked = system.isLocked && (UserDefaults.standard.object(forKey: "pauseWhenLocked") as? Bool ?? true)
                let resolving = browser.episodeRequest != nil
                if resolving { queueStart = .verifying }
                let blocked = data["blocked"] != nil || controls.minimized || locked || browser.accessLocked ||
                    (browser.library != nil && !browser.embeddedPlayer) || resolving
                replay.observe(browser: browser, sample: sample, blocked: blocked || offline || system.isLocked || browser.sheet != nil)
                if let image = RecentTitle.imageURL(data["artwork"]), image != artwork { artwork = image }
                playerBlocked = blocked
                browser.observeTransport(sample)
                intent.observe(state: data["state"], mediaError: data["mediaError"] != nil)
                if sample.playingVideo && sample.position != lastPoint?.position { mediaErrorDismissed = false }
                if sample.playingVideo {
                    if pauseOnStart || locked { browser.pausePlayback() }
                    pauseOnStart = false
                } else if pauseOnStart, sample.state == "Paused", !blocked, !browser.loading,
                          data["startupPending"] == nil, data["mediaError"] == nil {
                    // A retry can land paused already. Don't cancel the next explicit Play.
                    intent = .paused
                    pauseOnStart = false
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
                let cue = data["cue"].flatMap(PlayerCue.init)
                timer.observe(path: path, state: data["state"], position: sample.position, duration: sample.duration,
                              postplay: cue == .next || data["watchCredits"] != nil)
                if interruption.shouldResume(path: path, document: request.document, state: data["state"], online: !offline,
                    allowed: limit > 0 && !blocked && data["mediaError"] == nil && !sample.seeking &&
                        !system.isLocked && !pauseOnStart && !browser.transportPaused &&
                        browser.canShowInfo && !browser.loading && browser.sheet == nil && controls.window?.isKeyWindow == true &&
                        playbackProfile == recent.profileKey && timer.permitsAdvance) {
                    browser.transport(.play)
                }
                if sample.playingVideo && !blocked && !browser.loading &&
                    !browser.transportPaused && !system.isLocked && playbackProfile == recent.profileKey {
                    consumePlayback(path: path, browser: browser, recent: recent)
                }
                if pending && starting && !blocked && browser.canShowInfo && !pauseOnStart && !system.isLocked && !browser.loading &&
                    browser.sheet == nil && controls.window?.isKeyWindow == true {
                    browser.startRequestedTitleIfPaused(sample)
                }
                let ready = !blocked && !browser.loading && !browser.applyingPosition(to: sample)
                let canAct = ready && sample.playingVideo && !browser.transportPaused && browser.sheet == nil && !system.isLocked &&
                    browser.canShowInfo && !controls.showingInfo && !controls.miniPlayer && !offline
                if canAct { languages.restoreIfNeeded(browser: browser, profileKey: recent.profileKey, title: title) }
                languages.observeCaptions(browser: browser, profileKey: recent.profileKey, title: title,
                    muted: data["muted"].map { $0 == "1" },
                    blocked: !ready || browser.embeddedPlayer || offline || system.isLocked || browser.sheet != nil, replaying: replay.isActive)
                if cue == .next, sample.playingVideo, !recent.privateViewing, let profile = recent.profileKey,
                   profile == playbackProfile {
                    postplay = (path, profile, ProcessInfo.processInfo.systemUptime)
                } else if sample.playingVideo && !browser.loading { postplay = nil }
                observeQueue(browser: browser, recent: recent, timer: timer, path: path, data: data,
                    allowed: ready && browser.sheet == nil && browser.canShowInfo && !controls.showingInfo &&
                        !offline && !system.isLocked && !pauseOnStart && retryMessage == nil &&
                        controls.window?.isKeyWindow == true)
                // Postplay has one owner even if the viewer dismissed Up Next.
                if let cue = automation.observe(cue == .next ? nil : cue, at: ProcessInfo.processInfo.systemUptime,
                                                allowed: canAct && controls.window?.isKeyWindow == true &&
                                                    retryMessage == nil && !replay.isActive && nextOffer == nil,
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
                        if let pendingSeason, recent.titles.first?.id == path, !recent.privateViewing {
                            recent.rememberSeason(pendingSeason, path: path)
                            self.pendingSeason = nil
                        }
                    }
                }

                let canRecover = browser.canShowInfo && !browser.loading && !offline && !pauseOnStart &&
                    !browser.transportPaused && !system.isLocked && browser.sheet == nil && !controls.minimized &&
                    !resolving && !replay.isSeeking
                let allowed = canRecover && !blocked
                let foreground = canRecover && controls.window?.isKeyWindow == true && !controls.showingInfo &&
                    browser.webView.url == browser.url && playbackProfile == recent.profileKey
                recovery.observe(state: allowed ? data["state"] : nil, position: sample.position,
                                 startupPending: allowed && pending, unknownLayout: allowed && sample.unknownLayout,
                                 emptyPlayer: allowed && result != nil && data["state"] == nil,
                                 loadingPercent: foreground && allowed && starting ? data["loadingPercent"].flatMap(Int.init) : nil)
                let failed = data["mediaError"] != nil && !mediaErrorDismissed && canRecover
                let networkError = interruption.canRetryNetworkError(path: path, document: request.document,
                    state: data["state"], networkError: data["networkError"] != nil)
                let reason = networkError ? "Connection restored" : failed ? "The video couldn’t load" :
                    recovery.guidance ?? (starting ? "Playback hasn’t started" : "Playback has stopped advancing")
                let recoverStartup = UserDefaults.standard.object(forKey: "recoverStartup") as? Bool ?? true
                let attempts = recovery.frozenStartup && recoverStartup ? 1 :
                    (recovery.permitsAutomaticRetry || networkError ? limit : 0)
                updateRetry(stalled: recovery.shouldOfferRetry || failed, reason: reason,
                            attempts: foreground && intent != .paused ? attempts : 0, browser: browser)

                if request.nowPlaying, !recent.privateViewing, !resolving, let state = data["state"] {
                    let seek: @MainActor (Double, Double) -> Void = { [weak browser, weak self] seconds, duration in
                        guard let browser, let self, browser.url?.path == path, browser.document == request.document,
                              !self.system.isLocked, !self.interruption.sleeping else { return }
                        browser.seek(to: seconds, duration: duration)
                    }
                    let canSeek = browser.canShowInfo && !browser.loading && !blocked && !system.isLocked
                    media.update(title: title ?? "Netflix", position: sample.position, duration: sample.duration,
                                 rate: sample.rate, state: state,
                                 artwork: artwork ?? recent.titles.first(where: { $0.id == path })?.artwork,
                                 seek: canSeek ? seek : nil) { [weak browser, weak self] action in
                        guard let browser, let self, browser.url?.path == path, browser.document == request.document,
                              !self.system.isLocked, !self.interruption.sleeping else { return }
                        browser.transport(action)
                    }
                } else {
                    media.clear()
                }
            }
            // Catch the first actionable Play screen promptly. Once there is a
            // video sample, keep position retries and recovery on their usual cadence.
            let waitingForVideo = starting && reading.state == nil && browser.awaitingRequestedPlay &&
                !browser.loading && browser.canShowInfo && !playerBlocked && !offline && !system.isLocked
            try? await Task.sleep(for: waitingForVideo ? .milliseconds(200) : .seconds(1))
        }
    }

    /// Keep a single evaluation in flight. A timeout lets the independent
    /// load monitor offer manual recovery without queuing more WebKit reads.
    static func readPlayer(timeout: Duration = .seconds(3),
                           start: (@escaping @MainActor ([String: String]?) -> Void) -> Void,
                           onTimeout: () -> Void) async -> [String: String]? {
        enum Event: Sendable {
            case timeout
            case reply([String: String]?)
        }
        guard !Task.isCancelled else { return nil }
        let (events, sender) = AsyncStream<Event>.makeStream()
        let watchdog = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            sender.yield(.timeout)
        }
        defer { watchdog.cancel(); sender.finish() }
        start { result in sender.yield(.reply(result)) }
        var expired = false
        for await event in events {
            guard !Task.isCancelled else { return nil }
            switch event {
            case .timeout:
                expired = true
                onTimeout()
            case .reply(let sample):
                return expired ? nil : sample
            }
        }
        return nil
    }

    private func updateRetry(stalled: Bool, reason: String, attempts: Int, browser: Browser) {
        let message: String?
        switch budget.decide(stalled: stalled, limit: attempts) {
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
        let paused = pauseOnStart || browser.transportPaused || intent == .paused
        dismissRetry()
        if paused && browser.requestedPath != nil { pauseOnStart = true }
        browser.retry(at: lastPoint, resumePlayback: !paused)
    }

    func dismissRetry() {
        interruption.cancel()
        recovery.dismiss()
        mediaErrorDismissed = true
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
        intent = .starting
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
        playerReadTimedOut = false
        playbackProfile = nil
        pendingSeason = nil
        queueStart = .direct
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
