import Accessibility
import Playback
import SwiftUI

struct QuickAction: Identifiable {
    enum Target: Hashable {
        case library(LibrarySection), title(String), scene(UUID), catalogue(Catalogue), search(URL), sheet(AppSheet)
        case transport(TransportCommand), info, mini, languages, subtitles, settings
    }

    let id: Target
    let name: String
    let symbol: String
    let detail: String
    let shortcut: String
    let enabled: Bool

    init(_ id: Target, _ name: String, _ symbol: String, _ shortcut: String = "",
         detail: String = "", enabled: Bool = true) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.detail = detail
        self.shortcut = shortcut
        self.enabled = enabled
    }

    static func results(query: String, titles: [RecentTitle], bookmarks: [SceneBookmark],
                        player: Bool, recognized: Bool, mini: Bool, fullScreen: Bool) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var actions: [Self] = []
        if player {
            actions += [
                Self(.transport(.toggle), "Play or Pause", "playpause", "Space"),
                Self(.sheet(.episodes), "Episodes", "rectangle.stack", "⌘E"),
                Self(.sheet(.bookmark), "Add Bookmark", "bookmark", "⌘B",
                     detail: recognized ? "" : "Choose a profile on Netflix Home first", enabled: recognized),
                Self(.languages, "Audio & Subtitles", "captions.bubble", "⇧⌘A"),
                Self(.subtitles, "Toggle Subtitles", "captions.bubble.fill", "⇧⌘S"),
                Self(.info, "Playback Information", "info.circle", "⌘I"),
                Self(.transport(.backward), "Back 10 Seconds", "gobackward.10", "←"),
                Self(.transport(.forward), "Forward 10 Seconds", "goforward.10", "→"),
                Self(.transport(.mute), "Mute or Unmute", "speaker.slash", "M")
            ]
            if !fullScreen {
                actions.append(Self(.mini, mini ? "Exit Mini Player" : "Enter Mini Player", "pip", "⇧⌘M"))
            }
        }
        let recent = titles.map { Self(.title($0.id), $0.name, "play.circle", detail: $0.remaining) }
        if !player, let first = recent.first { actions.append(first) }
        actions += LibrarySection.allCases.map { Self(.library($0), $0.rawValue, $0.icon) }
        actions += Catalogue.allCases.enumerated().map { index, page in
            Self(.catalogue(page), page.name, page.symbol, "⌘\(index + 1)")
        }
        actions += [
            Self(.sheet(.link), "Open Netflix Link…", "link", "⌘L"),
            Self(.sheet(.shortcuts), "Keyboard Shortcuts", "keyboard", "⌘/"),
            Self(.settings, "Settings…", "gearshape", "⌘,")
        ]
        actions += recent.dropFirst(player ? 0 : 1)
        actions += bookmarks.map {
            Self(.scene($0.id), $0.name, "bookmark.fill", detail: "\($0.item.name) · \($0.item.point.timestamp)")
        }
        guard let url = Catalogue.search(term) else { return actions }
        let words = term.split(whereSeparator: \.isWhitespace)
        var matches = actions.filter { row in
            let label = row.name + " " + row.detail
            return words.allSatisfy { label.localizedStandardContains(String($0)) }
        }
        // Keep a direct Netflix search within reach even if many local rows match.
        matches.insert(Self(.search(url), "Search Netflix for “\(term)”", "magnifyingglass"),
                       at: min(3, matches.count))
        return matches
    }

    static func selection(in rows: [Self], current: Target?, step: Int = 0) -> Self? {
        let available = rows.filter(\.enabled)
        guard !available.isEmpty else { return nil }
        let index = available.firstIndex { $0.id == current } ?? 0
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
    @State private var selection: QuickAction.Target?

    private var player: Bool { browser.canShowInfo && !browser.loading }

    var body: some View {
        let rows = QuickAction.results(query: query, titles: history.titles, bookmarks: history.bookmarks,
                                       player: player, recognized: history.recognized,
                                       mini: controls.miniPlayer, fullScreen: controls.fullScreen)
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
            Divider()
            ScrollViewReader { reader in
                ScrollView {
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
                Text("Quick Actions").fontWeight(.medium)
                Spacer()
                Text("↑↓  Select")
                Text("↩  Open")
                Text("Esc  Close")
            }
            .font(.callout).foregroundStyle(.secondary)
            .padding(.horizontal, 18).padding(.vertical, 10)
        }
        .frame(width: 560, height: 396)
        .onChange(of: query) { selection = nil }
        .onExitCommand { browser.sheet = nil }
    }

    private func result(_ row: QuickAction, selected: Bool) -> some View {
        Button { run(row.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: row.symbol).frame(width: 22).accessibilityHidden(true)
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
        .help(row.detail.isEmpty ? row.name : "\(row.name) · \(row.detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func run(_ target: QuickAction.Target) {
        guard browser.sheet == .palette else { return }
        if case .sheet(let sheet) = target {
            if sheet == .bookmark && (!history.recognized || !player) { return }
            if sheet == .episodes && !player { return }
            browser.presentAfterDismissal(sheet)
            return
        }
        if target == .languages { browser.presentAfterDismissal(.languages); return }
        browser.sheet = nil
        switch target {
        case .library(let section): browser.showLibrary(section)
        case .title(let id):
            if let item = history.titles.first(where: { $0.id == id }) { browser.resume(item) }
        case .scene(let id):
            if let scene = history.bookmarks.first(where: { $0.id == id }) { browser.open(scene: scene) }
        case .catalogue(let page): browser.open(page)
        case .search(let url): browser.load(url)
        case .settings: openSettings()
        case .transport(let command): browser.transport(command)
        case .info: controls.showingInfo.toggle()
        case .mini: controls.toggleMiniPlayer()
        case .languages: break
        case .subtitles: session.languages.toggleSubtitles(browser: browser, profileKey: history.profileKey, title: session.title)
        case .sheet: break
        }
    }
}

// Handle navigation through the field editor so arrows work while typing,
// without intercepting shortcuts in other windows or interrupting an IME.
private struct PaletteField: NSViewRepresentable {
    @Binding var text: String
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.usesSingleLineMode = true
        field.isBordered = false
        field.drawsBackground = false
        field.font = .systemFont(ofSize: 17)
        field.placeholderString = "Search Netflix, titles, bookmarks and actions"
        field.setAccessibilityLabel("Quick Actions")
        field.setAccessibilityHelp("Type to filter. Use the up and down arrows to select a result and Return to open it.")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        DispatchQueue.main.async { [weak field] in
            if let field { field.window?.makeFirstResponder(field) }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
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
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
}
