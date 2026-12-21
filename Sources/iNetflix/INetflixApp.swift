import SwiftUI
import WebKit
import Playback

@main
struct INetflixApp: App {
    @NSApplicationDelegateAdaptor(AppActions.self) private var actions
    @StateObject private var timer = SleepTimer()
    @StateObject private var browser = Browser()
    @StateObject private var controls = WindowControls()
    @AppStorage("appearance") private var appearance = Appearance.dark

    var body: some Scene {
        Window("iNetflix", id: "player") {
            CinemaWindow(browser: browser, controls: controls, timer: timer, recent: actions.history, session: actions.session)
                .onAppear {
                    actions.browser = browser
                    actions.controls = controls
                }
                .preferredColorScheme(appearance.colorScheme)
                .tint(.red)
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            NavigationCommands(browser: browser, controls: controls, timer: timer,
                               history: actions.history, session: actions.session)
        }
        Settings {
            Preferences(history: actions.history, browser: browser)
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
              document: browser.document, failed: browser.failedPlayer, details: showQuality || showQualityOverlay || cinemaPointerInfo || controls.showingInfo || controls.miniPlayer,
              nowPlaying: nowPlaying, remember: rememberTitles)
    }

    private var page: WatchHistory.Page {
        .init(url: browser.url, document: browser.document, loading: browser.loading, enabled: rememberTitles)
    }

    private var cinema: some View {
        NavigationSplitView(columnVisibility: $controls.columns) {
            Sidebar(browser: browser, controls: controls, history: recent)
                .navigationSplitViewColumnWidth(min: 212, ideal: 232, max: 285)
        } detail: {
            PlayerView(browser: browser, controls: controls)
                .background(.black, ignoresSafeAreaEdges: [])
                .overlay {
                    LoadingOverlay(browser: browser, session: session, controls: controls, history: recent)
                }
                .overlay {
                    if browser.canShowInfo && !controls.miniPlayer && !controls.showingInfo &&
                        session.retryMessage == nil && browser.sheet == nil {
                        CinemaOverlay(reading: session.reading, volumePercent: session.volumePercent,
                                      showFinishTime: showFinishTime, showPlaybackHUD: showPlaybackHUD)
                            .id(browser.requestedPath)
                        QualityOverlay(reading: session.reading, history: session.history)
                        CinemaPointerInfo(immersion: immersion, reading: session.reading, title: session.title)
                    }
                    if controls.miniPlayer && browser.canShowInfo && session.retryMessage == nil &&
                        session.prompt == nil && browser.notice == nil && !(session.offline && !session.reading.playingVideo) {
                        MiniPlayerOverlay(controls: controls, reading: session.reading,
                                          history: session.history, transport: browser.transport,
                                          volumePercent: session.volumePercent, setVolume: browser.setVolume,
                                          seek: browser.seek, showLanguages: { exitMini(for: .languages) },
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
                        .background(.background)
                    }
                }
                .overlay(alignment: .top) {
                    if let message = session.retryMessage, browser.canShowInfo || browser.failedPlayer {
                        RetryNotice(message: message, retry: { session.retry(browser) }, dismiss: session.dismissRetry)
                    } else if session.offline && !session.reading.playingVideo && browser.failure == nil {
                        Label("You’re offline", systemImage: "wifi.slash")
                            .padding(10).background(.regularMaterial, in: Capsule()).padding(12)
                    } else if let offer = session.nextOffer, browser.canShowInfo, browser.sheet == nil,
                              recent.profileKey == offer.profile, browser.requestedPath == offer.path {
                        QueueNotice(offer: offer, play: {
                            session.playNext(offer, browser: browser, recent: recent, timer: timer)
                        }, cancel: session.cancelQueue)
                    } else if let prompt = session.prompt, browser.canShowInfo, browser.sheet == nil {
                        SkipNotice(prompt: prompt, cancel: session.cancelSkip)
                    } else if let notice = browser.notice, browser.isPlayer {
                        Text(notice)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, 16).allowsHitTesting(false)
                    }
                }
                .allowsHitTesting(browser.library == nil)
                .accessibilityHidden(browser.library != nil)
                .overlay {
                    if let section = browser.library {
                        Library(browser: browser, history: recent, section: section).id(section).id(recent.libraryRevision)
                    }
                }
                .ignoresSafeArea(.container, edges: immersion.hidden || controls.miniPlayer ? .top : [])
                .navigationTitle(browser.library == nil ? (session.title ?? browser.title) : "Library")
                .toolbar(immersion.hidden || controls.miniPlayer ? .hidden : .visible, for: .windowToolbar)
                .toolbar { navigationToolbar }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: controls.minimum.width, minHeight: controls.minimum.height)
        .background(WindowReader(attach: controls.attach))
        .sheet(item: $browser.sheet, onDismiss: browser.didDismissSheet) { sheet in
            switch sheet {
            case .link: LinkSheet(open: browser.load)
            case .shortcuts: ShortcutSheet()
            case .episodes: EpisodeNavigator(browser: browser, session: session)
            case .palette: CommandPalette(browser: browser, controls: controls, history: recent, session: session)
            case .languages: LanguagePicker(browser: browser, history: recent, session: session)
            case .newCollection: CollectionEditor(browser: browser, history: recent)
            case .addQueue: QueueLink(history: recent)
            case .bookmark: AddBookmark(browser: browser, history: recent, session: session)
            }
        }
    }

    private func exitMini(for sheet: AppSheet) {
        guard controls.miniPlayer else { return }
        miniSheet = sheet
        controls.toggleMiniPlayer()
    }

    var body: some View {
        cinema
            .onAppear {
                session.start(browser: browser, controls: controls, timer: timer)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willMiniaturizeNotification)) { note in
                guard pauseWhenMinimized, let window = note.object as? NSWindow, window === controls.window else { return }
                session.pause(browser)
            }
            .onChange(of: controls.minimized && pauseWhenMinimized) {
                if !controls.minimized || !pauseWhenMinimized { session.cancelPendingPause() }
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
            .task(id: monitor) { [monitor] in
                await session.monitor(monitor, browser: browser, controls: controls, recent: recent, timer: timer)
            }
            .task(id: page) { [page] in
                await recent.identify(page, in: browser) {
                    !session.system.isLocked && !controls.minimized && browser.sheet == nil && browser.library == nil
                }
            }
            .onChange(of: hideDelay, initial: true) {
                immersion.setActive(hideDelay != nil, window: controls.window, seconds: hideDelay)
            }
            .onChange(of: session.reading.playingVideo, initial: true) {
                if session.reading.playingVideo && browser.isPlayer {
                    let allowed = autoFullScreen && browser.canShowInfo && !controls.fullScreen &&
                        !controls.miniPlayer && !controls.minimized && browser.sheet == nil
                    immersion.playbackStarted(controls: controls, autoFullScreen: allowed)
                }
            }
            .onDisappear {
                immersion.leavePlayer()
                immersion.stop()
                recent.save()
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
                    .disabled(!browser.canGoBack && browser.library == nil).help("Back (⌘[)")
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
                    Button("Home", systemImage: "house") { browser.open(.home) }.help("Home (⌘1)")
                    Button("Search Netflix", systemImage: "magnifyingglass", action: controls.focusSearch)
                        .help("Search Netflix (⌘F)")
                }
                if browser.library == nil {
                    Button("Reload", systemImage: "arrow.clockwise", action: browser.reload)
                        .help("Reload (⌘R)")
                } else {
                    Button("Return to Netflix", systemImage: "xmark.circle", action: browser.closeLibrary)
                        .help("Return to Netflix")
                }
                if browser.canShowInfo {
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
                Button("Toggle Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                    controls.window?.toggleFullScreen(nil)
                }
                .help("Toggle full screen")
            }
        }
    }

    private var miniPlayerButton: some View {
        let label = controls.miniPlayer ? "Exit Mini Player" : "Enter Mini Player"
        return Button(label, systemImage: controls.miniPlayer ? "pip.exit" : "pip.enter",
                      action: controls.toggleMiniPlayer)
            .help("\(label) (⇧⌘M)")
            .disabled(controls.fullScreen)
    }
}
