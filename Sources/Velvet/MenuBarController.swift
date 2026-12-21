import AppKit
import SwiftUI

enum MenuBarVisibility: String, CaseIterable {
    case off = "Off"
    case playing = "While playing"
    case player = "While a title is open"

    func shows(player active: Bool, playing: Bool) -> Bool {
        active && (self == .player || (self == .playing && playing))
    }
}

extension SkipInterval {
    static func icon(_ seconds: Int, forward: Bool) -> String {
        (forward ? "goforward." : "gobackward.") + String(valid(seconds))
    }
}

@MainActor
final class MenuBarController: NSObject, ObservableObject, NSPopoverDelegate {
    private var item: NSStatusItem?
    private let popover = NSPopover()
    @Published private(set) var enabled = false
    @Published private(set) var showing = false

    func update(visible: Bool, browser: Browser, controls: WindowControls, history: WatchHistory, session: PlaybackSession) {
        enabled = visible
        // Keep the popover available for resume after its own Pause button.
        if !visible {
            if !popover.isShown || !browser.canShowInfo { remove() }
            return
        }
        guard item == nil else { return }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = statusItem
        let image = NSImage(systemSymbolName: "play.rectangle.fill", accessibilityDescription: "Velvet")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = "Velvet playback controls"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView:
            MenuBarPlayer(browser: browser, controls: controls, history: history, session: session,
                          close: { [weak self] in self?.popover.performClose(nil) }))
    }

    @objc func toggle() {
        guard let button = item?.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }

    func popoverDidShow(_ notification: Notification) {
        showing = true
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        showing = false
        if !enabled { remove() }
    }

    func remove() {
        if enabled { enabled = false }
        if showing { showing = false }
        popover.delegate = nil
        popover.close()
        popover.contentViewController = nil
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }
}

private struct MenuBarPlayer: View {
    @ObservedObject var browser: Browser
    @ObservedObject var controls: WindowControls
    @ObservedObject var history: WatchHistory
    @ObservedObject var session: PlaybackSession
    let close: () -> Void
    @AppStorage("skipBackward") private var backward = 10
    @AppStorage("skipForward") private var forward = 10
    @AppStorage("appearance") private var appearance = Appearance.dark
    @State private var preview: Double?

    var body: some View {
        let reading = session.reading
        let privateMode = history.privateViewing
        let playing = reading.playingVideo || reading.state == "Buffering"
        let current = browser.requestedPath ?? ""
        let item = history.titles.first { $0.id == current }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if !privateMode {
                    TitleArt(url: item?.artwork ?? session.artwork).frame(width: 92, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 4) {
                    if privateMode { Label("Private Viewing", systemImage: "eye.slash.fill").font(.headline) }
                    else {
                        Text(session.title ?? item?.name ?? "Netflix").font(.headline)
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                    Text([reading.toolbarQuality, reading.state].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if let time = PlaybackTimeline(reading) {
                ProgressView(value: time.position, total: time.duration).controlSize(.small)
                HStack {
                    Text(time.timestamp(time.position))
                    Spacer()
                    Text("\(time.timestamp(time.duration - time.position)) left")
                }.font(.caption).monospacedDigit().foregroundStyle(.secondary).padding(.top, -10)
            }
            HStack(spacing: 24) {
                Spacer()
                Button("Back \(SkipInterval.valid(backward)) seconds", systemImage: SkipInterval.icon(backward, forward: false)) {
                    browser.transport(.backward)
                }
                Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
                    browser.transport(.toggle)
                }.font(.largeTitle).frame(width: 40)
                Button("Forward \(SkipInterval.valid(forward)) seconds", systemImage: SkipInterval.icon(forward, forward: true)) {
                    browser.transport(.forward)
                }
                Spacer()
            }.buttonStyle(.plain).labelStyle(.iconOnly).font(.title2)
            HStack {
                Button("Mute or Unmute", systemImage: session.volumePercent == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                    browser.transport(.mute)
                }.buttonStyle(.plain).labelStyle(.iconOnly).frame(width: 22)
                Slider(value: Binding(get: { preview ?? Double(session.volumePercent ?? 0) / 100 }, set: {
                    preview = $0
                    browser.setVolume($0)
                }), in: 0...1, onEditingChanged: { if !$0 { preview = nil } })
                .accessibilityLabel("Volume").disabled(session.volumePercent == nil)
            }
            if !privateMode, let next = history.personal.next(after: current) {
                Divider()
                Text("Up Next").font(.caption).foregroundStyle(.secondary)
                Text(next.name).fontWeight(.medium).lineLimit(2).padding(.top, -10)
            }
            Divider()
            HStack {
                Button(controls.miniPlayer ? "Exit Mini Player" : "Mini Player",
                       systemImage: controls.miniPlayer ? "pip.exit" : "pip.enter") {
                    reveal()
                    controls.toggleMiniPlayer()
                }.disabled(controls.minimized || browser.sheet != nil)
                Spacer()
                Button("Show Velvet", action: reveal)
            }
        }
        .disabled(!browser.canShowInfo || browser.loading || session.system.isLocked)
        .padding(16).frame(width: 330).fixedSize(horizontal: false, vertical: true)
        .background(appearance == .oled ? Color.black : Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(appearance.colorScheme)
        .tint(.red)
    }

    private func reveal() {
        close()
        NSApp.activate()
        if controls.minimized { controls.window?.deminiaturize(nil) }
        controls.window?.makeKeyAndOrderFront(nil)
    }
}
