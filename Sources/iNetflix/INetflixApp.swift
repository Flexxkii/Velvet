import SwiftUI
import Playback

@main
struct INetflixApp: App {
    @StateObject private var browser = Browser()
    @State private var showStats = true

    var body: some Scene {
        Window("iNetflix", id: "player") {
            PlayerView(browser: browser)
                .overlay {
                    if let failure = browser.failure {
                        ContentUnavailableView {
                            Label("Couldn’t load Netflix", systemImage: "network.slash")
                        } description: {
                            Text(failure)
                        } actions: {
                            Button("Try Again", action: browser.reload)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                    }
                }
                .overlay(alignment: .top) {
                    if browser.loading { ProgressView().controlSize(.small).padding() }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if showStats, browser.failure == nil, NetflixURL.isPlayer(browser.url) {
                        PlaybackBar(browser: browser).id(browser.url)
                    }
                }
                .frame(minWidth: 760, minHeight: 480)
                .navigationSubtitle(browser.url?.host ?? "")
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button("Back", systemImage: "chevron.left") { browser.webView.goBack() }
                            .disabled(!browser.canGoBack).help("Back")
                        Button("Forward", systemImage: "chevron.right") { browser.webView.goForward() }
                            .disabled(!browser.canGoForward).help("Forward")
                    }
                    ToolbarItemGroup {
                        Button("Home", systemImage: "house") { browser.load(Browser.home) }
                            .help("Netflix home")
                        Button("Reload", systemImage: "arrow.clockwise", action: browser.reload)
                            .keyboardShortcut("r").help("Reload")
                        Button { browser.load(Browser.episode) } label: {
                            Label("Our Planet II", systemImage: "play.fill").labelStyle(.titleAndIcon)
                        }
                        .keyboardShortcut("1").help("Play Our Planet II, episode 1")
                        Toggle("Playback Stats", systemImage: "chart.bar", isOn: $showStats)
                            .help("Show playback stats during a title")
                    }
                }
        }
        .defaultSize(width: 1180, height: 740)
        .commands {
            CommandMenu("Playback") {
                Button("Netflix Home") { browser.load(Browser.home) }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Play Our Planet II") { browser.load(Browser.episode) }
                Divider()
                Toggle("Show Playback Stats", isOn: $showStats).keyboardShortcut("i")
            }
        }
    }
}
