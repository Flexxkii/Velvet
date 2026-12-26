import Playback
import SwiftUI
import WebKit

/// The sheet borrows the current player. It never navigates the web view or
/// keeps episode data after the sheet closes.
struct EpisodeNavigator: View {
    @ObservedObject var browser: Browser
    @ObservedObject var session: PlaybackSession
    @ObservedObject var history: WatchHistory
    @Environment(\.dismiss) private var dismiss
    @State private var token = UUID().uuidString
    @State private var document: Int
    @State private var path: String
    @State private var profileKey: String?
    @State private var fullscreen: WKWebView.FullscreenState
    @State private var menu: EpisodeReadout?
    @State private var request: Request? = .open
    @State private var wasPaused = false
    @State private var failed = false

    private enum Request: Equatable {
        case open, seasons, season(String), play(EpisodeReadout.Episode), previous, next, netflix
    }

    init(browser: Browser, session: PlaybackSession, history: WatchHistory) {
        self.browser = browser
        self.session = session
        self.history = history
        _path = State(initialValue: browser.url?.path ?? "")
        _document = State(initialValue: browser.document)
        _profileKey = State(initialValue: history.profileKey)
        _fullscreen = State(initialValue: browser.fullscreenState)
    }

    private var valid: Bool {
        browser.sheet == .episodes && browser.canShowEpisodes && browser.fullscreenState == fullscreen &&
            browser.document == document && history.profileKey == profileKey && browser.episodeRequest == nil &&
            browser.url?.path == path && browser.webView.url == browser.url
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(menu?.choosingSeason == true ? "Seasons" : "Episodes").font(.title2.bold())
                    if let title = session.title {
                        Text(title).foregroundStyle(.secondary).lineLimit(1).help(title)
                    }
                }
                Spacer()
                if let menu, menu.hasSeasonList {
                    if !menu.choosingSeason {
                        Text(menu.season).font(.headline)
                        Button("Seasons", systemImage: "list.bullet") { request = .seasons }
                            .disabled(request != nil || failed)
                    }
                } else if let menu, menu.seasons.count > 1 {
                    Picker("Season", selection: Binding(get: { menu.season }, set: { request = .season($0) })) {
                        ForEach(menu.seasons, id: \.self) { Text($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200, alignment: .trailing)
                    .disabled(request != nil || failed)
                } else if let season = menu?.season, !season.isEmpty {
                    Text(season).font(.headline).lineLimit(1).help(season)
                }
            }
            .padding(20)
            Divider()
            Group {
                if request != nil {
                    ProgressView(request == .seasons ? "Loading seasons…" : "Loading episodes…")
                } else if let menu, menu.choosingSeason, !failed {
                    List(menu.seasons, id: \.self) { name in
                        Button {
                            request = .season(name)
                        } label: {
                            HStack {
                                Text(name).font(.headline)
                                Spacer()
                                if name == menu.season { Text("Current").foregroundStyle(.secondary) }
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.inset)
                } else if let menu, !menu.episodes.isEmpty, !failed {
                    episodes(menu)
                } else {
                    ContentUnavailableView {
                        Label(failed ? "Episodes unavailable" : "No episodes listed", systemImage: "rectangle.stack")
                    } description: {
                        if menu?.available == true {
                            Text("Try again or choose an episode in Netflix’s own menu.")
                        } else {
                            Text("Netflix may not offer an episode list for this title.")
                        }
                    } actions: {
                        Button("Try Again") { request = .open }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                Button("Previous", systemImage: "backward.end.fill") { request = .previous }
                    .disabled(menu?.previous != true || request != nil || failed)
                Button("Next", systemImage: "forward.end.fill") { request = .next }
                    .disabled(menu?.next != true || request != nil || failed)
                Spacer()
                if menu?.available == true {
                    Button("Show in Netflix") { request = .netflix }
                        .disabled(request != nil)
                        .help("Open Netflix’s episode menu in the player")
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 560, height: 420)
        .disabled(!valid)
        .onExitCommand { dismiss() }
        .onChange(of: valid, initial: true) { if !valid { dismiss() } }
        .onChange(of: session.reading.state, initial: true) {
            // In the original window the viewer can keep browsing as playback resumes.
            guard fullscreen == .notInFullscreen else { return }
            if session.reading.state == "Paused" { wasPaused = true }
            if wasPaused && session.reading.playingVideo { dismiss() }
        }
        .task(id: request) {
            if let request { await perform(request) }
        }
        .onDisappear {
            browser.webView.callAsyncJavaScript(EpisodeReadout.close,
                arguments: ["token": token], in: nil, in: .defaultClient, completionHandler: nil)
        }
    }

    private func episodes(_ menu: EpisodeReadout) -> some View {
        ScrollViewReader { proxy in
            List {
                if menu.episodes.allSatisfy({ !$0.enabled }) {
                    Text("Choose an episode in Netflix’s own menu.").foregroundStyle(.secondary)
                }
                ForEach(menu.episodes) { episode in
                    HStack {
                        if episode.current || !episode.enabled {
                            row(episode)
                        } else {
                            Button { request = .play(episode) } label: { row(episode) }
                                .buttonStyle(.plain)
                        }
                        if history.recognized, episode.enabled || episode.current,
                           let item = savedTitle(for: episode, season: menu.season) {
                            let queued = history.personal.queue.contains { $0.id == item.id }
                            Menu {
                                QueueActions(history: history, item: item)
                            } label: {
                                Label("Queue " + episode.title, systemImage: queued ? "checkmark.circle.fill" : "plus.circle")
                                    .labelStyle(.iconOnly)
                            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .help(queued ? "In Up Next" : "Add to Up Next")
                        }
                    }
                }
            }
            .listStyle(.inset)
            .onAppear {
                if let current = menu.episodes.first(where: \.current) { proxy.scrollTo(current.id, anchor: .center) }
            }
        }
    }

    private func savedTitle(for episode: EpisodeReadout.Episode, season: String) -> SavedTitle? {
        let series = session.title?.components(separatedBy: " · ").first ?? "Netflix"
        let name = [series, season, "E\(episode.number)", episode.title].filter { !$0.isEmpty }.joined(separator: " · ")
        var item = SavedTitle(path: episode.current ? path : episode.watchPath ?? path, name: String(name.prefix(512)),
                              artwork: history.titles.first { $0.id == path }?.artwork)
        if episode.current { item.duration = session.reading.duration }
        else {
            if let minutes = episode.minutes, minutes > 0 { item.duration = Double(minutes) * 60 }
            if episode.watchPath == nil {
                item.episode = EpisodeReference(season: season, number: episode.number, title: episode.title)
            }
        }
        return item.valid ? item : nil
    }

    @AppStorage("hideSpoilers") private var hideSpoilers = false
    private func row(_ episode: EpisodeReadout.Episode) -> some View {
        HStack(spacing: 12) {
            Text(episode.number).monospacedDigit().foregroundStyle(.secondary)
                .frame(minWidth: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title).font(.headline)
                if !hideSpoilers && !episode.summary.isEmpty {
                    Text(episode.summary).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if episode.current {
                Label("Current", systemImage: "film").font(.callout.weight(.medium))
            } else if episode.enabled {
                Image(systemName: "play.circle").imageScale(.large).accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func perform(_ request: Request) async {
        guard !Task.isCancelled else { return }
        guard valid else { dismiss(); return }
        var arguments: [String: Any] = ["token": token, "expectedPath": path,
                                        "fullscreenSheet": fullscreen == .inFullscreen]
        switch request {
        case .open: arguments["action"] = "open"
        case .seasons: arguments["action"] = "seasons"
        case .season(let name):
            arguments["action"] = "season"
            arguments["season"] = name
        case .play(let episode):
            guard menu?.episodes.contains(episode) == true, episode.enabled, !episode.current else {
                failed = true
                self.request = nil
                return
            }
            arguments["action"] = "play"
            arguments["selection"] = episode.id
        case .previous: arguments["action"] = "previous"
        case .next: arguments["action"] = "next"
        case .netflix: arguments["action"] = "netflix"
        }
        let response = try? await browser.webView.callAsyncJavaScript(EpisodeReadout.script,
            arguments: arguments, in: nil, contentWorld: .defaultClient) as? String
        guard !Task.isCancelled, valid else { return }
        if response == "selected" {
            dismiss()
            if fullscreen == .inFullscreen { browser.webView.window?.makeKeyAndOrderFront(nil) }
            return
        }
        if let response, let readout = try? JSONDecoder().decode(EpisodeReadout.self, from: Data(response.utf8)) {
            // A read-only list cannot replace a verified next episode.
            if readout.episodes.contains(where: \.enabled),
               let index = readout.episodes.firstIndex(where: \.current) {
                let next = readout.episodes.dropFirst(index + 1).first.flatMap {
                    $0.enabled ? savedTitle(for: $0, season: readout.season) : nil
                }
                history.rememberSeason(SeasonProgress(name: readout.season, index: index + 1,
                    total: readout.episodes.count, next: next), path: path)
            }
            menu = readout
            failed = false
        } else {
            failed = true
        }
        self.request = nil
    }
}
