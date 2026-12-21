import SwiftUI
import Playback

extension Catalogue {
    var name: String {
        switch self {
        case .home: "Home"
        case .series: "Series"
        case .films: "Films"
        case .popular: "New & Popular"
        case .games: "Games"
        case .languages: "Languages"
        case .library: "My Netflix"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .series: "tv"
        case .films: "film"
        case .popular: "flame"
        case .games: "gamecontroller"
        case .languages: "globe"
        case .library: "rectangle.stack"
        }
    }
}

@MainActor
final class WindowControls: ObservableObject {
    @Published var columns = NavigationSplitViewVisibility.all
    @Published var showingInfo = false
    @Published var floating = false
    @Published var searchRequested = false
    private var beforePlayback: NavigationSplitViewVisibility?

    func focusSearch() {
        // The split view restores its old first responder when revealing a column.
        // Wait for that transition before moving focus out of the web player.
        guard columns == .detailOnly else { searchRequested = true; return }
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(animate ? .default : nil, completionCriteria: .removed) {
            columns = .all
        } completion: {
            if self.columns == .all { self.searchRequested = true }
        }
    }

    func playerChanged(active: Bool, hideSidebar: Bool) {
        showingInfo = false
        if active, hideSidebar {
            beforePlayback = columns
            columns = .detailOnly
        } else if !active, let previous = beforePlayback {
            columns = previous
            beforePlayback = nil
        }
    }
}

struct Sidebar: View {
    @ObservedObject var browser: Browser
    @ObservedObject var controls: WindowControls
    @State private var term = ""
    @FocusState private var searching: Bool

    private var selection: Binding<Catalogue?> {
        Binding(get: { Catalogue(url: browser.url) }, set: { destination in
            guard let destination else { return }
            searching = false
            browser.open(destination)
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
            }
            .padding(.horizontal, 14).padding(.top, 8)

            searchField
                .padding(.horizontal, 14)
                .padding(.top, 12).padding(.bottom, 8)

            List(selection: selection) {
                Section("Browse") {
                    ForEach(Catalogue.allCases.filter { $0 != .library }) { item in
                        row(item)
                    }
                }
                Section("Library") { row(.library) }
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, 36)
            .scrollContentBackground(.hidden)

            Divider().padding(.horizontal, 16)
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
                         selected: selection.wrappedValue == destination)
            .tag(destination)
    }

    private func itemLabel(_ title: String, symbol: String, shortcut: String?, selected: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .symbolVariant(selected ? .fill : .none)
                .font(.title3)
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title).font(.body.weight(selected ? .semibold : .regular))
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
    @ObservedObject var browser: Browser
    @ObservedObject var controls: WindowControls

    var body: some Commands {
        SidebarCommands()
        CommandMenu("Go") {
            Button("Back", action: browser.back).keyboardShortcut("[")
                .disabled(!browser.canGoBack)
            Button("Forward", action: browser.forward).keyboardShortcut("]")
                .disabled(!browser.canGoForward)
            Button("Reload", action: browser.reload).keyboardShortcut("r")
            Divider()
            Button("Search Netflix", action: controls.focusSearch).keyboardShortcut("f")
            ForEach(Array(Catalogue.allCases.enumerated()), id: \.element) { index, item in
                Button(item.name) { browser.open(item) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
        }
        CommandMenu("Playback") {
            Toggle("Playback Information", isOn: $controls.showingInfo)
                .keyboardShortcut("i").disabled(!browser.canShowInfo)
            Toggle("Immersive Playback", isOn: $immersivePlayback)
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Toggle("Keep on Top", isOn: $controls.floating)
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Divider()
            Button("Play Test Episode – Our Planet II") { browser.load(Browser.episode) }
        }
    }
}
