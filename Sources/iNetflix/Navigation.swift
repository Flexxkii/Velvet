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
            HStack(spacing: 7) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                Text("iNetflix").font(.system(.title2, design: .rounded, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 12).padding(.top, 6)

            searchField.padding(.horizontal, 14).padding(.vertical, 14)
            List(selection: selection) {
                Section("Browse") {
                    ForEach([Catalogue.home, .series, .films, .popular, .games, .languages]) { item in
                        row(item)
                    }
                }
                Section("Library") { row(.library) }
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, 34)
            .scrollContentBackground(.hidden)

            HStack {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("iNetflix settings (⌘,)")
                Spacer()
            }
            .padding(.horizontal, 21).padding(.vertical, 16)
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
        HStack(spacing: 10) {
            Image(systemName: destination.symbol)
                .symbolVariant(selection.wrappedValue == destination ? .fill : .none)
                .font(.system(size: 15))
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(destination.name).font(.system(size: 14, weight: .medium))
        }
        .frame(minHeight: 30)
        .tag(destination)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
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
            if term.isEmpty {
                Text("⌘F").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            } else {
                Button("Clear search", systemImage: "xmark.circle.fill") {
                    term = ""
                    searching = true
                }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(.primary.opacity(0.07), in: Capsule())
        .overlay {
            if searching { Capsule().strokeBorder(.tint, lineWidth: 2) }
        }
    }
}

struct NavigationCommands: Commands {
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
            Toggle("Keep on Top", isOn: $controls.floating)
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Divider()
            Button("Play Test Episode – Our Planet II") { browser.load(Browser.episode) }
        }
    }
}
