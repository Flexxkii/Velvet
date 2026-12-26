import Accessibility
import Playback
import SwiftUI

enum SearchFilter: String, CaseIterable {
    case all = "All", films = "Films", episodes = "Episodes", bookmarks = "Bookmarks"
}

struct QuickAction: Identifiable {
    enum Target: Hashable {
        case library(LibrarySection), title(String), scene(UUID), catalogue(Catalogue), search(URL), sheet(AppSheet)
        case transport(TransportCommand), info, mini, languages, subtitles, settings, replay, suggestion(String)
        case cinema, privateViewing
    }

    let id: Target
    let name: String
    let symbol: String
    let detail: String
    let shortcut: String
    let enabled: Bool
    var item: SavedTitle? = nil
    var progress: Double? = nil
    var keywords = ""
    var hasSeason = false

    var isEpisode: Bool { hasSeason || item?.isEpisode == true }
    var isRemoteSearch: Bool {
        if case .search = id { return true }
        return false
    }

    init(_ id: Target, _ name: String, _ symbol: String, _ shortcut: String = "",
         detail: String = "", enabled: Bool = true, item: SavedTitle? = nil,
         progress: Double? = nil, keywords: String = "", hasSeason: Bool = false) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.detail = detail
        self.shortcut = shortcut
        self.enabled = enabled
        self.item = item
        self.progress = progress
        self.keywords = keywords
        self.hasSeason = hasSeason
    }

    static func results(query: String, titles: [RecentTitle], bookmarks: [SceneBookmark],
                        player: Bool, recognized: Bool, mini: Bool, fullScreen: Bool, personal: PersonalLibrary = .init(),
                        searches: [String] = [], filter: SearchFilter = .all,
                        backward: Int = 10, forward: Int = 10, shortcuts: PlaybackShortcuts = .init(),
                        cinema: Bool = false, privateViewing: Bool = false) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var actions: [Self] = []
        if player {
            actions += [
                Self(.transport(.toggle), "Play or Pause", "playpause", "Space"),
                Self(.sheet(.episodes), "Episodes", "rectangle.stack", "⌘E"),
                Self(.sheet(.bookmark), "Add Bookmark", "bookmark", "⌘B",
                     detail: recognized ? "" : "Choose a profile on Netflix Home first", enabled: recognized),
                Self(.languages, "Audio & Subtitles", "captions.bubble", shortcuts.label(.languages)),
                Self(.subtitles, "Toggle Subtitles", "captions.bubble.fill", shortcuts.label(.subtitles)),
                Self(.info, "Playback Information", "info.circle", "⌘I"),
                Self(.replay, "Smart Replay", "gobackward", shortcuts.label(.replay), keywords: "What did they say?"),
                Self(.transport(.backward), "Back \(backward) Seconds", "gobackward"),
                Self(.transport(.forward), "Forward \(forward) Seconds", "goforward"),
                Self(.transport(.mute), "Mute or Unmute", "speaker.slash", "M")
            ]
            actions.append(Self(.mini, mini ? "Exit Mini Player" : "Enter Mini Player", "pip", shortcuts.label(.mini)))
        }
        if cinema || (player && !mini) {
            actions.append(Self(.cinema, cinema ? "Exit Cinema Mode" : "Enter Cinema Mode", "film", shortcuts.label(.cinema)))
        }
        let (recent, scenes) = savedActions(titles: titles, bookmarks: bookmarks, personal: personal)
        if !player, let first = recent.first { actions.append(first) }
        actions += searches.filter { $0.caseInsensitiveCompare(term) != .orderedSame }.prefix(5).map { Self(.suggestion($0), $0, "clock", detail: "Recent search") }
        let sections = [LibrarySection.home, .search] + LibrarySection.allCases.filter { $0 != .search }
        actions += sections.map { Self(.library($0), $0.rawValue, $0.icon, SidebarDestination.local($0).shortcut ?? "") }
        actions += personal.collections.map { Self(.library(.collection($0.id)), $0.name, "folder", detail: "Collection") }
        actions += Catalogue.allCases.map { page in
            Self(.catalogue(page), page.name, page.symbol, SidebarDestination.web(page).shortcut ?? "")
        }
        actions += [
            Self(.privateViewing, privateViewing ? "Turn Off Private Viewing" : "Turn On Private Viewing",
                 "eye.slash", shortcuts.label(.privateViewing)),
            Self(.sheet(.link), "Open Netflix Link…", "link", "⌘L"),
            Self(.sheet(.shortcuts), "Keyboard Shortcuts", "keyboard", "⌘/"),
            Self(.settings, "Settings…", "gearshape", "⌘,")
        ]
        actions += recent.dropFirst(player ? 0 : 1)
        actions += scenes
        actions = actions.filter { row in
            switch filter {
            case .all: return true
            case .films, .episodes:
                guard case .title = row.id else { return false }
                return row.isEpisode == (filter == .episodes)
            case .bookmarks:
                if case .scene = row.id { return true }
                return false
            }
        }
        guard let url = Catalogue.search(term) else { return actions }
        var matches = ranked(actions, for: term)
        // Keep search within reach without splitting a group of exact saved names.
        let exactCount = matches.prefix { $0.item != nil && exact($0.name, term: term) }.count
        matches.insert(Self(.search(url), "Search Netflix for “\(term)”", "magnifyingglass"),
                       at: min(max(3, exactCount), matches.count))
        return matches
    }

    static func savedActions(titles: [RecentTitle], bookmarks: [SceneBookmark],
                             personal: PersonalLibrary) -> (titles: [Self], scenes: [Self]) {
        let progress = Dictionary(titles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var tags: [String: [String]] = [:]
        for item in personal.queue { tags[item.id, default: []].append("Up Next") }
        for item in personal.favourites { tags[item.id, default: []].append("Favourites") }
        for group in personal.collections {
            for item in group.items { tags[item.id, default: []].append(group.name) }
        }
        var seen = Set<String>()
        let saved = titles.map(SavedTitle.init) + personal.favourites + personal.queue + personal.collections.flatMap(\.items)
        let recent = saved.compactMap { item -> Self? in
            guard seen.insert(item.id).inserted else { return nil }
            let title = progress[item.id]
            let labels = tags[item.id] ?? []
            return Self(.title(item.id), item.name, "play.circle",
                        detail: title?.remaining ?? labels.first ?? "", item: item,
                        progress: title.map { $0.point.position / $0.point.duration },
                        keywords: labels.joined(separator: " "), hasSeason: title?.seasonInfo != nil)
        }
        let scenes = bookmarks.map {
            Self(.scene($0.id), $0.name, "bookmark.fill", detail: "\($0.item.name) · \($0.item.point.timestamp)",
                 item: SavedTitle($0.item), progress: $0.item.point.position / $0.item.point.duration,
                 keywords: [$0.folder, $0.notes].compactMap { $0 }.joined(separator: " "),
                 hasSeason: $0.item.seasonInfo != nil || progress[$0.item.id]?.seasonInfo != nil)
        }
        return (recent, scenes)
    }

    static func exact(_ name: String, term: String) -> Bool {
        name.compare(term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: .current) == .orderedSame
    }

    // Preserve recency within each rank. Catalogue IDs retain a saved title
    // even when its current display name differs from the one in the library.
    static func ranked(_ actions: [Self], for term: String, including catalogueIDs: Set<String> = []) -> [Self] {
        let words = term.split(whereSeparator: \.isWhitespace).map(String.init)
        var saved = [Self](), exactNames = [Self](), names = [Self](), others = [Self]()
        for row in actions {
            if exact(row.name, term: term) {
                if row.item != nil { saved.append(row) } else { exactNames.append(row) }
            } else if words.allSatisfy({ row.name.localizedStandardContains($0) }) {
                names.append(row)
            } else if case .title(let id) = row.id, catalogueIDs.contains(id) {
                others.append(row)
            } else {
                let label = row.name + " " + row.detail + " " + row.keywords
                if words.allSatisfy({ label.localizedStandardContains($0) }) { others.append(row) }
            }
        }
        return saved + exactNames + names + others
    }

    static func selection(in rows: [Self], current: Target?, step: Int = 0) -> Self? {
        let available = rows.filter(\.enabled)
        guard !available.isEmpty else { return nil }
        let selected = available.firstIndex { $0.id == current }
        // Never submit a local query just because its last match disappeared.
        if selected == nil, step == 0 { return available.first { !$0.isRemoteSearch } }
        let index = selected ?? 0
        return available[(index + step + available.count) % available.count]
    }
}

struct CommandPalette: View {
    @ObservedObject var browser: Browser
    @ObservedObject var controls: WindowControls
    @ObservedObject var history: WatchHistory
    let session: PlaybackSession
    @Environment(\.openSettings) private var openSettings
    @State private var query = ""
    @State private var filter = SearchFilter.all
    @AppStorage("skipBackward") private var backward = 10
    @AppStorage("skipForward") private var forward = 10
    @AppStorage(PlaybackShortcuts.key) private var shortcuts = PlaybackShortcuts()
    @State private var selection: QuickAction.Target?
    @State private var confirmingSearch = false

    private var player: Bool { browser.canShowInfo && !browser.loading }

    var body: some View {
        let rows = QuickAction.results(query: query, titles: history.titles, bookmarks: history.bookmarks,
                                       player: player, recognized: history.recognized,
                                       mini: controls.miniPlayer, fullScreen: controls.fullScreen,
                                       personal: history.personal, searches: history.privateViewing ? [] : history.searches,
                                       filter: filter, backward: SkipInterval.valid(backward), forward: SkipInterval.valid(forward),
                                       shortcuts: shortcuts, cinema: controls.cinemaMode, privateViewing: history.privateViewing)
        let selected = QuickAction.selection(in: rows, current: selection)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                PaletteField(text: $query, move: { step in
                    guard let next = QuickAction.selection(in: rows, current: selection, step: step) else { return }
                    selection = next.id
                    AccessibilityNotification.Announcement(next.name + " " + next.detail).post()
                }, submit: {
                    if let selected { run(selected.id) }
                }, cancel: { browser.sheet = nil })
                .frame(height: 26)
                Button("Cancel") { browser.sheet = nil }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            Picker("Search category", selection: $filter) {
                ForEach(SearchFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 18).padding(.bottom, 12)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    if rows.allSatisfy(\.isRemoteSearch) {
                        ContentUnavailableView("No saved matches", systemImage: "magnifyingglass",
                                               description: rows.isEmpty ? nil : Text("Choose Search Netflix to send this query."))
                    }
                    LazyVStack(spacing: 2) {
                        ForEach(rows) { row in
                            result(row, selected: selected?.id == row.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selected?.id) {
                    if let selected { reader.scrollTo(selected.id) }
                }
            }
            Divider()
            HStack(spacing: 16) {
                Text("Universal Search").fontWeight(.medium)
                Spacer()
                Text("↑↓  Select")
                Text("↩  Open")
                Text("Esc  Close")
            }
            .font(.callout).foregroundStyle(.secondary)
            .padding(.horizontal, 18).padding(.vertical, 10)
        }
        .frame(width: 600, height: 432)
        .confirmNetflixSearch(isPresented: $confirmingSearch) {
            guard !browser.accessLocked, browser.sheet == .palette else { return }
            browser.sheet = nil
            browser.submitSearch(query, history: history)
        }
        .onChange(of: query) { selection = nil; confirmingSearch = false }
        .onChange(of: filter) { selection = nil }
        .onChange(of: history.profileKey) { browser.sheet = nil }
        .onChange(of: browser.accessLocked) { if browser.accessLocked { browser.sheet = nil } }
        .onExitCommand { browser.sheet = nil }
    }

    private func result(_ row: QuickAction, selected: Bool) -> some View {
        Button { run(row.id) } label: {
            HStack(spacing: 10) {
                if let item = row.item {
                    TitleArt(url: item.artwork, symbol: row.symbol).frame(width: 64, height: 36)
                        .overlay(alignment: .bottom) {
                            if let value = row.progress { ProgressView(value: value).controlSize(.mini) }
                        }.clipShape(RoundedRectangle(cornerRadius: 5)).padding(.vertical, 4)
                } else { Image(systemName: row.symbol).frame(width: 22).accessibilityHidden(true) }
                Text(row.name).lineLimit(1).layoutPriority(1)
                if !row.detail.isEmpty {
                    Text(row.detail).lineLimit(1).font(.callout).opacity(selected ? 0.9 : 0.75)
                }
                Spacer(minLength: 0)
                if !row.shortcut.isEmpty {
                    Text(row.shortcut).font(.callout.monospacedDigit()).fixedSize()
                }
            }
            .padding(.horizontal, 10).frame(minHeight: 34)
            .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .background(selected ? Color(nsColor: .selectedContentBackgroundColor) : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!row.enabled)
        .contextMenu {
            if let item = row.item { LibraryActions(history: history, item: item) }
            if case .suggestion(let text) = row.id {
                Button("Remove Recent Search") { history.forgetSearch(text) }
                Button("Clear This Profile’s Recent Searches", role: .destructive) { history.clearProfileSearches() }
            }
        }
        .help(row.detail.isEmpty ? row.name : "\(row.name) · \(row.detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func run(_ target: QuickAction.Target) {
        guard !browser.accessLocked, browser.sheet == .palette else { return }
        if case .search = target, browser.isPlayer { confirmingSearch = true; return }
        if case .suggestion(let text) = target { query = text; selection = nil; return }
        if case .sheet(let sheet) = target {
            if sheet == .bookmark && (!history.recognized || !player) { return }
            if sheet == .episodes && !player { return }
            browser.presentAfterDismissal(sheet)
            return
        }
        if target == .languages { browser.presentAfterDismissal(.languages); return }
        browser.sheet = nil
        switch target {
        case .library(.search): browser.showSearch()
        case .library(let section): browser.showLibrary(section)
        case .title(let id):
            let library = history.personal
            let all = history.titles.map(SavedTitle.init) + library.queue + library.favourites + library.collections.flatMap(\.items)
            if let item = all.first(where: { $0.id == id }) { history.play(item, in: browser) }
        case .scene(let id):
            if let scene = history.bookmarks.first(where: { $0.id == id }) { browser.open(scene: scene) }
        case .catalogue(let page): browser.open(page)
        case .search(let url):
            if let term = Catalogue.query(in: url) { browser.submitSearch(term, history: history) }
        case .replay: session.startReplay(browser: browser, history: history)
        case .privateViewing: history.setPrivate(!history.privateViewing)
        case .cinema, .mini:
            // AppKit can't move a window to another Space while its sheet
            // is attached. Recheck the target after the dismissal animation.
            Task { @MainActor [weak browser, weak controls, document = browser.document,
                               path = browser.requestedPath, active = controls.cinemaMode] in
                guard let browser, let controls, let window = controls.window else { return }
                let deadline = ContinuousClock.now + .seconds(1)
                while window.attachedSheet != nil || !window.isKeyWindow {
                    guard ContinuousClock.now < deadline, browser.sheet == nil else { return }
                    do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                }
                guard controls.window === window, controls.cinemaMode == active, browser.document == document,
                      browser.requestedPath == path, browser.sheet == nil, !browser.accessLocked else { return }
                if target == .mini {
                    if browser.canShowInfo { controls.toggleMiniPlayer() }
                } else if controls.canToggleCinema(in: browser) { controls.toggleCinema() }
            }
        case .suggestion: break
        case .settings: openSettings()
        case .transport(let command): browser.transport(command)
        case .info: controls.showingInfo.toggle()
        case .languages: break
        case .subtitles: session.languages.toggleSubtitles(browser: browser, profileKey: history.profileKey, title: session.title)
        case .sheet: break
        }
    }
}

// Handle navigation through the field editor so arrows work while typing,
// without intercepting shortcuts in other windows or interrupting an IME.
struct PaletteField: NSViewRepresentable {
    @Binding var text: String
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void
    var placeholder = "Search titles, notes, collections and commands"
    var fieldLabel = "Universal Search"
    var fieldHelp = "Type to filter. Use the up and down arrows to select a result and Return to open it."
    var horizontal: ((Int) -> Bool)?
    var focusRevision = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.usesSingleLineMode = true
        field.isBordered = false
        field.drawsBackground = false
        field.font = .systemFont(ofSize: 17)
        field.placeholderString = placeholder
        field.setAccessibilityLabel(fieldLabel)
        field.setAccessibilityHelp(fieldHelp)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        DispatchQueue.main.async { [weak field] in
            if let field { field.window?.makeFirstResponder(field) }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if context.coordinator.parent.focusRevision != focusRevision {
            DispatchQueue.main.async { [weak field] in
                if let field { field.window?.makeFirstResponder(field) }
            }
        }
        context.coordinator.parent = self
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteField
        init(_ parent: PaletteField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveLeft(_:)): return parent.horizontal?(-1) ?? false
            case #selector(NSResponder.moveRight(_:)): return parent.horizontal?(1) ?? false
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
}
