import SwiftUI

enum SettingsRemoval: Equatable {
    case history(disable: Bool), searches(disable: Bool)

    var title: String {
        switch self {
        case .history(true): "Turn off watch history for all profiles?"
        case .history(false): "Clear watch history for all profiles?"
        case .searches(true): "Turn off recent searches for all profiles?"
        case .searches(false): "Clear recent searches for all profiles?"
        }
    }

    var message: String {
        switch self {
        case .history:
            "This deletes watch history and all library backups, including their recovery copies, for every profile on this Mac. Saved bookmarks, queues, favourites, collections and your Netflix account stay unchanged."
        case .searches:
            "This deletes recent searches and their recovery copies for every profile on this Mac. Your Netflix account stays unchanged."
        }
    }

    var action: String {
        switch self {
        case .history(true), .searches(true): "Turn Off and Clear"
        case .history(false): "Clear History and Backups"
        case .searches(false): "Clear Recent Searches"
        }
    }

    // Keep the stored switch on until the person confirms the deletion.
    func confirmingDisable(_ stored: Binding<Bool>, pending: Binding<Self?>) -> Binding<Bool> {
        Binding(get: { stored.wrappedValue }, set: { enabled in
            if enabled { stored.wrappedValue = true }
            else { pending.wrappedValue = self }
        })
    }

    @MainActor
    func confirm(_ history: WatchHistory, whileWatching path: String?, rememberTitles: Binding<Bool>,
                 resumeAtLaunch: Binding<Bool>, rememberSearches: Binding<Bool>) {
        switch self {
        case .history(let disable):
            if disable {
                rememberTitles.wrappedValue = false
                resumeAtLaunch.wrappedValue = false
            }
            history.clear(whileWatching: path)
        case .searches(let disable):
            if disable { rememberSearches.wrappedValue = false }
            history.clearSearches()
        }
    }
}

struct Preferences: View {
    @ObservedObject var history: WatchHistory
    let browser: Browser
    @ObservedObject var lock: AppLock
    @AppStorage(PlaybackShortcuts.key) private var shortcuts = PlaybackShortcuts()
    @AppStorage(SoftwareUpdate.preference) private var checkAtLaunch = true
    @AppStorage("appearance") private var appearance = Appearance.dark
    @AppStorage("launchDashboard") private var launchDashboard = true
    @AppStorage("menuBarVisibility") private var menuVisibility = MenuBarVisibility.off
    @AppStorage("rememberSearches") private var rememberSearches = true
    @AppStorage("privateOnLock") private var privateOnLock = false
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
    @AppStorage("miniPlayerOpacity") private var miniOpacity = 0.9
    @AppStorage("playQueue") private var playQueue = false
    @AppStorage("showFinishTime") private var showFinishTime = false
    @AppStorage("showPlaybackHUD") private var showPlaybackHUD = true
    @AppStorage("skipIntros") private var skipIntros = false
    @AppStorage("skipRecaps") private var skipRecaps = false
    @AppStorage("advanceEpisodes") private var advanceEpisodes = false
    @State private var removal: SettingsRemoval?
    @State private var query = ""
    @State private var selected = SettingsCategory.general
    @AppStorage("hideSpoilers") private var hideSpoilers = false
    @AppStorage("recoverStartup") private var recoverStartup = true

    var body: some View {
        let visible = SettingsCategory.matches(query)
        let active = visible.contains(selected) ? selected : visible.first
        HStack(spacing: 0) {
            VStack {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Search settings", text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }.padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).padding(12)
                List(visible, selection: Binding(get: { active }, set: { if let value = $0 { selected = value } })) { item in
                    Label(item.rawValue, systemImage: item.symbol).tag(item)
                }.listStyle(.sidebar).environment(\.defaultMinListRowHeight, 35)
            }.frame(width: 194)
            Divider()
            if let active {
                VStack(alignment: .leading, spacing: 0) {
                    Text(active.rawValue).font(.title2.bold()).padding(.top, 16).padding(.leading, 20)
                    Group {
                        switch active {
                        case .general: general
                        case .playback: playback
                        case .watching: watching
                        case .mini: mini
                        case .interface: interface
                        case .advanced: advanced
                        }
                    }.id(active)
                }
            } else { ContentUnavailableView.search(text: query) }
        }
        .formStyle(.grouped)
        .velvetBackground(transparent: true)
        .frame(width: 750, height: 506)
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
                Toggle(SettingsCategory.Label.launchUpdates, isOn: $checkAtLaunch)
            } header: { Text("Software Update") } footer: {
                Text("Velvet checks GitHub for new versions. You choose when to download and install them. To check now, choose Velvet → Check for Updates.")
            }
            Section {
                Picker("Open on launch", selection: $launchDashboard) {
                    Text("Browse Netflix").tag(false)
                    Text("Home").tag(true)
                }
                Toggle("Resume the last title on launch", isOn: $resumeAtLaunch)
                    .disabled(!rememberTitles || launchDashboard)
                Toggle("Pause when minimized", isOn: $pauseWhenMinimized)
            } header: { Text("Window") } footer: {
                Text("Home opens after Netflix confirms the active profile. Browse Netflix can also resume your last title.")
            }
            Section {
                Picker("Menu bar controller", selection: $menuVisibility) {
                    ForEach(MenuBarVisibility.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if menuVisibility != .off {
                    LabeledContent("Show or hide menu bar controller", value: PlaybackShortcuts.Chord.menuBar.label)
                }
                Toggle("Show in Now Playing", isOn: $nowPlaying)
                NowPlayingSettings().disabled(!nowPlaying)
            } footer: {
                Text("Share the current title and playback progress with macOS for media keys and Control Center.")
            }
        }
    }

    private var playback: some View {
        Form {
            Section {
                Toggle("Retry a frozen loading percentage once", isOn: $recoverStartup)
                Toggle("Automatically retry stalled pages and playback", isOn: $autoRetry)
                Picker("Retry limit per page or title", selection: $retryLimit) {
                    ForEach(1...3, id: \.self) { Text(String($0)).tag($0) }
                }
                .disabled(!autoRetry)
            } header: { Text("Recovery") } footer: {
                Text("A confirmed startup stall gets one cancellable retry. Automatic recovery also covers interruptions after waking or reconnecting.")
            }
            SkipIntervalPreferences()
            Section("While watching") {
                Toggle("Pause when the Mac locks", isOn: $pauseWhenLocked)
                Toggle("Pause when headphones disconnect", isOn: $pauseHeadphones)
                Toggle(SettingsCategory.Label.displayAwake, isOn: $preventSleep)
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
            Section {
                Toggle("Hide episode descriptions and thumbnails", isOn: $hideSpoilers)
            } header: { Text("Spoiler protection") } footer: {
                Text("Applies to Velvet’s episode lists. Netflix’s own player and catalogue stay unchanged.")
            }
            CaptionPreferences()
            LanguagePreferences(profileKey: history.profileKey)
            Section {
                Toggle("Autoplay Up Next", isOn: $playQueue)
                Toggle("Skip intros", isOn: $skipIntros)
                Toggle("Skip recaps", isOn: $skipRecaps)
                Toggle("Start the next episode", isOn: $advanceEpisodes)
            } header: { Text(SettingsCategory.Label.autoplay) } footer: {
                Text("Up Next takes priority over automatic episode changes in Velvet. Netflix’s own autoplay setting still applies.")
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
                Toggle(SettingsCategory.Label.snap, isOn: $miniSnap)
            } header: { Text("Floating window") } footer: {
                Text("The player keeps the video’s aspect ratio and remembers your last size and position.")
            }
            MiniPlayerSettings()
            Section("Controls") {
                Slider(value: $miniOpacity, in: 0.4...1, step: 0.05) {
                    Text("Control opacity")
                } minimumValueLabel: { Text("40%") } maximumValueLabel: { Text("100%") }
                LabeledContent("Enter or exit Mini Player", value: shortcuts.label(.mini))
                Text("Move the pointer to reveal the timeline and volume controls. Double-click the video to return to the main window.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var interface: some View {
        Form {
            CinemaSettings()
            Section("Navigation") {
                Toggle("Hide the sidebar when a title starts", isOn: $autoHideSidebar)
                Toggle("Show video quality in the toolbar", isOn: $showQuality)
            }
            Section {
                Toggle("Show estimated finish time", isOn: $showFinishTime)
                Toggle("Show volume and seek feedback", isOn: $showPlaybackHUD)
                Toggle("Immersive playback", isOn: $immersivePlayback)
                Picker(SettingsCategory.Label.hideControls, selection: $immersiveDelay) {
                    ForEach([1.0, 2.5, 4.0, 6.0, 10.0], id: \.self) { seconds in
                        Text(seconds == 1 ? "1 second" : "\(seconds.formatted()) seconds").tag(seconds)
                    }
                }
                .disabled(!immersivePlayback)
            } header: { Text("Window controls") } footer: {
                Text("With the sidebar closed, move the pointer to the top edge or pause to reveal controls.")
            }
            ShortcutsSettings()
            LabeledContent("Show keyboard shortcuts", value: "⌘/")
        }
    }

    private var advanced: some View {
        Form {
            Section("On this Mac") {
                Text(history.recognized
                     ? "Home layout, playback choices, captions and Cinema Mode follow the active Netflix profile. App Lock and history controls apply to everyone."
                     : ViewerPreferences(defaults: .standard).identityRecoveryMessage
                        ?? "Choose a profile in Netflix to use personal settings. Profiles with indistinguishable names and pictures may need a unique name.")
                    .foregroundStyle(.secondary)
                Button("Switch Profile in Netflix…") { browser.showProfiles() }
                    .disabled(browser.sheet != nil || browser.webView.controls?.miniPlayer == true)
            }
            PrivacySettings(lock: lock, history: history)
            Section {
                Toggle("Remember local watch history", isOn: SettingsRemoval.history(disable: true)
                    .confirmingDisable($rememberTitles, pending: $removal))
                Button("Clear Local History…") { removal = .history(disable: false) }
            } header: { Text("Continue Watching") } footer: {
                Text("Keep up to 20 titles per recognized profile on this Mac. Turning this off or clearing history deletes history and library backups for every profile. Saved bookmarks stay in your library. Signing out clears all local viewer data and backups for every profile.")
            }
            Section {
                Toggle("Private Viewing", isOn: Binding(get: { history.privateViewing }, set: history.setPrivate))
                Toggle("Turn on Private Viewing when the Mac locks", isOn: $privateOnLock)
                Toggle(SettingsCategory.Label.searches, isOn: SettingsRemoval.searches(disable: true)
                    .confirmingDisable($rememberSearches, pending: $removal))
                Button("Clear Recent Searches for All Profiles…") { removal = .searches(disable: false) }
            } header: { Text("Privacy") } footer: {
                Text("Private Viewing pauses automatic local history, searches, queue advancement and Velvet’s Now Playing updates. Personal library views are hidden when inactive. Netflix may still record activity. Manual saves remain on this Mac.")
            }
            LibraryDataControls(browser: browser, history: history)
            QualityMonitorSettings()
            Section("Diagnostics") {
                LabeledContent("Playback Information", value: "⌘I")
                LabeledContent("Netflix diagnostics", value: "⌃⌥⇧D")
                Text("Open Netflix diagnostics during playback for codec and bitrate details. Export measurements from Playback Information.")
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Reload Netflix", value: "⌘R")
        }
        .confirmationDialog(removal?.title ?? "", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { request in
            Button(request.action, role: .destructive) {
                guard !browser.accessLocked else { return }
                request.confirm(history, whileWatching: browser.isPlayer ? browser.url?.path : nil,
                                rememberTitles: $rememberTitles, resumeAtLaunch: $resumeAtLaunch,
                                rememberSearches: $rememberSearches)
            }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
    }
}
