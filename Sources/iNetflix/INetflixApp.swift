import SwiftUI
import WebKit
import Playback

@main
struct INetflixApp: App {
    @StateObject private var browser = Browser()
    @StateObject private var controls = WindowControls()
    @AppStorage("appearance") private var appearance = Appearance.dark

    var body: some Scene {
        Window("iNetflix", id: "player") {
            CinemaWindow(browser: browser, controls: controls)
                .preferredColorScheme(appearance.colorScheme)
                .tint(.red)
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            NavigationCommands(browser: browser, controls: controls)
        }
        Settings {
            Preferences()
                .preferredColorScheme(appearance.colorScheme)
                .tint(.red)
        }
    }
}

private struct CinemaWindow: View {
    @ObservedObject var browser: Browser
    @ObservedObject var controls: WindowControls
    @AppStorage("autoHideSidebar") private var autoHideSidebar = true
    @AppStorage("showQuality") private var showQuality = true
    @AppStorage("immersivePlayback") private var immersivePlayback = true
    @AppStorage("immersiveDelay") private var immersiveDelay = 2.5
    @AppStorage("pauseWhenMinimized") private var pauseWhenMinimized = true
    @AppStorage("nowPlaying") private var nowPlaying = true
    @StateObject private var session = PlaybackSession()
    @StateObject private var immersion = ImmersivePlayback()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sidebarVisible: Bool { controls.columns != .detailOnly }
    private var hideDelay: Double? {
        guard immersivePlayback, browser.canShowInfo, !browser.loading, !sidebarVisible,
              !controls.showingInfo, !controls.minimized, session.reading.playingVideo,
              !session.offerRetry else { return nil }
        return immersiveDelay
    }

    private var monitor: PlaybackSession.Monitor {
        .init(path: browser.isPlayer && browser.failure == nil ? browser.url?.path : nil,
              document: browser.document, details: showQuality || controls.showingInfo,
              nowPlaying: nowPlaying)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $controls.columns) {
            Sidebar(browser: browser, controls: controls)
                .navigationSplitViewColumnWidth(min: 212, ideal: 232, max: 285)
        } detail: {
            PlayerView(browser: browser, controls: controls)
                .background(.black, ignoresSafeAreaEdges: [])
                .overlay {
                    if let failure = browser.failure {
                        ContentUnavailableView {
                            Label("Couldn’t load Netflix", systemImage: "network.slash")
                        } description: {
                            Text(failure)
                        } actions: {
                            Button("Try Again", action: browser.reload)
                            Button("Home") { browser.open(.home) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                    }
                }
                .overlay(alignment: .top) {
                    if session.offerRetry && browser.canShowInfo {
                        RetryNotice(waitingForStart: session.reading.state == "Paused", retry: {
                            session.dismissRetry()
                            browser.reload()
                        }, dismiss: session.dismissRetry)
                    } else if browser.loading {
                        ProgressView(value: browser.progress)
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                            .accessibilityLabel("Loading Netflix")
                            .allowsHitTesting(false)
                    }
                }
                .ignoresSafeArea(.container, edges: immersion.hidden ? .top : [])
                .navigationTitle(browser.isPlayer ? (session.title ?? browser.title) : browser.title)
                .toolbar(immersion.hidden ? .hidden : .visible, for: .windowToolbar)
                .toolbar { navigationToolbar }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: controls.minimum.width, minHeight: controls.minimum.height)
        .background(WindowReader(attach: controls.attach))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willMiniaturizeNotification)) { note in
            guard pauseWhenMinimized, let window = note.object as? NSWindow, window === controls.window else { return }
            session.minimizing(browser)
        }
        .onChange(of: controls.minimized && pauseWhenMinimized) {
            if !controls.minimized || !pauseWhenMinimized { session.cancelPendingPause() }
        }
        .onChange(of: controls.miniPlayer) {
            Task { @MainActor in
                await Task.yield()
                controls.applyFrame()
            }
        }
        .onChange(of: sidebarVisible, initial: true) {
            controls.sidebarChanged(whileWatching: browser.isPlayer)
            browser.updateCatalogue(sidebarVisible: sidebarVisible)
        }
        .onChange(of: browser.url) {
            browser.updateCatalogue(sidebarVisible: sidebarVisible)
        }
        .task(id: monitor) { [monitor] in
            await session.monitor(monitor, browser: browser, controls: controls)
        }
        .onChange(of: hideDelay, initial: true) {
            immersion.setActive(hideDelay != nil, window: controls.window, seconds: hideDelay)
        }
        .onDisappear {
            immersion.stop()
            session.clear()
            controls.saveFrame()
        }
        .onChange(of: browser.isPlayer) { _, active in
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
        if controls.miniPlayer {
            ToolbarItem(placement: .navigation) { miniPlayerButton }
            ToolbarItem {
                let paused = !session.reading.playingVideo && session.reading.state != "Buffering"
                Button(paused ? "Play" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                    browser.transport(.toggle)
                }
                .help("Play or pause")
                .disabled(session.reading.state == nil || session.reading.state == "Ended")
            }
        } else {
            ToolbarItemGroup(placement: .navigation) {
                Button("Back", systemImage: "chevron.left", action: browser.back)
                    .disabled(!browser.canGoBack).help("Back (⌘[)")
                Button("Forward", systemImage: "chevron.right", action: browser.forward)
                    .disabled(!browser.canGoForward).help("Forward (⌘])")
            }
        }

        if browser.canShowInfo {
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
                Button("Reload", systemImage: "arrow.clockwise", action: browser.reload)
                    .help("Reload (⌘R)")
                if browser.canShowInfo { miniPlayerButton }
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
