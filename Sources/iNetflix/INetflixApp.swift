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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView(columnVisibility: $controls.columns) {
            Sidebar(browser: browser, controls: controls)
                .navigationSplitViewColumnWidth(min: 198, ideal: 218, max: 285)
        } detail: {
            PlayerView(browser: browser, search: controls.focusSearch)
                .background(.black)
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
                .navigationTitle(browser.title)
                .toolbar { navigationToolbar }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 760, minHeight: 450)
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
                QualityButton(webView: browser.webView, showQuality: showQuality,
                              showingInfo: $controls.showingInfo)
                    .id(url)
            }
        }

        ToolbarItemGroup {
            if controls.columns == .detailOnly {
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
