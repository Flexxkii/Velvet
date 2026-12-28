import Combine
import SwiftUI
import WebKit
import Playback

@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate {
    static let home = Catalogue.home.url
    static let episode = URL(string: "https://www.netflix.com/watch/81236554")!

    // The persistent website data store is created only after the launch gate opens.
    private(set) var loadedView: CinemaWebView?
    var webView: CinemaWebView {
        if let loadedView { return loadedView }
        let view = makeWebView()
        loadedView = view
        return view
    }

    var canDiscardClosedPage: Bool {
        loadedView != nil && fullscreenState == .notInFullscreen && openingPlayer == nil &&
            sheet == nil && !loading && !awaitingRequestedPlay && episodeRequest == nil
    }
    weak var replay: SmartReplay?
    private var urlObserver: AnyCancellable?
    private var fullscreenObserver: AnyCancellable?
    private var checkingReturnTo: URL?
    private var catalogueSwitch: Task<Void, Never>? {
        willSet {
            catalogueSwitch?.cancel()
            checkingReturnTo = nil
        }
    }
    private var switchingSections: Bool { catalogueSwitch != nil && (checkingReturnTo == nil || checkingReturnTo != url) }
    @Published private var openingPlayer: UUID?
    private var catalogueReturn: (player: URL, catalogue: URL, played: Bool)?
    @Published private(set) var url: URL? {
        didSet {
            // Keep the return check alive until the old player has gone.
            if checkingReturnTo == nil || checkingReturnTo != url { catalogueSwitch = nil }
            if library != nil && NetflixURL.isPlayer(oldValue) != isPlayer {
                webView.setAllMediaPlaybackSuspended(accessLocked || !isPlayer, completionHandler: nil)
            }
            if !loading && failure == nil { recovery.historyChanged(url) }
            if url != oldValue { fullscreenHandoff = nil }
            if let route = catalogueReturn, route.player == oldValue, route.catalogue == url,
               checkingReturnTo == nil, !loading {
                checkBackNavigation(from: route.player, to: route.catalogue)
            }
            if url != catalogueReturn?.player { catalogueReturn = nil }
            if NetflixURL.isPlayer(oldValue), !isPlayer { returnSection = nil }
            if NetflixURL.isPlayer(oldValue), NetflixURL.isPlayer(url), oldValue?.path != url?.path {
                // A Netflix episode change can replace the video in place
                // between successive samples of an uninterrupted session.
                wasPlaying = false
                transportPaused = false
            }
            if let selection = episodeSelection, selection.path != url?.path { episodeSelection = nil }
        }
    }
    @Published private(set) var hasStartedNavigation = false
    @Published private(set) var loading = false
    @Published private(set) var progress = 0.0
    @Published private(set) var document = 0
    @Published private(set) var seekRevision = 0
    @Published private(set) var fullscreenState = WKWebView.FullscreenState.notInFullscreen {
        didSet {
            if fullscreenState == .inFullscreen && hasPlayer {
                fullscreenCatalogue = FullScreenCatalogue()
            } else if fullscreenState != .exitingFullscreen {
                fullscreenCatalogue = nil
            }
            if fullscreenState == .notInFullscreen {
                completeFullscreenExit()
            } else if fullscreenState == .enteringFullscreen {
                fullscreenHandoff = nil
            }
        }
    }
    @Published private(set) var fullscreenCatalogue: FullScreenCatalogue? {
        willSet { fullscreenCatalogue?.stop() }
    }
    private var fullscreenHandoff: FullscreenHandoff?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var failure: String?
    private var recovery = NavigationRecovery()
    var failedNetworkLoad: Bool { failure != nil && recovery.networkFailure }
    private var retryURL: URL { recovery.retryURL }
    private var pendingPosition: (point: ResumePoint, onlyAtStart: Bool, document: Int)?
    private var seekAttempts = 0
    @Published var sheet: AppSheet? {
        didSet { if sheet != nil { fullscreenHandoff = nil } }
    }
    @Published private(set) var library: LibrarySection?
    private(set) var transportPaused = false
    private var wasPlaying = false
    @Published var episodeRequest: EpisodeRequest?
    var episodeSelection: EpisodeSelection?
    let quickAdd = QuickAddHandler()
    let search = NetflixSearchSession()
    let homeState = HomeState()
    @Published var dockCollapsed = false
    var playerInset: CGFloat { embeddedPlayer ? (dockCollapsed ? 158 : 240) : 0 }
    @Published private(set) var browsingRevision = 0
    var embeddedPlayer: Bool {
        library != nil && isPlayer && !accessLocked && failure == nil && fullscreenState == .notInFullscreen
    }
    private var returnSection: LibrarySection?
    var previewRequest: PreviewRequest?
    var cataloguePlayback: CataloguePlayback?
    @Published private(set) var accessLocked = true

    func lockContent() {
        accessLocked = true
        resetBrowsing()
        nextSheet = nil
        previewHandoff = nil
        sheet = nil
        notice = nil
        episodeRequest = nil
        episodeSelection = nil
        previewRequest = nil
        cataloguePlayback = nil
        cancelPendingSeek()
        webView.isHidden = true
        webView.pauseAllMediaPlayback(completionHandler: nil)
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        webView.closeAllMediaPresentations(completionHandler: nil)
    }

    func unlockContent() {
        guard accessLocked else { return }
        accessLocked = false
        webView.isHidden = false
        if url == nil { load(Self.home) }
        else if library == nil || embeddedPlayer { webView.setAllMediaPlaybackSuspended(false, completionHandler: nil) }
    }

    func cancelPendingSeek() {
        cancelTimelineReveal()
        pendingPosition = nil
        pendingScene = nil
        requestedPlay = nil
    }

    private func cancelTimelineReveal() {
        guard isPlayer, let path = url?.path, webView.url?.path == path else { return }
        webView.callAsyncJavaScript(PlayerReadout.cancelSceneSeek,
            arguments: ["expectedPath": path], in: nil, in: .defaultClient, completionHandler: nil)
    }

    func observeTransport(_ reading: Reading) {
        // A mounted player can still fail before the first frame. Do not
        // carry a stalled page into the viewer's next attempt from Browse.
        if reading.playingVideo, catalogueReturn?.player == url {
            catalogueReturn?.played = true
        }
        let active = reading.playingVideo || reading.state == "Buffering"
        if active != wasPlaying {
            wasPlaying = active
            if wasPlaying { transportPaused = false }
        }
    }

    func resetFullscreenCatalogue() {
        fullscreenHandoff = nil
        if fullscreenCatalogue != nil { fullscreenCatalogue = hasPlayer ? FullScreenCatalogue() : nil }
    }

    func resetBrowsing() {
        resetFullscreenCatalogue()
        cancelPlayerOpening()
        catalogueReturn = nil
        catalogueSwitch = nil
        search.reset()
        homeState.reset()
        browsingRevision += 1
        returnSection = nil
        dockCollapsed = false
    }

    func showLibrary(_ section: LibrarySection) {
        guard !accessLocked, fullscreenState == .notInFullscreen else { return }
        guard episodeRequest == nil else { showNotice("Finishing the queued episode selection…"); return }
        catalogueSwitch = nil
        if library == nil {
            webView.window?.makeFirstResponder(nil)
            if !isPlayer {
                webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
            }
        }
        library = section
    }

    func closeLibrary() {
        guard !accessLocked, library != nil else { return }
        if isPlayer { returnSection = library }
        library = nil
        webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        webView.window?.makeFirstResponder(webView)
    }

    func preparePreviewPlayback() async {
        guard !accessLocked, library != nil else { return }
        returnSection = library
        library = nil
        await webView.setAllMediaPlaybackSuspended(false)
    }

    private var nextSheet: AppSheet?
    private var previewHandoff: (() -> Void)?

    // Let WebKit finish leaving the suspended catalogue and let the sheet
    // release keyboard focus before opening the verified Netflix watch URL.
    func playAfterDismissal(_ target: CataloguePlayback, history: WatchHistory) {
        guard !accessLocked, sheet == .title, target.profile == history.profileKey,
              target.destination != nil else { return }
        previewHandoff = { [weak self, weak history, document, url] in
            guard let self, !self.accessLocked, self.document == document, self.url == url,
                  history?.profileKey == target.profile, target.expires > .now,
                  let destination = target.destination else { return }
            self.webView.window?.makeFirstResponder(self.webView)
            self.startPlayback(at: destination)
            self.cataloguePlayback = target
        }
        sheet = nil
    }

    @Published private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?
    private struct SceneRequest {
        let item: RecentTitle
        let document: Int
        let expires = ContinuousClock.now + .seconds(25)
        var attempts = 0
        let id = UUID()
        var sent = false
        var inFlight = false
        var attemptedBuffer = false
        var label = "Bookmark"
    }
    private var pendingScene: SceneRequest?
    private var requestedPlay: (path: String, document: Int, expires: ContinuousClock.Instant)?

    var awaitingRequestedPlay: Bool {
        guard let request = requestedPlay else { return false }
        return request.document == document && request.path == requestedPath && .now < request.expires
    }

    func showNotice(_ message: String) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.notice = nil
        }
    }

    func presentAfterDismissal(_ target: AppSheet) {
        if sheet == nil { sheet = target }
        else { nextSheet = target; sheet = nil }
    }

    func didDismissSheet() {
        guard !accessLocked else { return }
        if let previewHandoff {
            self.previewHandoff = nil
            previewHandoff()
        } else if let nextSheet {
            self.nextSheet = nil
            sheet = nextSheet
        } else if let view = fullscreenCatalogue?.webView {
            view.window?.makeFirstResponder(view)
        } else if library == nil {
            webView.window?.makeFirstResponder(webView)
        }
    }

    var failedPlayer: Bool { failure != nil && NetflixURL.isPlayer(retryURL) }
    var requestedPath: String? {
        guard openingPlayer == nil else { return nil }
        return failedPlayer ? retryURL.path : (isPlayer ? url?.path : nil)
    }

    var isPlayer: Bool { NetflixURL.isPlayer(url) }
    private var hasPlayer: Bool { openingPlayer == nil && !accessLocked && library == nil && isPlayer && failure == nil }
    var canShowInfo: Bool { hasPlayer && fullscreenState == .notInFullscreen }
    var canShowEpisodes: Bool {
        hasPlayer && !loading && (fullscreenState == .notInFullscreen || fullscreenState == .inFullscreen)
    }

    // Let WebKit finish returning the live player before navigating to a title
    // explicitly confirmed in the other window. A normal exit never reloads it.
    func exitPlayerFullscreen(playing destination: URL? = nil) {
        guard !accessLocked, fullscreenState == .inFullscreen, sheet == nil, let url else { return }
        if let destination {
            guard canShowEpisodes, NetflixURL.isPlayer(destination) else { return }
        }
        let exit = FullscreenHandoff(source: url, document: document,
                                      destination: destination?.path == url.path ? nil : destination,
                                      deadline: .now + .seconds(5))
        fullscreenHandoff = exit
        // Ask the page to exit normally. Closing all media presentations
        // can report completion while the view is still in WebKit's window.
        webView.callAsyncJavaScript("""
            if (!document.fullscreenElement) return false;
            await document.exitFullscreen();
            return true;
            """, arguments: [:], in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.fullscreenHandoff?.id == exit.id, self.fullscreenState == .inFullscreen,
                  (try? result.get() as? Bool) != true else { return }
            self.fullscreenHandoff = nil
            self.webView.window?.makeKeyAndOrderFront(nil)
        }
    }

    // The fullscreen notification can precede WebKit reattaching the player.
    // Retry only that attachment, and never an obsolete navigation.
    private func completeFullscreenExit() {
        guard let exit = fullscreenHandoff else { return }
        Task { [weak self] in
            while let self, self.fullscreenHandoff?.id == exit.id {
                guard self.canShowInfo, !self.loading, self.sheet == nil, self.webView.url == self.url else {
                    self.fullscreenHandoff = nil
                    return
                }
                let window = self.webView.controls?.window
                let result = exit.outcome(document: self.document, url: self.url,
                                          attached: window != nil && self.webView.window === window)
                if result == .wait {
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                    continue
                }
                self.fullscreenHandoff = nil
                if case .play(let destination) = result { self.startPlayback(at: destination) }
                if result == .timeout { self.showNotice("The player is still returning. Choose the title again.") }
                return
            }
        }
    }

    var title: String {
        if isPlayer { return "Now Watching" }
        if let page = Catalogue(url: url) { return page.name }
        if Catalogue.query(in: url) != nil { return "Search Results" }
        return url?.host ?? "Velvet"
    }

    private func makeWebView() -> CinemaWebView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = true
        config.websiteDataStore = .default()
        config.userContentController.addUserScript(WKUserScript(
            source: PlayerReadout.shortcuts + ";\n" + LanguageReadout.manualChoices, injectionTime: .atDocumentStart,
            forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.add(quickAdd, contentWorld: .defaultClient, name: "queueCard")
        config.userContentController.addUserScript(WKUserScript(
            source: CardReadout.listener, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        let webView = CinemaWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        quickAdd.browser = self
        webView.allowsBackForwardNavigationGestures = true
        webView.underPageBackgroundColor = .black
        urlObserver = webView.publisher(for: \.url).removeDuplicates().sink { [weak self] value in
            self?.url = value
        }
        webView.publisher(for: \.isLoading).removeDuplicates().assign(to: &$loading)
        fullscreenObserver = webView.publisher(for: \.fullscreenState).removeDuplicates().sink { [weak self] value in
            self?.fullscreenState = value
        }
        webView.publisher(for: \.estimatedProgress).removeDuplicates().assign(to: &$progress)
        webView.publisher(for: \.canGoBack).removeDuplicates().assign(to: &$canGoBack)
        webView.publisher(for: \.canGoForward).removeDuplicates().assign(to: &$canGoForward)
        return webView
    }

    func load(_ destination: URL) {
        guard !accessLocked else { return }
        prepareNavigation(to: destination)
        webView.load(URLRequest(url: destination))
    }

    private func prepareNavigation(to destination: URL) {
        fullscreenHandoff = nil
        openingPlayer = nil
        catalogueReturn = nil
        // Stop an outgoing autoplay preview before releasing the catalogue's
        // media suspension. Otherwise it can start again during the handoff.
        if library != nil, NetflixURL.isPlayer(destination), Catalogue(url: url) != nil {
            webView.pauseAllMediaPlayback(completionHandler: nil)
        }
        catalogueSwitch = nil
        cataloguePlayback = nil
        episodeRequest = nil
        episodeSelection = nil
        let origin = library
        closeLibrary()
        if NetflixURL.isPlayer(destination) {
            if let origin { returnSection = origin }
        } else { returnSection = nil }
        transportPaused = false
        pendingPosition = nil
        pendingScene = nil
        requestedPlay = nil
        notice = nil
        failure = nil
    }

    func open(_ destination: Catalogue) {
        guard !accessLocked else { return }
        let target = destination.url
        // An earlier click may still be waiting for Netflix to update history.
        // Supersede that document instead of racing it with another click.
        guard !switchingSections, document > 0, !webView.isLoading, failure == nil, sheet == nil,
              let source = url, source == webView.url else {
            load(target)
            return
        }
        // Returning through the actual history item preserves the initialized
        // catalogue. A redirect, new document or different section cannot reuse it.
        let canReturn = catalogueReturn?.played == true && catalogueReturn?.player == source &&
            catalogueReturn?.catalogue == target &&
            webView.backForwardList.backItem?.url == target && webView.backForwardList.currentItem?.url == source
        guard canReturn || Catalogue(url: source)?.url == source else { load(target); return }
        if source == target {
            if library != nil { closeLibrary() }
            else { load(target) }
            return
        }

        prepareNavigation(to: target)
        // A newer command cancels both the navigation and its fallback.
        catalogueSwitch = Task { [weak self, webView, document] in
            defer { if !Task.isCancelled { self?.catalogueSwitch = nil } }
            guard !Task.isCancelled else { return }
            let followed: Bool
            if canReturn, let previous = webView.backForwardList.backItem, previous.url == target {
                guard webView.url == source else { return }
                self?.checkingReturnTo = target
                webView.go(to: previous)
                followed = true
            } else if canReturn {
                followed = false
            } else {
                followed = (try? await webView.callAsyncJavaScript(CatalogueChrome.followLink,
                    arguments: ["source": source.absoluteString, "destination": target.absoluteString],
                    in: nil, contentWorld: .defaultClient) as? Bool) == true
            }
            if followed {
                do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            }
            if canReturn && webView.url == target {
                await self?.reloadStuckPlayer(from: source, to: target, document: document)
                return
            }
            guard !Task.isCancelled, let self, self.document == document, self.url == source,
                  webView.url == source, !webView.isLoading, self.failure == nil, self.library == nil,
                  self.sheet == nil, !self.accessLocked else { return }
            self.load(target)
        }
    }

    private func checkBackNavigation(from source: URL, to target: URL) {
        catalogueSwitch = Task { [weak self, document] in
            defer { if !Task.isCancelled { self?.catalogueSwitch = nil } }
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            await self?.reloadStuckPlayer(from: source, to: target, document: document)
        }
        checkingReturnTo = target
    }

    private func reloadStuckPlayer(from source: URL, to target: URL, document: Int) async {
        func stillReturning() -> Bool {
            !Task.isCancelled && self.document == document && url == target && webView.url == target &&
                !webView.isLoading && failure == nil && library == nil && sheet == nil && !accessLocked
        }
        guard stillReturning() else { return }
        let showingPlayer = try? await webView.callAsyncJavaScript(CatalogueChrome.playerStillVisible,
            arguments: ["source": source.absoluteString, "destination": target.absoluteString],
            in: nil, contentWorld: .defaultClient) as? Bool
        if showingPlayer == true && stillReturning() { webView.reload() }
    }

    var hasReturnSection: Bool { returnSection != nil && isPlayer }

    func back() {
        cancelPlayerOpening()
        catalogueSwitch = nil
        episodeRequest = nil
        episodeSelection = nil
        if library != nil {
            closeLibrary()
            returnSection = nil
        } else if isPlayer, let section = returnSection {
            returnSection = nil
            showLibrary(section)
        }
        else { webView.goBack() }
    }

    func forward() {
        cancelPlayerOpening()
        catalogueSwitch = nil
        episodeRequest = nil
        episodeSelection = nil
        webView.goForward()
    }

    func reload() {
        cancelPlayerOpening()
        catalogueSwitch = nil
        episodeRequest = nil
        episodeSelection = nil
        closeLibrary()
        if failure != nil { load(retryURL) }
        else if url == nil { load(Self.home) }
        else { webView.reload() }
    }

    private func cancelPlayerOpening() {
        guard openingPlayer != nil else { return }
        openingPlayer = nil
        pendingPosition = nil
        requestedPlay = nil
    }

    func startPlayback(at destination: URL) {
        guard !accessLocked, NetflixURL.isPlayer(destination) else { return }
        let source = url
        let canReuse = openingPlayer == nil && !switchingSections && !webView.isLoading &&
            failure == nil && sheet == nil && source == webView.url &&
            Catalogue(url: source)?.url == source && NetflixURL.sharedLink(destination.absoluteString) == destination
        prepareNavigation(to: destination)
        requestedPlay = (destination.path, document + 1, .now + .seconds(12))
        guard canReuse, let source else {
            webView.load(URLRequest(url: destination))
            return
        }

        // Keep ownership independent of requestedPlay. A pause can revoke
        // autoplay during a resume without discarding the saved position.
        let id = UUID()
        openingPlayer = id
        webView.callAsyncJavaScript(CatalogueChrome.openPlayer,
            arguments: ["source": source.absoluteString, "destination": destination.absoluteString],
            in: nil, in: .defaultClient) { [weak self, document] result in
            guard let self, self.openingPlayer == id else { return }
            defer { self.openingPlayer = nil }
            guard self.document == document, !self.accessLocked, self.failure == nil,
                  !self.webView.isLoading else { return }
            let route = try? result.get() as? String
            if self.webView.url == source, route == nil || route == "unavailable" {
                guard self.library == nil, self.sheet == nil else { self.cancelPlayerOpening(); return }
                self.webView.load(URLRequest(url: destination))
                return
            }
            guard self.webView.url == destination, route != "departed" else {
                self.cancelPlayerOpening()
                return
            }
            self.recovery.historyChanged(destination)
            guard route == "player" || route == "gated" else {
                // Reload the pushed entry so Back still returns to Browse.
                self.webView.reload()
                return
            }
            if route == "player" { self.catalogueReturn = (destination, source, false) }
            self.seekAttempts = 0
            self.requestedPlay?.document = document
            if self.pendingPosition?.point.path == destination.path {
                self.pendingPosition?.document = document
            }
        }
    }

    func play(_ item: SavedTitle) {
        guard item.valid, !item.catalogue, !accessLocked else { return }
        if item.path == url?.path, isPlayer, failure == nil { closeLibrary(); transport(.play); return }
        startPlayback(at: item.url)
    }

    func resume(_ title: RecentTitle) {
        if title.completed == true { play(SavedTitle(title)); return }
        if title.url.path == url?.path, isPlayer, failure == nil {
            closeLibrary()
            transport(.play)
        } else {
            startPlayback(at: title.url)
            pendingPosition = (title.point, true, document + 1)
        }
    }

    func open(scene: SceneBookmark) {
        guard !accessLocked, scene.item.point.valid else { return }
        replay?.interruptStart()
        let samePlayer = isPlayer && !loading && failure == nil && url?.path == scene.item.id
        if samePlayer { cancelTimelineReveal(); closeLibrary() } else { load(scene.item.url) }
        pendingPosition = nil
        pendingScene = SceneRequest(item: scene.item, document: samePlayer ? document : document + 1)
        if !samePlayer { requestedPlay = (scene.item.id, document + 1, .now + .seconds(12)) }
    }

    // A library click can land on Netflix's initial Play screen. Honor that
    // request once, before the first playing sample, never after a user pause.
    func startRequestedTitleIfPaused(_ sample: Reading) {
        guard awaitingRequestedPlay, sample.state == "Paused" else { return }
        requestedPlay = nil
        transport(.play)
    }

    func seek(to seconds: Double, duration: Double) {
        guard canShowInfo, !loading, let path = requestedPath, webView.url?.path == path,
              let point = ResumePoint(path: path, position: seconds, duration: duration) else { return }
        replay?.interruptStart()
        // A scrub back to the current time may need no new JavaScript seek.
        cancelTimelineReveal()
        pendingPosition = nil
        pendingScene = SceneRequest(item: RecentTitle(name: "", point: point), document: document, label: "Seek")
        // Wake the monitor for a fresh, guarded sample instead of waiting for its next tick.
        seekRevision += 1
    }

    func setVolume(_ fraction: Double) {
        guard canShowInfo, !loading, let path = requestedPath, webView.url?.path == path,
              (0...1).contains(fraction) else { return }
        webView.callAsyncJavaScript(PlayerReadout.player + """
            if (blocked || !video || location.pathname !== expectedPath) return;
            if (level > 0) video.volume = level;
            video.muted = level === 0;
            """, arguments: ["level": fraction, "expectedPath": path],
            in: nil, in: .defaultClient, completionHandler: nil)
    }

    private func applyingScene(to sample: Reading) -> Bool {
        guard let scene = pendingScene else { return false }
        let point = scene.item.point
        guard ContinuousClock.now < scene.expires, sample.state != "Ended" else {
            pendingScene = nil
            showNotice("Use the timeline to reach \(point.timestamp).")
            return false
        }
        guard document >= scene.document else { return true }
        guard document == scene.document, isPlayer, url?.path == point.path else {
            pendingScene = nil
            return false
        }
        // A stepped rewind can span several samples while Netflix fetches data.
        // Do not count those ticks as retries or supersede our own command.
        if scene.inFlight { return true }
        guard sample.playingVideo || sample.state == "Paused",
              let position = sample.position, let duration = sample.duration else { return true }
        // Allow for playback advancing after dispatch, but don't swallow a
        // short scrub when the first fresh sample arrives.
        let tolerance = scene.sent || scene.label != "Seek" ? 2.0 : 0.05
        if abs(duration - point.duration) < 2, abs(position - point.position) <= tolerance {
            pendingScene = nil
            showNotice("\(scene.label) · \(point.timestamp)")
            return false
        }
        guard abs(duration - point.duration) < 2, scene.attempts < 5 else {
            pendingScene = nil
            showNotice("Netflix couldn’t seek to \(point.timestamp). Use the timeline to reach this scene.")
            return false
        }
        pendingScene?.attempts += 1
        let useBuffer = scene.attempts >= 3
        if !scene.sent || (useBuffer && !scene.attemptedBuffer) {
            pendingScene?.sent = true
            pendingScene?.inFlight = true
            pendingScene?.attemptedBuffer = useBuffer
            webView.callAsyncJavaScript(PlayerReadout.sceneSeek, arguments: [
                "seconds": point.position, "length": point.duration, "expectedPath": point.path,
                "fallback": useBuffer, "scrub": scene.label == "Seek"
            ], in: nil, in: .defaultClient) { [weak self, document] result in
                guard let self, document == self.document, self.pendingScene?.id == scene.id else { return }
                self.pendingScene?.inFlight = false
                if case .success(let value) = result {
                    if value as? Bool == true { return }
                    if value as? String == "interrupted" {
                        self.pendingScene = nil
                        return
                    }
                }
                self.pendingScene?.sent = false
            }
        }
        return true
    }

    func retry(at point: ResumePoint?, resumePlayback: Bool = true) {
        let path = requestedPath
        let scene = pendingScene.flatMap { $0.item.id == path ? $0 : nil }
        let resume = pendingPosition.flatMap { $0.point.path == path ? $0 : nil }
        let allowPlayback = resumePlayback && !transportPaused
        let shouldStart = requestedPlay?.path == path
        let restore = point.flatMap { $0.path == path && $0.valid ? $0 : nil }
        pendingPosition = nil
        pendingScene = nil
        requestedPlay = nil
        reload()
        if let scene {
            pendingScene = SceneRequest(item: scene.item, document: document + 1, label: scene.label)
        } else if let resume {
            pendingPosition = (resume.point, resume.onlyAtStart, document + 1)
        } else if let restore {
            pendingScene = SceneRequest(item: RecentTitle(name: "", point: restore), document: document + 1,
                                        label: "Resumed")
        }
        if let path, allowPlayback, shouldStart || restore != nil {
            requestedPlay = (path, document + 1, .now + .seconds(18))
        }
    }

    /// Avoid persisting startup samples over the saved position while
    /// WebKit is still preparing its seekable range.
    func applyingPosition(to sample: Reading) -> Bool {
        if sample.playingVideo && requestedPlay?.document == document { requestedPlay = nil }
        if pendingScene != nil { return applyingScene(to: sample) }
        guard let pendingPosition else { return false }
        guard document >= pendingPosition.document else { return true }
        let point = pendingPosition.point
        guard document == pendingPosition.document, isPlayer, url?.path == point.path, seekAttempts < 5 else {
            self.pendingPosition = nil
            return false
        }
        guard sample.playingVideo, let seconds = sample.position, let duration = sample.duration else { return true }
        guard abs(duration - point.duration) < 2, abs(seconds - point.position) >= 5,
              !pendingPosition.onlyAtStart || seconds <= 5 else {
            self.pendingPosition = nil
            return false
        }
        seekAttempts += 1
        webView.callAsyncJavaScript(PlayerReadout.restore, arguments: [
            "seconds": point.position, "length": point.duration,
            "onlyAtStart": pendingPosition.onlyAtStart, "expectedPath": point.path
        ], in: nil, in: .defaultClient) { [weak self, document] result in
            guard let self, document == self.document, self.pendingPosition?.point == point else { return }
            if case .success(let value) = result, value as? Bool == true { self.pendingPosition = nil }
        }
        return true
    }

    func transport(_ command: TransportCommand) {
        guard !accessLocked, library == nil || embeddedPlayer, isPlayer, failure == nil, let url, webView.url?.path == url.path else { return }
        if command == .pause || command == .toggle || command == .play {
            transportPaused = command == .pause || (command == .toggle && wasPlaying)
            requestedPlay = nil
            if transportPaused { replay?.interruptStart() }
        }
        if command == .backward || command == .forward { replay?.interruptStart(); pendingPosition = nil; pendingScene = nil }
        webView.callAsyncJavaScript(PlayerReadout.transport,
            arguments: ["action": command.rawValue, "expectedPath": url.path, "interval": SkipInterval.seconds(for: command)],
            in: nil, in: .defaultClient, completionHandler: nil)
    }

    func pausePlayback() {
        guard isPlayer, failure == nil, webView.url == url else { return }
        replay?.interruptStart()
        requestedPlay = nil
        transportPaused = true
        webView.pauseAllMediaPlayback(completionHandler: nil)
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Only Netflix can take over the app window. Subframes retain WebKit's normal policy.
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard let destination = action.request.url, NetflixURL.allows(destination) else {
            decisionHandler(.cancel)
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            view.load(action.request)
            return
        }
        recovery.request(destination)
        decisionHandler(.allow)
    }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame else { decisionHandler(.allow); return }
        guard response.canShowMIMEType, let url = response.response.url, NetflixURL.allows(url) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    private var sidebarVisible = true

    // A new document needs its own sheet. History changes inside the same
    // document are handled by CinemaWindow's URL observation.
    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
        guard let navigation, recovery.commit(navigation, url: view.url) else { return }
        document += 1
        episodeSelection = nil
        transportPaused = false
        wasPlaying = false
        notice = nil
        if let pendingScene, view.url?.path != pendingScene.item.id { self.pendingScene = nil }
        seekAttempts = 0
        if let pendingPosition, view.url?.path != pendingPosition.point.path { self.pendingPosition = nil }
        updateCatalogue(sidebarVisible: sidebarVisible)
    }

    func updateCatalogue(sidebarVisible: Bool) {
        self.sidebarVisible = sidebarVisible
        guard webView.url?.host == "www.netflix.com" else { return }
        webView.evaluateJavaScript(CatalogueChrome.script(sidebarVisible: sidebarVisible),
                                   in: nil, in: .defaultClient, completionHandler: nil)
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        if let navigation { recovery.finish(navigation, url: view.url) }
    }

    func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let navigation else { return }
        recovery.start(navigation)
        fullscreenHandoff = nil
        openingPlayer = nil
        catalogueReturn = nil
        catalogueSwitch = nil
        if !hasStartedNavigation { hasStartedNavigation = true }
        failure = nil
    }

    static func message(for error: Error) -> String {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet: "Your Mac is offline. Reconnect to load Netflix."
        case .networkConnectionLost: "The connection to Netflix was interrupted. Check your connection and try again."
        case .timedOut: "Netflix took too long to respond. Try again in a moment."
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: "This network couldn’t reach Netflix. Check your connection."
        default: error.localizedDescription
        }
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        guard let navigation, recovery.fail(navigation, error: error) else { return }
        failure = Self.message(for: error)
    }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        webView(view, didFailProvisionalNavigation: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        recovery.terminated()
        fullscreenHandoff = nil
        failure = "The player stopped responding. Reload to continue."
    }
}

final class CinemaWebView: WKWebView {
    weak var controls: WindowControls?
    weak var owner: Browser?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard owner?.accessLocked != true else { return false }
        // Netflix consumes modified F and M as full screen and mute. Route Mac
        // equivalents first, leaving plain F and M with the player.
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if fullscreenState == .notInFullscreen, let controls {
            if key == "f", flags == [.control, .command] {
                if !event.isARepeat { controls.toggleFullScreen() }
                return true
            }
            if owner?.sheet == nil, let key {
                let action = PlaybackShortcuts.action(key: key, flags: flags)
                if action == .cinema, let owner, controls.canToggleCinema(in: owner) {
                    if !event.isARepeat { controls.toggleCinema() }
                    return true
                }
                // Handle the window toggle locally, even before the menu is installed.
                if action == .mini, NetflixURL.isPlayer(url), owner?.canShowInfo != false,
                   !controls.minimized {
                    if !event.isARepeat { controls.toggleMiniPlayer() }
                    return true
                }
                if action != nil || (flags == .command && !controls.miniPlayer && ["k", "e", "b"].contains(key)) {
                    if event.isARepeat { return true }
                    return NSApp.mainMenu?.performKeyEquivalent(with: event) == true
                }
            }
            if flags == .command, let owner, key == "/" || key == "l" {
                if !event.isARepeat { owner.sheet = key == "/" ? .shortcuts : .link }
                return true
            }
            if flags == .command && key == "f" {
                if !controls.miniPlayer { owner?.showSearch() }
                return true
            }
            if key == "m" && flags == .command && !controls.fullScreen {
                window?.performMiniaturize(nil)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct PlayerView: NSViewRepresentable {
    @ObservedObject var browser: Browser
    let controls: WindowControls

    func makeNSView(context: Context) -> NSView {
        // WebKit swaps the web view for a placeholder during element fullscreen.
        // Keep SwiftUI layout on the container so a pause can't resize the
        // detached player to match the original window.
        let container = NSView()
        let player = browser.webView
        player.controls = controls
        player.owner = browser
        player.frame = container.bounds
        player.autoresizingMask = [.width, .height]
        container.addSubview(player)
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {
        let covered = browser.accessLocked || (browser.library != nil && !browser.embeddedPlayer)
        let returning = view.isHidden && !covered && browser.library == nil
        view.setAccessibilityHidden(covered || browser.fullscreenCatalogue != nil)
        browser.webView.setAccessibilityHidden(covered)
        view.isHidden = covered
        if returning, browser.sheet == nil, let window = view.window, window.isKeyWindow,
           window.firstResponder == nil || window.firstResponder === window {
            window.makeFirstResponder(browser.webView)
        }
    }
}
