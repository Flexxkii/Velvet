import SwiftUI
import Playback

extension Catalogue {
    var name: String {
        switch self {
        case .home: "Browse Netflix"
        case .series: "Series"
        case .films: "Films"
        case .popular: "New & Popular"
        case .games: "Games"
        case .languages: "Languages"
        case .library: "My List"
        }
    }

    var symbol: String {
        switch self {
        case .home: "rectangle.stack.fill"
        case .series: "tv"
        case .films: "film"
        case .popular: "flame"
        case .games: "gamecontroller"
        case .languages: "globe"
        case .library: "rectangle.stack"
        }
    }
}

struct Sidebar: View {
    @ObservedObject var browser: Browser
    @ObservedObject var controls: WindowControls
    @ObservedObject var history: WatchHistory
    @AppStorage("appearance") private var appearance = Appearance.dark
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("sidebarOrder") private var order = ""
    @AppStorage("sidebarHidden") private var hidden = ""

    private var selection: Binding<SidebarDestination?> {
        Binding(get: {
            if let section = browser.library { return .local(section) }
            return Catalogue(url: browser.url).map(SidebarDestination.web)
        }, set: { destination in
            guard let destination else { return }
            switch destination {
            case .web(let page): browser.open(page)
            case .local(.search): browser.showSearch()
            case .local(let section): browser.showLibrary(section)
            }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                Text("Velvet").font(.system(.title2, design: .rounded, weight: .bold))
                Spacer(minLength: 0)
                Button { browser.sheet = .palette } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass")
                        shortcutHint("⌘K")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Universal Search")
                .help("Universal Search (⌘K)")
                Button("Customize Sidebar", systemImage: "slider.horizontal.3") { browser.sheet = .sidebarSettings }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Customize Sidebar")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)

            let excluded = Set(hidden.split(separator: ",").map(String.init))
            List(selection: selection) {
                ForEach(SidebarSection.ordered(order).filter { !excluded.contains($0.id) }) { section in
                    content(for: section, excluding: excluded)
                }
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, 36)
            .scrollContentBackground(.hidden)

            Divider().padding(.horizontal, 16)
            Button { history.setPrivate(!history.privateViewing) } label: {
                itemLabel("Private Viewing", symbol: history.privateViewing ? "eye.slash.fill" : "eye.slash",
                          shortcut: history.privateViewing ? "On" : nil, selected: history.privateViewing)
                    .padding(.horizontal, 20).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.top, 6)
                .help("Pause local viewing and search history. Netflix can still record activity.")
                .accessibilityValue(history.privateViewing ? "On" : "Off")
            Button { browser.showProfiles() } label: {
                itemLabel("Switch Profile", symbol: "person.2", shortcut: nil)
                    .padding(.horizontal, 20).padding(.top, 6).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open the Netflix profile menu")
            SettingsLink {
                itemLabel("Settings", symbol: "gearshape", shortcut: "⌘,")
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Velvet settings (⌘,)")
        }
        .background {
            if appearance == .oled && controls.columns != .detailOnly {
                Color.clear
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        controls.fullScreenToolbar.oledSidebarWidth = width
                    }
                    .onDisappear { controls.fullScreenToolbar.oledSidebarWidth = 0 }
            }
        }
    }

    @ViewBuilder private func content(for section: SidebarSection, excluding hidden: Set<String>) -> some View {
        switch section {
        case .discover, .library:
            let items = section.destinations.filter { !hidden.contains($0.setting) }
            if !items.isEmpty {
                Section(header: sectionHeader(section)) {
                    ForEach(items, id: \.self) { item in
                        if item == .local(.queue) {
                            let count = history.personal.queue.count
                            itemLabel(item.name, symbol: item.symbol, shortcut: count > 0 ? count.formatted() : nil,
                                      selected: selection.wrappedValue == item)
                                .accessibilityElement(children: .combine)
                                .accessibilityValue(count == 1 ? "1 title" : "\(count) titles")
                                .tag(item)
                        } else {
                            itemLabel(item.name, symbol: item.symbol, shortcut: item.shortcut,
                                      selected: selection.wrappedValue == item)
                                .tag(item)
                        }
                    }
                }
            }
        case .collections:
            Section(header: sectionHeader(section)) {
                ForEach(history.personal.collections) { collection in
                    itemLabel(collection.name, symbol: "folder", shortcut: nil,
                              selected: browser.library == .collection(collection.id))
                        .tag(SidebarDestination.local(.collection(collection.id)))
                }
                Button { browser.sheet = .newCollection } label: {
                    itemLabel("New Collection…", symbol: "plus", shortcut: nil)
                }.buttonStyle(.plain).selectionDisabled().disabled(!history.recognized)
            }
        case .resume:
            if let title = history.recent {
                Section(header: sectionHeader(section)) {
                    ContinueWatchingRow(item: title) { browser.resume(title) }
                }
            }
        }
    }

    // The standard sidebar uses translucent labels on a material. Give
    // secondary information a predictable contrast on pure black.
    private var secondaryLabel: Color {
        appearance == .oled ? Color(white: contrast == .increased ? 0.9 : 0.67) : .secondary
    }

    @ViewBuilder private func sectionHeader(_ section: SidebarSection) -> some View {
        if appearance == .oled { Text(section.name).foregroundStyle(secondaryLabel) }
        else { Text(section.name) }
    }

    private func itemLabel(_ title: String, symbol: String, shortcut: String?, selected: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .symbolVariant(selected ? .fill : .none)
                .font(.title3)
                .foregroundStyle(selected ? Color.primary : secondaryLabel)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title).font(.body.weight(selected ? .semibold : .regular)).lineLimit(1)
            Spacer(minLength: 0)
            if let shortcut { shortcutHint(shortcut) }
        }
        .frame(minHeight: 30)
    }

    private func shortcutHint(_ keys: String) -> some View {
        Text(keys)
            .font(.caption.monospacedDigit())
            .foregroundStyle(secondaryLabel)
            .fixedSize()
            .accessibilityHidden(true)
    }

}

struct NavigationCommands: Commands {
    @FocusedObject private var focusedCatalogue: FullScreenCatalogue?
    @AppStorage("immersivePlayback") private var immersivePlayback = true
    @AppStorage(PlaybackShortcuts.key) private var shortcuts = PlaybackShortcuts()
    @ObservedObject var browser: Browser
    @ObservedObject var controls: WindowControls

    @ObservedObject var timer: SleepTimer
    @ObservedObject var history: WatchHistory
    @AppStorage("skipBackward") private var backward = 10
    @AppStorage("skipForward") private var forward = 10
    let session: PlaybackSession
    @ObservedObject var menuBar: MenuBarController

    private var available: Bool {
        !browser.accessLocked && browser.fullscreenState == .notInFullscreen && browser.sheet == nil
    }
    private var canPresent: Bool { available && !controls.miniPlayer }
    private var playerReady: Bool { available && browser.canShowInfo && !browser.loading }

    // The player can be key in WebKit's separate Space. Recheck ownership
    // when the command fires, including while a replacement alert is pending.
    private var activeCatalogue: FullScreenCatalogue? {
        guard let focusedCatalogue, browser.fullscreenCatalogue === focusedCatalogue,
              browser.fullscreenState == .inFullscreen, !browser.accessLocked,
              focusedCatalogue.acceptsNavigation(hasSheet: browser.sheet != nil) else { return nil }
        return focusedCatalogue
    }

    private func revealCatalogueWindow() {
        guard browser.fullscreenCatalogue != nil, let window = controls.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    var body: some Commands {
        SidebarCommands()
        CommandGroup(after: .newItem) {
            Button("Open Netflix Link…") { browser.sheet = .link }.keyboardShortcut("l")
                .disabled(!available)
        }
        CommandGroup(replacing: .help) {
            Button("What’s New in Velvet") { browser.sheet = .whatsNew }
                .disabled(!canPresent)
            Button("Keyboard Shortcuts") { browser.sheet = .shortcuts }.keyboardShortcut("/")
                .disabled(!available)
        }
        CommandMenu("Go") {
            goCommands.disabled(browser.accessLocked)
        }
        CommandMenu("Playback") {
            playbackCommands.disabled(browser.accessLocked)
        }
    }

    private var goCommands: some View {
        Group {
            if browser.fullscreenCatalogue != nil {
                Button("Browse Netflix") {
                    revealCatalogueWindow()
                    browser.fullscreenCatalogue?.requestBrowse(in: controls.window)
                }
                    .keyboardShortcut("0").disabled(browser.sheet != nil)
            } else {
                Button("Home") { browser.showLibrary(.home) }.keyboardShortcut("0").disabled(!canPresent)
            }
            Button("Universal Search…") { browser.sheet = .palette }
                .keyboardShortcut("k").disabled(!canPresent)
            ForEach(LibrarySection.allCases, id: \.self) { section in
                Button(section.rawValue) { browser.showLibrary(section) }.disabled(!canPresent)
            }
            collectionCommands
            Divider()
            if browser.fullscreenCatalogue != nil {
                Button("Back") { activeCatalogue?.back() }.keyboardShortcut("[")
                    .disabled(activeCatalogue?.canGoBack != true)
                Button("Forward") { activeCatalogue?.forward() }.keyboardShortcut("]")
                    .disabled(activeCatalogue?.canGoForward != true)
                Button("Reload") { activeCatalogue?.reload() }.keyboardShortcut("r")
                    .disabled(activeCatalogue == nil)
            } else {
                Button("Back", action: browser.back).keyboardShortcut("[")
                    .disabled(!available || (!browser.canGoBack && !browser.hasReturnSection && browser.library == nil))
                Button("Forward", action: browser.forward).keyboardShortcut("]")
                    .disabled(!available || !browser.canGoForward || browser.library != nil)
                Button("Reload", action: browser.reload).keyboardShortcut("r").disabled(!available)
            }
            Divider()
            Button("Search…", action: browser.showSearch).keyboardShortcut("f").disabled(!canPresent)
            Button("Switch Profile…", action: browser.showProfiles).disabled(!canPresent)
            ForEach(Array(Catalogue.allCases.enumerated()), id: \.element) { index, item in
                Button(item.name) {
                    if let catalogue = browser.fullscreenCatalogue {
                        revealCatalogueWindow()
                        catalogue.open(item)
                        catalogue.requestBrowse(in: controls.window)
                    } else if available { browser.open(item) }
                }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                    .disabled(!available && (browser.fullscreenCatalogue == nil || browser.sheet != nil))
            }
        }
    }

    private var collectionCommands: some View {
        let profile = history.profileKey
        return Group {
            Button("New Collection…") {
                guard canPresent, let profile, profile == history.profileKey else { return }
                browser.sheet = .newCollection
            }
            if !browser.accessLocked, profile != nil, !history.personal.collections.isEmpty {
                Menu("Collections") {
                    ForEach(history.personal.collections) { collection in
                        Button(collection.name) {
                            guard canPresent, profile == history.profileKey,
                                  history.personal.collections.contains(where: { $0.id == collection.id }) else { return }
                            browser.showLibrary(.collection(collection.id))
                        }
                    }
                }
            }
        }
        .disabled(!canPresent || profile == nil)
    }

    private var playbackCommands: some View {
        Group {
            Toggle("Private Viewing", isOn: Binding(get: { history.privateViewing }, set: history.setPrivate))
                .keyboardShortcut(shortcuts.shortcut(.privateViewing)).disabled(!available)
            Button("Smart Replay") { session.startReplay(browser: browser, history: history) }
                .keyboardShortcut(shortcuts.shortcut(.replay)).disabled(!playerReady)
            Divider()
            Button("Play or Pause") { browser.transport(.toggle) }
                .disabled(!browser.isPlayer || browser.failure != nil || browser.library != nil)
            Group {
                Button("Back \(SkipInterval.valid(backward)) Seconds") { browser.transport(.backward) }
                Button("Forward \(SkipInterval.valid(forward)) Seconds") { browser.transport(.forward) }
                Button("Mute or Unmute") { browser.transport(.mute) }
            }
            .disabled(!browser.isPlayer || browser.failure != nil || browser.library != nil)
            if menuBar.enabled || menuBar.showing {
                Button(menuBar.showing ? "Hide Menu Bar Controller" : "Show Menu Bar Controller", action: menuBar.toggle)
                    .keyboardShortcut(PlaybackShortcuts.Chord.menuBar.shortcut)
                    .disabled(browser.sheet != nil || !browser.canShowInfo)
            }
            SleepTimerMenu(timer: timer)
            Divider()
            Button("Episodes…") {
                revealCatalogueWindow()
                browser.sheet = .episodes
            }.keyboardShortcut("e")
                .disabled(!browser.canShowEpisodes || browser.sheet != nil || controls.miniPlayer)
            Button("Add Bookmark…") { browser.sheet = .bookmark }.keyboardShortcut("b")
                .disabled(!playerReady || controls.miniPlayer)
            Group {
                Button("Audio & Subtitles") {
                    if controls.miniPlayer {
                        controls.showingInfo = false
                        controls.showingMiniLanguages = true
                    } else { browser.sheet = .languages }
                }.keyboardShortcut(shortcuts.shortcut(.languages))
                Button("Toggle Subtitles") {
                    session.languages.toggleSubtitles(browser: browser, profileKey: history.profileKey, title: session.title)
                }.keyboardShortcut(shortcuts.shortcut(.subtitles))
            }.disabled(!playerReady)
            Divider()
            Button(controls.cinemaMode ? "Exit Cinema Mode" : "Enter Cinema Mode") {
                if controls.canToggleCinema(in: browser) { controls.toggleCinema() }
            }
            .keyboardShortcut(shortcuts.shortcut(.cinema))
            .disabled(!controls.canToggleCinema(in: browser))
            Button(controls.miniPlayer ? "Exit Mini Player" : "Enter Mini Player",
                   action: controls.toggleMiniPlayer)
                .keyboardShortcut(shortcuts.shortcut(.mini))
                .disabled(!available || !browser.canShowInfo || controls.minimized)
            if controls.miniPlayer {
                Menu("Mini Player Size") {
                    ForEach(MiniPlayerSize.allCases, id: \.self) { size in
                        Button(size.rawValue) { controls.resizeMiniPlayer(to: size) }
                    }
                }
                Menu("Move to Corner") {
                    ForEach(MiniPlayerCorner.allCases, id: \.self) { corner in
                        Button(corner.rawValue) { controls.moveMiniPlayer(to: corner) }
                    }
                }
            }
            Divider()
            Toggle("Playback Information", isOn: $controls.showingInfo)
                .keyboardShortcut("i").disabled(!browser.canShowInfo)
            Toggle("Immersive Playback", isOn: $immersivePlayback)
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Toggle("Keep on Top", isOn: $controls.floating)
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(controls.miniPlayer)
            Divider()
            Button("Play Test Episode – Our Planet II") { browser.startPlayback(at: Browser.episode) }
                .disabled(!available)
        }
    }
}

extension WindowControls {
    func canToggleCinema(in browser: Browser) -> Bool {
        !browser.accessLocked && (cinemaMode || browser.canShowInfo) &&
            !minimized && browser.sheet == nil && browser.fullscreenState == .notInFullscreen
    }
}
