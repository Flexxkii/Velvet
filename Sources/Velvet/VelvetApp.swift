import SwiftUI
import WebKit
import Playback

@main
struct VelvetApp: App {
    @NSApplicationDelegateAdaptor(AppActions.self) private var actions
    @State private var updates = SoftwareUpdate()
    @StateObject private var timer = SleepTimer()
    @StateObject private var menuBar = MenuBarController()
    @StateObject private var lifetime = BrowserLifetime()
    private var browser: Browser { lifetime.browser }
    @StateObject private var lock = AppLock()
    @StateObject private var controls = WindowControls()
    @Environment(\.openWindow) private var openWindow
    @AppStorage("appearance") private var appearance = Appearance.dark

    private func lockWindow() {
        lock.lock(browser, controls: controls, session: actions.session, menuBar: menuBar)
    }

    var body: some Scene {
        Window("Velvet", id: "player") {
            ZStack {
                if !lock.ready {
                    ProgressView("Checking App Lock…").frame(minWidth: 320, minHeight: 180)
                } else if browser.accessLocked {
                    LockScreen(lock: lock, browser: browser)
                } else {
                    CinemaWindow(browser: browser, controls: controls, timer: timer, recent: actions.history,
                                 menuBar: menuBar, session: actions.session)
                        .task(id: lock.enabled ? lock.idleMinutes : 0) {
                            await lock.observeIdle(session: actions.session, browser: browser, lock: lockWindow)
                        }
                }
            }
                .environment(updates)
                .task {
                    await lock.prepare()
                    if lock.ready, !lock.enabled, !Task.isCancelled { browser.unlockContent() }
                }
                .task { await updates.checkAtLaunch() }
                .onAppear {
                    lifetime.cancelCleanup()
                    actions.browser = browser
                    actions.controls = controls
                    actions.session.system.onAccessLock = lockWindow
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                    guard let window = note.object as? NSWindow, window === controls.window else { return }
                    lifetime.windowClosed(window, history: actions.history, controls: controls)
                }
                .onDisappear {
                    actions.session.system.onAccessLock = nil
                    lockWindow()
                }
                .preferredColorScheme(appearance.colorScheme)
                .tint(.red)
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Velvet") { browser.sheet = .about }
                    .disabled(browser.accessLocked || browser.sheet != nil || controls.miniPlayer)
                Button("Check for Updates…") {
                    controls.window?.makeKeyAndOrderFront(nil)
                    updates.prepareManualCheck()
                    browser.sheet = .updates
                }
                    .disabled(browser.accessLocked || browser.sheet != nil || controls.miniPlayer)
            }
            if !browser.accessLocked {
                NavigationCommands(browser: browser, controls: controls, timer: timer,
                                   history: actions.history, session: actions.session, menuBar: menuBar)
                CommandGroup(after: .appSettings) {
                    if lock.enabled { Button("Lock Velvet", action: lockWindow) }
                }
            }
        }
        Settings {
            Group {
                if browser.accessLocked, lock.ready, !lock.enabled {
                    Button("Reopen Velvet") { openWindow(id: "player") }
                        .frame(width: 420, height: 190)
                } else if browser.accessLocked { LockedSettings() }
                else {
                    Preferences(history: actions.history, browser: browser, lock: lock)
                        .onAppear { lifetime.editingSettings = true }
                        .onDisappear { lifetime.editingSettings = false }
                }
            }
                .preferredColorScheme(appearance.colorScheme)
                .tint(.red)
        }
    }
}

private struct CinemaWindow: View {
    @ObservedObject var browser: Browser
    @ObservedObject var controls: WindowControls
    let timer: SleepTimer
    @ObservedObject var recent: WatchHistory
    let menuBar: MenuBarController
    @AppStorage("menuBarVisibility") private var menuVisibility = MenuBarVisibility.off
    @Environment(SoftwareUpdate.self) private var updates
    @AppStorage(SoftwareUpdate.preference) private var checkAtLaunch = true
    @State private var appActive = NSApp.isActive
    private var concealed: Bool { (recent.privateViewing || recent.privacy.hideInactive) && !appActive }
    private var showMenuBar: Bool {
        menuVisibility.shows(player: browser.canShowInfo,
                             playing: session.reading.playingVideo)
    }
    @AppStorage(PlaybackShortcuts.key) private var shortcuts = PlaybackShortcuts()
    @AppStorage("replayInterval") private var replayInterval = 15
    @AppStorage("welcomed1") private var welcomed = false
    @AppStorage(WhatsNew.seenKey) private var seenRelease = ""
    @State private var miniSheet: AppSheet?
    @State private var beforeLibrary: NavigationSplitViewVisibility?
    @AppStorage("showQualityOverlay") private var showQualityOverlay = false
    @AppStorage("cinemaPointerInfo") private var cinemaPointerInfo = false
    @AppStorage("rememberTitles") private var rememberTitles = true
    @AppStorage("autoHideSidebar") private var autoHideSidebar = true
    @AppStorage("showQuality") private var showQuality = true
    @AppStorage("immersivePlayback") private var immersivePlayback = true
    @AppStorage("immersiveDelay") private var immersiveDelay = 2.5
    @AppStorage("pauseWhenMinimized") private var pauseWhenMinimized = true
    @AppStorage("nowPlaying") private var nowPlaying = true
    @AppStorage("showFinishTime") private var showFinishTime = false
    @AppStorage("showPlaybackHUD") private var showPlaybackHUD = true
    @AppStorage("autoFullScreen") private var autoFullScreen = false
    @ObservedObject var session: PlaybackSession
    @StateObject private var immersion = ImmersivePlayback()
    @State private var launchTimedOut = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sidebarVisible: Bool { controls.columns != .detailOnly }
    private var hideDelay: Double? {
        guard immersivePlayback || controls.cinemaMode, browser.canShowInfo, !browser.loading, !sidebarVisible, browser.sheet == nil,
              !controls.showingInfo, !controls.minimized, session.reading.playingVideo,
              session.retryMessage == nil, !controls.miniPlayer else { return nil }
        return immersiveDelay
    }

    private var monitor: PlaybackSession.Monitor {
        .init(path: browser.requestedPath,
              document: browser.document, failed: browser.failedPlayer, details: showQuality || menuVisibility != .off || showQualityOverlay || cinemaPointerInfo || controls.showingInfo || controls.miniPlayer,
              nowPlaying: nowPlaying && !recent.privateViewing, remember: rememberTitles && !recent.privateViewing,
              seekRevision: browser.seekRevision)
    }

    private var page: WatchHistory.Page {
        .init(url: browser.url, document: browser.document, loading: browser.loading, enabled: rememberTitles)
    }

    private var navigationName: String {
        if concealed || recent.privateViewing { return "Private Viewing" }
        if browser.library == .home { return "Velvet" }
        if browser.library == .search { return "Search" }
        return browser.library == nil ? (session.title ?? browser.title) : "Library"
    }

    @ViewBuilder private var libraryContent: some View {
        if browser.library != nil, recent.storageIssue != nil {
            ContentUnavailableView {
                Label("Local library unavailable", systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                Text("Private Viewing is on. Open Settings → Advanced to retry or recover your local data.")
            } actions: {
                SettingsLink { Text("Open Settings") }
            }
        } else if browser.library == .home {
            HomeDashboard(browser: browser, history: recent)
                .id(recent.profileKey).id(browser.browsingRevision)
        } else if browser.library == .search {
            NetflixSearch(browser: browser, history: recent)
        } else if let section = browser.library {
            Library(browser: browser, history: recent, section: section, concealed: concealed)
                .id(section).id(recent.libraryRevision)
        }
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $controls.columns) {
            Group {
                if let catalogue = browser.fullscreenCatalogue {
                    List(Catalogue.allCases) { page in
                        Button(page.name, systemImage: page.symbol) {
                            catalogue.open(page)
                            catalogue.requestBrowse(in: controls.window)
                        }
                            .buttonStyle(.plain)
                    }
                    .listStyle(.sidebar)
                } else {
                    Sidebar(browser: browser, controls: controls, history: recent)
                }
            }
                .privacyCurtain(concealed)
                .velvetBackground(transparent: true)
                .navigationSplitViewColumnWidth(min: 212, ideal: 232, max: 285)
        } detail: {
            ZStack {
                libraryContent
                PlayerView(browser: browser, controls: controls)
                .background(.black, ignoresSafeAreaEdges: [])
                .overlay {
                    LoadingOverlay(browser: browser, session: session, controls: controls, history: recent)
                }
                .overlay {
                    if browser.canShowInfo && !controls.miniPlayer && !controls.showingInfo &&
                        session.retryMessage == nil && browser.sheet == nil {
                        CinemaOverlay(reading: session.reading, volumePercent: session.volumePercent,
                                      showFinishTime: showFinishTime && !controls.quietCinema, showPlaybackHUD: showPlaybackHUD && !controls.quietCinema)
                            .id(browser.requestedPath)
                        if !controls.quietCinema { QualityOverlay(reading: session.reading, history: session.history) }
                        if controls.cinemaMode && !controls.quietCinema {
                            CinemaPointerInfo(immersion: immersion, reading: session.reading, title: recent.privateViewing ? nil : session.title)
                        }
                    }
                    if controls.miniPlayer && browser.canShowInfo && session.retryMessage == nil &&
                        session.prompt == nil && browser.notice == nil && !(session.offline && !session.reading.playingVideo) {
                        MiniPlayerOverlay(controls: controls, reading: session.reading,
                                          history: session.history, transport: browser.transport,
                                          volumePercent: session.volumePercent, setVolume: browser.setVolume,
                                          seek: browser.seek, browser: browser, recent: recent, session: session,
                                          showEpisodes: { exitMini(for: .episodes) })
                            .id(browser.requestedPath)
                    }
                }
                .overlay {
                    if let failure = browser.failure {
                        ContentUnavailableView {
                            Label("Couldn’t load Netflix", systemImage: "network.slash")
                        } description: {
                            Text(failure)
                        } actions: {
                            Button("Try Again") { session.retry(browser) }
                            Button("Home") { browser.open(.home) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .velvetBackground()
                    }
                }
                .overlay(alignment: .top) {
                    if let message = session.retryMessage, browser.canShowInfo || browser.failedPlayer {
                        RetryNotice(message: message, retry: { session.recoverPlayer(browser) }, dismiss: session.dismissRetry,
                                    offerPlay: session.shouldOfferPlay)
                    } else if session.offline && !session.reading.playingVideo && browser.failure == nil {
                        Label("You’re offline", systemImage: "wifi.slash")
                            .padding(10).background(.regularMaterial, in: Capsule()).padding(12)
                    } else if let offer = session.nextOffer, browser.canShowInfo, browser.sheet == nil,
                              recent.profileKey == offer.profile, browser.requestedPath == offer.path {
                        QueueNotice(offer: offer, play: { choice in
                            session.playNext(offer, choice: choice, browser: browser, recent: recent, timer: timer)
                        }, watchCredits: { session.watchCredits(offer, browser: browser) }, cancel: session.cancelQueue)
                    } else if let prompt = session.prompt, browser.canShowInfo, browser.sheet == nil {
                        SkipNotice(prompt: prompt, cancel: session.cancelSkip)
                    } else if let notice = browser.notice, browser.library == nil, !controls.quietCinema {
                        Text(notice)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, 16).allowsHitTesting(false)
                    }
                }
                .modifier(LibraryPlayer(browser: browser, playing: session.reading.playingVideo,
                                        title: recent.privateViewing ? nil : session.title))
                .allowsHitTesting(browser.fullscreenCatalogue == nil && (browser.library == nil || browser.embeddedPlayer))
                .accessibilityHidden(browser.fullscreenCatalogue != nil)
                if let catalogue = browser.fullscreenCatalogue {
                    FullScreenBrowse(catalogue: catalogue, browser: browser, window: controls.window)
                        .id(ObjectIdentifier(catalogue))
                }
            }
                .overlay(alignment: .topTrailing) {
                    if recent.privateViewing && browser.library == nil {
                        Image(systemName: "eye.slash.fill").accessibilityLabel("Private Viewing")
                            .padding(9).background(.regularMaterial, in: Circle()).padding(14).allowsHitTesting(false)
                    }
                }
                .privacyCurtain(concealed && (recent.privacy.hideInactive || browser.library != nil ||
                    !browser.isPlayer || browser.fullscreenCatalogue != nil))
                .ignoresSafeArea(.container, edges: immersion.hidden || controls.miniPlayer ? .top : [])
                .navigationTitle(navigationName)
                .toolbar(immersion.hidden || controls.miniPlayer ? .hidden : .visible, for: .windowToolbar)
                .toolbar {
                    if browser.fullscreenCatalogue == nil { navigationToolbar }
                }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var cinema: some View {
        ZStack {
            // Give WebKit a turn on the main run loop to start navigation
            // before laying out the sidebar and toolbar. Keep the session,
            // window and lock observers attached throughout.
            if browser.hasStartedNavigation || launchTimedOut {
                splitView
            } else {
                Color.black
                    .overlay(alignment: .top) {
                        ProgressView(value: browser.progress).progressViewStyle(.linear)
                            .accessibilityLabel("Loading Netflix")
                    }
                    .task {
                        // Keep the controls available even if WebKit never calls back.
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                        launchTimedOut = true
                    }
            }
        }
        .frame(minWidth: controls.minimum.width, minHeight: controls.minimum.height)
        .background(WindowReader(attach: controls.attach))
        .overlay { CinemaTransitionCurtain(controls: controls) }
        .sheet(item: $browser.sheet, onDismiss: browser.didDismissSheet) { sheet in
            Group {
                switch sheet {
            case .welcome, .about: WelcomePanel(welcome: sheet == .welcome)
            case .title:
                if let request = browser.previewRequest {
                    TitleDetails(browser: browser, history: recent, request: request)
                }
            case .homeSettings: HomeSettings()
            case .sidebarSettings: SidebarSettings()
            case .whatsNew: WhatsNew()
            case .updates: UpdateSheet(updates: updates)
            case .quickAdd: QuickAddSheet(browser: browser, history: recent)
            case .link: LinkSheet(open: browser.load)
            case .shortcuts: ShortcutSheet()
            case .episodes: EpisodeNavigator(browser: browser, session: session, history: recent)
            case .palette: CommandPalette(browser: browser, controls: controls, history: recent, session: session)
            case .languages: LanguagePicker(browser: browser, history: recent, session: session)
            case .newCollection: CollectionEditor(browser: browser, history: recent)
            case .addQueue: QueueLink(history: recent)
            case .bookmark: AddBookmark(browser: browser, history: recent, session: session)
                }
            }.privacyCurtain(concealed).velvetBackground(transparent: true)
        }
    }

    private func exitMini(for sheet: AppSheet) {
        guard controls.miniPlayer else { return }
        miniSheet = sheet
        controls.toggleMiniPlayer()
    }

    private var canShowUpdate: Bool {
        updates.shouldNotify && checkAtLaunch && appActive && !browser.accessLocked &&
            browser.sheet == nil && !browser.isPlayer && !controls.miniPlayer && !controls.minimized
    }

    private var connectedCinema: some View {
        cinema
            .onAppear {
                if browser.sheet == nil {
                    browser.sheet = WhatsNew.introduction(welcomed: welcomed, seen: seenRelease)
                }
                browser.quickAdd.history = recent
                session.system.onPrivacyLock = { [weak history = recent] in history?.setPrivate(true) }
                session.start(browser: browser, controls: controls, timer: timer)
            }
            .onChange(of: canShowUpdate, initial: true) {
                if canShowUpdate { browser.sheet = .updates }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
                appActive = false
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                controls.applicationSwitched(playing: session.reading.playingVideo && browser.canShowInfo &&
                    !browser.loading && browser.sheet == nil && !recent.privateViewing && !recent.privacy.hideInactive && !session.system.isLocked &&
                    !browser.accessLocked && browser.fullscreenState == .notInFullscreen)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                appActive = true
            }
            .onChange(of: showMenuBar, initial: true) {
                menuBar.update(visible: showMenuBar, browser: browser, controls: controls, history: recent, session: session)
            }
            .onChange(of: recent.privateViewing) {
                browser.resetBrowsing()
                session.privateModeChanged(recent.privateViewing)
                browser.cataloguePlayback = nil
                browser.episodeRequest = nil
                browser.episodeSelection = nil
            }
            .onChange(of: recent.profileKey) {
                browser.resetFullscreenCatalogue()
                if let profile = recent.profileKey {
                    if let owner = browser.search.profileKey, owner != profile { browser.search.reset() }
                    browser.homeState.bind(profile)
                }
                session.replay.cancel()
                session.languages.resetCaptions()
                if recent.profileKey == nil { browser.episodeRequest = nil; browser.episodeSelection = nil }
            }
            .task(id: browser.episodeRequest?.id) {
                if let request = browser.episodeRequest {
                    await browser.resolveEpisode(request, history: recent, session: session)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willMiniaturizeNotification)) { note in
                guard pauseWhenMinimized, let window = note.object as? NSWindow, window === controls.window else { return }
                session.pause(browser)
            }
            .onChange(of: controls.minimized && pauseWhenMinimized) {
                if !controls.minimized || !pauseWhenMinimized { session.cancelPendingPause() }
            }
    }

    private var libraryAndWindow: some View {
        connectedCinema
            .onChange(of: controls.cinemaRequest) {
                DispatchQueue.main.async {
                    guard controls.canToggleCinema(in: browser) else { return }
                    immersion.toggleCinema(controls: controls)
                }
            }
            .onChange(of: controls.miniPlayer) {
                Task { @MainActor in
                    await Task.yield()
                    controls.applyFrame()
                    if let sheet = miniSheet, !controls.miniPlayer {
                        miniSheet = nil
                        // Wait for WebKit to lay out the full-size player before
                        // reading its responsive episode or language menus.
                        let path = browser.requestedPath
                        let document = browser.document
                        _ = try? await browser.webView.callAsyncJavaScript("""
                            await new Promise(resolve => {
                                requestAnimationFrame(() => requestAnimationFrame(() => resolve()));
                                setTimeout(resolve, 350);
                            });
                            """, arguments: [:], in: nil, contentWorld: .defaultClient)
                        guard browser.requestedPath == path, browser.document == document,
                              browser.canShowInfo, !browser.loading, browser.sheet == nil,
                              !controls.miniPlayer else { return }
                        browser.sheet = sheet
                    }
                }
            }
            .onChange(of: recent.libraryRevision) {
                if [.bookmark, .newCollection, .addQueue, .languages].contains(browser.sheet) { browser.sheet = nil }
                if case .collection(let id) = browser.library, !recent.personal.collections.contains(where: { $0.id == id }) {
                    browser.showLibrary(.favourites)
                }
            }
            .onChange(of: browser.library != nil) { _, visible in
                if visible {
                    controls.cancelModeSwitch()
                    if controls.cinemaMode { immersion.leavePlayer() }
                    beforeLibrary = controls.columns
                    controls.columns = .all
                } else if let previous = beforeLibrary {
                    beforeLibrary = nil
                    if browser.isPlayer { controls.columns = previous }
                }
            }
            .onChange(of: session.reading.state) {
                if session.reading.state == "Ended" { immersion.playbackEnded() }
            }
            .onChange(of: sidebarVisible, initial: true) {
                controls.sidebarChanged(whileWatching: browser.isPlayer)
                browser.updateCatalogue(sidebarVisible: sidebarVisible)
            }
            .onChange(of: browser.url) {
                browser.updateCatalogue(sidebarVisible: sidebarVisible)
            }
    }

    private var canStartFullScreen: Bool {
        autoFullScreen && browser.canShowInfo && !controls.fullScreen &&
            !controls.miniPlayer && !controls.minimized && browser.sheet == nil
    }

    var body: some View {
        libraryAndWindow
            .task(id: monitor) { [monitor] in
                await session.monitor(monitor, browser: browser, controls: controls, recent: recent, timer: timer)
            }
            .task(id: page) { [page] in
                await recent.identify(page, in: browser) {
                    !session.system.isLocked && !controls.minimized && (browser.sheet == nil || browser.sheet == .welcome || browser.sheet == .whatsNew) && browser.library == nil
                }
            }
            .onChange(of: hideDelay, initial: true) {
                immersion.setActive(hideDelay != nil, window: controls.window, seconds: hideDelay, controls: controls)
            }
            .onChange(of: session.reading.playingVideo, initial: true) {
                DispatchQueue.main.async {
                    if session.reading.playingVideo && browser.isPlayer && !browser.accessLocked {
                        immersion.playbackStarted(controls: controls, autoFullScreen: canStartFullScreen)
                    }
                }
            }
            .onDisappear {
                controls.cancelModeSwitch()
                immersion.leavePlayer()
                immersion.stop()
                recent.save()
                menuBar.remove()
                session.system.onPrivacyLock = nil
                session.system.stop()
                timer.onExpire = nil
                timer.cancel()
                timer.observe(path: nil)
                session.clear()
                controls.saveFrame()
            }
            .onChange(of: browser.isPlayer) { _, active in
                if !active { immersion.leavePlayer() }
                withAnimation(reduceMotion ? nil : .default) {
                    controls.playerChanged(active: active, hideSidebar: autoHideSidebar)
                }
            }
            .onChange(of: controls.floating) { _, onTop in
                controls.window?.level = onTop || controls.miniPlayer ? .floating : .normal
            }
            .onChange(of: browser.canShowInfo ? browser.url : nil) {
                controls.showingInfo = false
            }
    }

    @ToolbarContentBuilder
    private var navigationToolbar: some ToolbarContent {
        if !controls.miniPlayer {
            ToolbarItemGroup(placement: .navigation) {
                Button("Back", systemImage: "chevron.left", action: browser.back)
                    .disabled(!browser.canGoBack && !browser.hasReturnSection && browser.library == nil).help("Back (⌘[)")
                Button("Forward", systemImage: "chevron.right", action: browser.forward)
                    .disabled(!browser.canGoForward || browser.library != nil).help("Forward (⌘])")
            }
        }

        if browser.canShowInfo && !controls.miniPlayer {
            ToolbarItem {
                QualityButton(reading: session.reading, history: session.history,
                              showQuality: showQuality && !controls.miniPlayer, showingInfo: $controls.showingInfo)
            }
        }

        if !controls.miniPlayer {
            ToolbarItemGroup {
                if !sidebarVisible && browser.isPlayer {
                    Button("Home", systemImage: "house") { browser.showLibrary(.home) }.help("Home (⌘0)")
                    Button("Search", systemImage: "magnifyingglass", action: browser.showSearch)
                        .help("Search Netflix (⌘F)")
                }
                if browser.library == nil && !browser.isPlayer {
                    Button("Add to Up Next", systemImage: "text.badge.plus") { browser.sheet = .quickAdd }
                        .help("Add visible Netflix watch links to Up Next").disabled(browser.loading)
                }
                if browser.library == nil {
                    Button("Reload", systemImage: "arrow.clockwise", action: browser.reload)
                        .help("Reload (⌘R)")
                } else {
                    Button(browser.embeddedPlayer ? "Return to Player" : "Return to Netflix", systemImage: browser.embeddedPlayer ? "pip.exit" : "xmark.circle", action: browser.closeLibrary)
                        .help(browser.embeddedPlayer ? "Return to Player" : "Return to Netflix")
                }
                if browser.canShowInfo {
                    let seconds = SmartReplay.interval(replayInterval, title: session.title, profileKey: recent.profileKey)
                    Button("Smart Replay", systemImage: "gobackward") {
                        session.startReplay(browser: browser, history: recent)
                    }.help("Replay \(seconds) seconds with subtitles (\(shortcuts.label(.replay)))").disabled(browser.loading)
                    Button("Episodes", systemImage: "rectangle.stack") { browser.sheet = .episodes }
                        .help("Episodes (⌘E)").disabled(browser.loading)
                    Button("Add Bookmark", systemImage: "bookmark") { browser.sheet = .bookmark }
                        .help("Add Bookmark (⌘B)").disabled(browser.loading)
                    if let path = browser.requestedPath, let name = session.title, recent.recognized {
                        Menu("Save Title", systemImage: "plus.circle") {
                            LibraryActions(history: recent, item: SavedTitle(path: path, name: String(name.prefix(180)),
                                artwork: recent.titles.first { $0.id == path }?.artwork))
                            Divider()
                            Button("Show Up Next") { browser.showLibrary(.queue) }
                        }.help("Save Title")
                    }
                    miniPlayerButton
                }
                Toggle("Keep on Top", systemImage: controls.floating ? "pin.fill" : "pin", isOn: $controls.floating)
                    .help(controls.floating ? "Return to normal window level" : "Keep on top (⇧⌘T)")
            }
        }
    }

    private var miniPlayerButton: some View {
        let label = controls.miniPlayer ? "Exit Mini Player" : "Enter Mini Player"
        return Button(label, systemImage: controls.miniPlayer ? "pip.exit" : "pip.enter",
                      action: controls.toggleMiniPlayer)
            .help("\(label) (\(shortcuts.label(.mini)))")
            .disabled(controls.minimized || browser.sheet != nil)
    }
}

extension View {
    func privacyCurtain(_ concealed: Bool) -> some View {
        self.opacity(concealed ? 0 : 1)
            .accessibilityHidden(concealed)
            .allowsHitTesting(!concealed)
            .overlay {
                if concealed {
                    Label("Private Viewing", systemImage: "eye.slash.fill")
                        .font(.headline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).velvetBackground()
                }
            }
    }
}
