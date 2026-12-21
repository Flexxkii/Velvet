import SwiftUI

enum Appearance: String, CaseIterable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

struct Preferences: View {
    @ObservedObject var history: WatchHistory
    let browser: Browser
    @AppStorage("appearance") private var appearance = Appearance.dark
    @AppStorage("resumeAtLaunch") private var resumeAtLaunch = false
    @AppStorage("rememberTitles") private var rememberTitles = true
    @AppStorage("autoHideSidebar") private var autoHideSidebar = true
    @AppStorage("immersivePlayback") private var immersivePlayback = true
    @AppStorage("immersiveDelay") private var immersiveDelay = 2.5
    @AppStorage("pauseWhenMinimized") private var pauseWhenMinimized = true
    @AppStorage("pauseWhenLocked") private var pauseWhenLocked = true
    @AppStorage("pauseWhenHeadphonesDisconnect") private var pauseHeadphones = false
    @AppStorage("preventDisplaySleep") private var preventSleep = true
    @AppStorage("nowPlaying") private var nowPlaying = true
    @AppStorage("showQuality") private var showQuality = true
    @AppStorage("autoRetry") private var autoRetry = false
    @AppStorage("retryLimit") private var retryLimit = 1
    @AppStorage("quitAfterSleepTimer") private var quitAfterTimer = false
    @AppStorage("miniPlayerSize") private var miniSize = MiniPlayerSize.medium
    @AppStorage("miniPlayerCorner") private var miniCorner = MiniPlayerCorner.bottomRight
    @AppStorage("miniPlayerSnap") private var miniSnap = true
    @AppStorage("autoFullScreen") private var autoFullScreen = false
    @AppStorage("showFinishTime") private var showFinishTime = false
    @AppStorage("showPlaybackHUD") private var showPlaybackHUD = true
    @AppStorage("skipIntros") private var skipIntros = false
    @AppStorage("skipRecaps") private var skipRecaps = false
    @AppStorage("advanceEpisodes") private var advanceEpisodes = false
    @State private var confirmClear = false

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            playback.tabItem { Label("Playback", systemImage: "play.circle") }
            watching.tabItem { Label("Watching", systemImage: "captions.bubble") }
            mini.tabItem { Label("Mini Player", systemImage: "pip") }
            interface.tabItem { Label("Interface", systemImage: "sidebar.left") }
            advanced.tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .formStyle(.grouped)
        .frame(width: 570, height: 482)
    }

    private var general: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented)
            }
            Section {
                Toggle("Resume the last title on launch", isOn: $resumeAtLaunch)
                    .disabled(!rememberTitles)
                Toggle("Pause when minimized", isOn: $pauseWhenMinimized)
            } header: { Text("Window") } footer: {
                Text("Resume uses Continue Watching once Netflix shows the matching profile.")
            }
            Section {
                Toggle("Show in Now Playing", isOn: $nowPlaying)
            } footer: {
                Text("Share the current title and playback progress with macOS for media keys and Control Center.")
            }
        }
    }

    private var playback: some View {
        Form {
            Section {
                Toggle("Automatically retry interrupted playback", isOn: $autoRetry)
                Picker("Retry limit per title", selection: $retryLimit) {
                    ForEach(1...3, id: \.self) { Text(String($0)).tag($0) }
                }
                .disabled(!autoRetry)
            } header: { Text("Recovery") } footer: {
                Text("Retry stalled video after a countdown and resume interrupted playback after waking or reconnecting.")
            }
            Section("While watching") {
                Toggle("Pause when the Mac locks", isOn: $pauseWhenLocked)
                Toggle("Pause when headphones disconnect", isOn: $pauseHeadphones)
                Toggle("Keep the display awake", isOn: $preventSleep)
            }
            Section {
                Toggle("Quit when the sleep timer ends", isOn: $quitAfterTimer)
            } footer: {
                Text("Set a duration or choose the end of the episode in Playback → Sleep Timer.")
            }
        }
    }

    private var watching: some View {
        Form {
            LanguagePreferences(profileKey: history.profileKey)
            Section {
                Toggle("Skip intros", isOn: $skipIntros)
                Toggle("Skip recaps", isOn: $skipRecaps)
                Toggle("Start the next episode", isOn: $advanceEpisodes)
            } header: { Text("Automatic playback") } footer: {
                Text("When Netflix offers a matching button, you have three seconds to cancel. Netflix’s own autoplay setting still applies.")
            }
        }
    }

    private var mini: some View {
        Form {
            Section {
                Picker("Size", selection: $miniSize) {
                    ForEach(MiniPlayerSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Corner", selection: $miniCorner) {
                    ForEach(MiniPlayerCorner.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Snap near screen corners", isOn: $miniSnap)
            } header: { Text("Floating window") } footer: {
                Text("The player keeps the video’s aspect ratio and remembers your last size and position.")
            }
            Section("Controls") {
                LabeledContent("Enter or exit Mini Player", value: "⇧⌘M")
                Text("Move the pointer over the video to play, pause, skip 10 seconds or choose a window size.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var interface: some View {
        Form {
            Section("Navigation") {
                Toggle("Hide the sidebar when a title starts", isOn: $autoHideSidebar)
                Toggle("Show video quality in the toolbar", isOn: $showQuality)
            }
            Section {
                Toggle("Enter full screen when playback starts", isOn: $autoFullScreen)
                Toggle("Show estimated finish time", isOn: $showFinishTime)
                Toggle("Show volume and seek feedback", isOn: $showPlaybackHUD)
                Toggle("Immersive playback", isOn: $immersivePlayback)
                Picker("Hide controls after", selection: $immersiveDelay) {
                    ForEach([1.0, 2.5, 4.0, 6.0, 10.0], id: \.self) { seconds in
                        Text(seconds == 1 ? "1 second" : "\(seconds.formatted()) seconds").tag(seconds)
                    }
                }
                .disabled(!immersivePlayback)
            } header: { Text("Window controls") } footer: {
                Text("With the sidebar closed, move the pointer to the top edge or pause to reveal controls.")
            }
            LabeledContent("Show keyboard shortcuts", value: "⌘/")
        }
    }

    private var advanced: some View {
        Form {
            Section {
                Toggle("Remember local watch history", isOn: $rememberTitles)
                    .onChange(of: rememberTitles) {
                        if !rememberTitles { resumeAtLaunch = false; history.clear() }
                    }
                Button("Clear Local History…") { confirmClear = true }
                    .confirmationDialog("Clear watch history for all profiles on this Mac?", isPresented: $confirmClear) {
                        Button("Clear Local History", role: .destructive) {
                            history.clear(whileWatching: browser.isPlayer ? browser.url?.path : nil)
                        }
                    } message: { Text("Your Netflix account history will stay unchanged.") }
            } header: { Text("Continue Watching") } footer: {
                Text("Keep up to 20 titles per recognized profile on this Mac. Turning this off clears automatic history. Saved bookmarks stay in your library. Signing out clears history, bookmarks and language choices for all profiles.")
            }
            Section("Diagnostics") {
                LabeledContent("Playback Information", value: "⌘I")
                LabeledContent("Netflix diagnostics", value: "⌃⌥⇧D")
                Text("Open Netflix diagnostics during playback for codec and bitrate details. Export measurements from Playback Information.")
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Reload Netflix", value: "⌘R")
        }
    }
}
