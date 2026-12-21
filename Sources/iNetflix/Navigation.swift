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
    @State private var term = ""
    @FocusState private var searching: Bool

    private enum Destination: Hashable { case web(Catalogue), local(LibrarySection) }

    private var selection: Binding<Destination?> {
        Binding(get: {
            if let section = browser.library { return .local(section) }
            return Catalogue(url: browser.url).map(Destination.web)
        }, set: { destination in
            guard let destination else { return }
            searching = false
            switch destination {
            case .web(let page): browser.open(page)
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
                Text("iNetflix").font(.system(.title2, design: .rounded, weight: .bold))
                Spacer()
                Button("Universal Search", systemImage: "command") { browser.sheet = .palette }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Universal Search (⌘K)")
            }
            .padding(.horizontal, 14).padding(.top, 8)

            searchField
                .padding(.horizontal, 14)
                .padding(.top, 12).padding(.bottom, 8)

            List(selection: selection) {
                Section("Discover") {
                    itemLabel("Home", symbol: "house", shortcut: "⌘0", selected: browser.library == .home)
                        .tag(Destination.local(.home))
                    ForEach(Catalogue.allCases.filter { $0 != .library }) { item in
                        row(item)
                    }
                }
                Section("Library") {
                    ForEach(LibrarySection.allCases, id: \.self) { section in
                        itemLabel(section.rawValue, symbol: section.icon,
                                  shortcut: section == .queue && !history.personal.queue.isEmpty ? String(history.personal.queue.count) : nil,
                                  selected: browser.library == section)
                            .tag(Destination.local(section))
                        if section == .favourites { row(.library) }
                    }
                }
                Section("Collections") {
                    ForEach(history.personal.collections) { collection in
                        itemLabel(collection.name, symbol: "folder", shortcut: nil,
                                  selected: browser.library == .collection(collection.id))
                            .tag(Destination.local(.collection(collection.id)))
                    }
                    Button { browser.sheet = .newCollection } label: {
                        itemLabel("New Collection…", symbol: "plus", shortcut: nil)
                    }.buttonStyle(.plain).selectionDisabled().disabled(!history.recognized)
                }
                if let title = history.recent {
                    Section("Resume") {
                        ContinueWatchingRow(item: title) { browser.resume(title) }
                    }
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
            SettingsLink {
                itemLabel("Settings", symbol: "gearshape", shortcut: "⌘,")
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("iNetflix settings (⌘,)")
        }
        .task(id: controls.searchRequested) {
            guard controls.searchRequested else { return }
            searching = true
            controls.searchRequested = false
        }
        .onChange(of: browser.url, initial: true) {
            if !searching { term = Catalogue.query(in: browser.url) ?? "" }
        }
    }

    private func row(_ destination: Catalogue) -> some View {
        let shortcut = Catalogue.allCases.firstIndex(of: destination).map { "⌘\($0 + 1)" }
        return itemLabel(destination.name, symbol: destination.symbol, shortcut: shortcut,
                         selected: selection.wrappedValue == .web(destination))
            .tag(Destination.web(destination))
    }

    private func itemLabel(_ title: String, symbol: String, shortcut: String?, selected: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .symbolVariant(selected ? .fill : .none)
                .font(.title3)
                .foregroundStyle(selected ? .primary : .secondary)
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
            .foregroundStyle(.secondary)
            .fixedSize()
            .accessibilityHidden(true)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search Netflix", text: $term)
                .textFieldStyle(.plain)
                .accessibilityLabel("Search Netflix")
                .focused($searching)
                .onSubmit {
                    guard let url = Catalogue.search(term) else { return }
                    searching = false
                    history.recordSearch(term)
                    browser.load(url)
                }
                .onExitCommand {
                    term = Catalogue.query(in: browser.url) ?? ""
                    searching = false
                    browser.webView.window?.makeFirstResponder(browser.webView)
                }
            if !term.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") {
                    term = ""
                    searching = true
                }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Clear search")
            } else if !searching {
                shortcutHint("⌘F")
            }
        }
        .padding(.horizontal, 10).frame(minHeight: 34)
        .background(.quaternary, in: Capsule())
        .overlay {
            if searching { Capsule().strokeBorder(.tint, lineWidth: 2) }
        }
        .contentShape(Capsule())
        .onTapGesture { searching = true }
    }
}

struct NavigationCommands: Commands {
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

    var body: some Commands {
        SidebarCommands()
        CommandGroup(after: .newItem) {
            Button("Open Netflix Link…") { browser.sheet = .link }.keyboardShortcut("l")
                .disabled(!available)
        }
        CommandGroup(replacing: .help) {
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
            Button("Home") { browser.showLibrary(.home) }.keyboardShortcut("0").disabled(!canPresent)
            Button("Universal Search…") { browser.sheet = .palette }
                .keyboardShortcut("k").disabled(!canPresent)
            ForEach(LibrarySection.allCases, id: \.self) { section in
                Button(section.rawValue) { browser.showLibrary(section) }.disabled(!canPresent)
            }
            Divider()
            Button("Back", action: browser.back).keyboardShortcut("[")
                .disabled(!browser.canGoBack && browser.library == nil)
            Button("Forward", action: browser.forward).keyboardShortcut("]")
                .disabled(!browser.canGoForward || browser.library != nil)
            Button("Reload", action: browser.reload).keyboardShortcut("r")
            Divider()
            Button("Search Netflix", action: controls.focusSearch).keyboardShortcut("f")
            ForEach(Array(Catalogue.allCases.enumerated()), id: \.element) { index, item in
                Button(item.name) { browser.open(item) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
        }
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
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                    .disabled(browser.sheet != nil || !browser.canShowInfo)
            }
            SleepTimerMenu(timer: timer)
            Divider()
            Group {
                Button("Episodes…") { browser.sheet = .episodes }.keyboardShortcut("e")
                Button("Add Bookmark…") { browser.sheet = .bookmark }.keyboardShortcut("b")
            }.disabled(!playerReady || controls.miniPlayer)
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
                .disabled(!available || !browser.canShowInfo || controls.fullScreen || controls.cinemaMode)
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
            Button("Play Test Episode – Our Planet II") { browser.load(Browser.episode) }
        }
    }
}

extension WindowControls {
    func canToggleCinema(in browser: Browser) -> Bool {
        !browser.accessLocked && (cinemaMode || (browser.canShowInfo && !miniPlayer && !fullScreen &&
            !minimized && browser.sheet == nil && browser.fullscreenState == .notInFullscreen))
    }
}
