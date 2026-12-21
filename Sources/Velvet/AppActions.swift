import Playback
import SwiftUI

enum AppSheet: String, Identifiable {
    case welcome, about, whatsNew, updates, sidebarSettings, title, link, shortcuts, palette, homeSettings, quickAdd, episodes, newCollection, addQueue, languages, bookmark
    var id: String { rawValue }
}

@MainActor
final class AppActions: NSObject, NSApplicationDelegate {
    let history = WatchHistory()
    let session = PlaybackSession()
    weak var browser: Browser?
    weak var controls: WindowControls?

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let browser, !browser.accessLocked, let controls else { return nil }
        let menu = NSMenu()
        func add(_ name: String, _ symbol: String, _ action: Selector) {
            let item = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = self
        }
        if browser.isPlayer, browser.library == nil, browser.failure == nil {
            add("Play or Pause", "playpause", #selector(playPause))
            if browser.canShowInfo && !controls.minimized && browser.sheet == nil {
                add(controls.miniPlayer ? "Exit Mini Player" : "Enter Mini Player", "pip", #selector(mini))
            }
        } else if !history.privateViewing, history.recent != nil {
            add("Continue Watching", "play.circle", #selector(resume))
        }
        add("Search Netflix", "magnifyingglass", #selector(search))
        add("Home", "house", #selector(home))
        return menu
    }

    private func reveal() {
        guard browser?.accessLocked == false else { return }
        NSApp.activate()
        if let window = controls?.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func resume() {
        reveal()
        if let item = history.recent { browser?.resume(item) }
    }
    @objc private func playPause() {
        if controls?.minimized == true { reveal() }
        browser?.transport(.toggle)
    }
    @objc private func mini() { guard browser?.accessLocked == false else { return }; reveal(); controls?.toggleMiniPlayer() }
    @objc private func search() { reveal(); if controls?.miniPlayer == true { controls?.toggleMiniPlayer() }; browser?.showSearch() }
    @objc private func home() { guard browser?.accessLocked == false else { return }; reveal(); if controls?.miniPlayer == true { controls?.toggleMiniPlayer() }; browser?.showLibrary(.home) }

    func applicationWillTerminate(_ notification: Notification) { history.save() }
}

struct LinkSheet: View {
    let open: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @FocusState private var focused: Bool
    private var destination: URL? { NetflixURL.sharedLink(input) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open Netflix Link").font(.title2.bold())
            TextField("https://www.netflix.com/watch/…", text: $input)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Netflix title or episode link")
                .focused($focused)
                .onSubmit(submit)
            Text(input.isEmpty || destination != nil ?
                "Open a Netflix title or episode in this window." :
                "Enter a secure netflix.com link to a title or episode.")
                .foregroundStyle(.secondary)
                .font(.callout)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(destination == nil)
            }
        }
        .padding(22)
        .frame(width: 420)
        .onAppear { focused = true }
    }

    private func submit() {
        guard let destination else { return }
        dismiss()
        open(destination)
    }
}

struct ShortcutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PlaybackShortcuts.key) private var shortcuts = PlaybackShortcuts()
    @AppStorage("skipBackward") private var backward = 10
    @AppStorage("skipForward") private var forward = 10
    private var playback: [(String, String)] {
        [
            ("Play or pause", "Space"),
            ("Back \(SkipInterval.valid(backward))s / forward \(SkipInterval.valid(forward))s", "←  →"),
            ("Volume", "↓  ↑"), ("Mute", "M"), ("Full screen", "F"),
            ("Cinema Mode", shortcuts.label(.cinema)), ("Mini Player", shortcuts.label(.mini)),
            ("Playback information", "⌘I"), ("Immersive playback", "⇧⌘I"),
            ("Episodes", "⌘E"), ("Add bookmark", "⌘B"),
            ("Smart Replay", shortcuts.label(.replay)), ("Private Viewing", shortcuts.label(.privateViewing)),
            ("Audio & subtitles", shortcuts.label(.languages)), ("Toggle subtitles", shortcuts.label(.subtitles))
        ]
    }
    private let window = [
        ("Universal Search", "⌘K"), ("Home", "⌘0"), ("Search", "⌘F"), ("Open Netflix link", "⌘L"), ("Go to section", "⌘1–7"),
        ("Back or forward", "⌘[  ⌘]"), ("Reload", "⌘R"), ("Keep on top", "⇧⌘T"),
        ("Minimize", "⌘M"), ("Settings", "⌘,")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Keyboard Shortcuts").font(.title2.bold())
            HStack(alignment: .top, spacing: 20) {
                column("Playback", items: playback)
                Divider()
                column("Window", items: window)
            }
            HStack {
                Text("Focus the video to use single-key shortcuts.").foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand { dismiss() }
    }

    private func column(_ name: String, items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.headline)
            ForEach(items, id: \.0) { item in
                HStack {
                    Text(item.0)
                    Spacer()
                    Text(item.1).font(.callout.weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
