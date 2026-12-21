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
    @State private var reading = Reading()
    @StateObject private var immersion = ImmersivePlayback()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sidebarVisible: Bool { controls.columns != .detailOnly }
    private var canImmerse: Bool {
        immersivePlayback && browser.canShowInfo && !browser.loading && !sidebarVisible
            && !controls.showingInfo && reading.playingVideo
    }

    private struct Monitor: Equatable {
        let url: URL?
        let details: Bool
    }

    private var monitor: Monitor {
        let details = showQuality || controls.showingInfo
        let needed = details || (immersivePlayback && !sidebarVisible)
        return Monitor(url: browser.canShowInfo && needed ? browser.url : nil, details: details)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $controls.columns) {
            Sidebar(browser: browser, controls: controls)
                .navigationSplitViewColumnWidth(min: 212, ideal: 232, max: 285)
        } detail: {
            PlayerView(browser: browser, search: controls.focusSearch)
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
                    if browser.loading {
                        ProgressView(value: browser.progress)
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                            .accessibilityLabel("Loading Netflix")
                            .allowsHitTesting(false)
                    }
                }
                .ignoresSafeArea(.container, edges: immersion.hidden ? .top : [])
                .navigationTitle(immersion.hidden ? "" : browser.title)
                .toolbar(immersion.hidden ? .hidden : .visible, for: .windowToolbar)
                .toolbar { navigationToolbar }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 760, minHeight: 450)
        .onChange(of: sidebarVisible, initial: true) {
            browser.updateCatalogue(sidebarVisible: sidebarVisible)
        }
        .onChange(of: browser.url) {
            browser.updateCatalogue(sidebarVisible: sidebarVisible)
        }
        .task(id: monitor) { [monitor] in
            reading = Reading()
            guard monitor.url != nil else { return }
            let script = PlayerReadout.script(includeDiagnostics: monitor.details)
            while !Task.isCancelled {
                let info = try? await browser.webView.evaluateJavaScript(
                    script, in: nil, contentWorld: .defaultClient) as? [String: String]
                guard !Task.isCancelled else { return }
                let update = Reading(info ?? [:])
                if update != reading { reading = update }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: canImmerse, initial: true) {
            immersion.setActive(canImmerse, window: browser.webView.window)
        }
        .onDisappear { immersion.stop() }
        .onChange(of: browser.isPlayer) { _, active in
            withAnimation(reduceMotion ? nil : .default) {
                controls.playerChanged(active: active, hideSidebar: autoHideSidebar)
            }
        }
        .onChange(of: controls.floating) { _, onTop in
            browser.webView.window?.level = onTop ? .floating : .normal
        }
        .onChange(of: browser.canShowInfo ? browser.url : nil) {
            controls.showingInfo = false
        }
    }

    @ToolbarContentBuilder
    private var navigationToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left", action: browser.back)
                .disabled(!browser.canGoBack).help("Back (⌘[)")
            Button("Forward", systemImage: "chevron.right", action: browser.forward)
                .disabled(!browser.canGoForward).help("Forward (⌘])")
        }

        if browser.canShowInfo, let url = browser.url {
            ToolbarItem {
                QualityButton(reading: reading, showQuality: showQuality,
                              showingInfo: $controls.showingInfo)
                    .id(url)
            }
        }

        ToolbarItemGroup {
            if !sidebarVisible && browser.isPlayer {
                Button("Home", systemImage: "house") { browser.open(.home) }.help("Home (⌘1)")
                Button("Search Netflix", systemImage: "magnifyingglass", action: controls.focusSearch)
                    .help("Search Netflix (⌘F)")
            }
            Button("Reload", systemImage: "arrow.clockwise", action: browser.reload)
                .help("Reload (⌘R)")
            Toggle("Keep on Top", systemImage: controls.floating ? "pin.fill" : "pin", isOn: $controls.floating)
                .help(controls.floating ? "Return to normal window level" : "Keep on top (⇧⌘T)")
            Button("Toggle Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                browser.webView.window?.toggleFullScreen(nil)
            }
            .help("Toggle full screen")
        }
    }
}
