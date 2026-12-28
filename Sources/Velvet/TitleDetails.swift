import Playback
import SwiftUI
import WebKit

struct TitleDetails: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    let request: PreviewRequest
    @AppStorage("hideSpoilers") private var hideSpoilers = false
    @State private var details: PreviewInfo?
    @State private var choices: [String] = []
    @State private var busy = true
    @State private var message: String?
    @State private var operation = Operation.open
    @State private var attempt = 0
    @State private var handedOff = false
    @Environment(\.dismiss) private var dismiss

    private enum Operation: Equatable {
        case open, seasons, season(String), play, episode(String)
    }

    private var valid: Bool {
        !Task.isCancelled && browser.previewRequest?.id == request.id && browser.sheet == .title &&
        history.profileKey == request.profile && !browser.accessLocked
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Show in Netflix", systemImage: "rectangle.stack") {
                    handedOff = true
                    browser.sheet = nil
                    browser.load(request.url)
                }.disabled(!valid)
            }.padding(.horizontal, 18).padding(.vertical, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    banner
                    if let message {
                        Label(message, systemImage: "info.circle").foregroundStyle(.secondary)
                    }
                    if let details {
                        if !details.description.isEmpty {
                            Text(details.description).font(.body).lineSpacing(3).textSelection(.enabled)
                        }
                        if !browser.isPlayer && (!details.episodes.isEmpty || details.canChoose) {
                            Divider()
                            episodeList(details)
                        }
                    } else if busy { ProgressView("Opening details…").frame(maxWidth: .infinity) }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
            .privacyCurtain(history.profileKey != request.profile)
        }
        .frame(width: 660, height: 548)
        .task(id: attempt) { await perform(operation) }
        .onChange(of: history.profileKey) {
            if let key = history.profileKey, key != request.profile { dismiss() }
        }
        .onDisappear {
            if handedOff { browser.previewRequest = nil }
            else { browser.finishPreview(request) }
        }
    }

    private var banner: some View {
        let item = request.item
        let image = RecentTitle.imageURL(details?.artwork) ?? item.artwork
        let favourite = history.personal.favourites.contains { $0.id == item.id }
        let queued = history.personal.queue.contains { $0.id == item.id }
        return ZStack(alignment: .bottomLeading) {
            TitleArt(url: image, maxPixelSize: 1320)
            LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(item.name).font(.system(size: 30, weight: .bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                if let info = details {
                    HStack(spacing: 8) {
                        if !info.metadata.isEmpty { Text(info.metadata).font(.headline) }
                        ForEach(info.formats.prefix(5), id: \.self) { format in
                            Text(format).font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 3)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.7)))
                        }
                    }
                }
                HStack {
                    if browser.isPlayer {
                        Button("Open & Play", systemImage: "play.fill") {
                            guard valid else { return }
                            run(.play)
                        }.buttonStyle(.borderedProminent).tint(.red).disabled(busy)
                    } else if details?.canPlay == true {
                        Button(details?.resume == true ? "Resume" : "Play", systemImage: "play.fill") { run(.play) }
                            .buttonStyle(.borderedProminent).tint(.red).disabled(busy)
                    }
                    Button(favourite ? "Favourited" : "Favourite", systemImage: favourite ? "heart.fill" : "heart") {
                        history.toggle(item, in: .favourites)
                    }
                    Button(queued ? "Queued" : "Up Next", systemImage: queued ? "checkmark" : "plus") {
                        history.toggle(item, in: .queue)
                    }
                    Menu("More", systemImage: "ellipsis") {
                        LibraryActions(history: history, item: item)
                    }.fixedSize()
                }.controlSize(.large).disabled(!valid)
            }.foregroundStyle(.white).padding(20)
        }.frame(minHeight: 230).environment(\.colorScheme, .dark).clipShape(RoundedRectangle(cornerRadius: 13))
    }

    private func episodeList(_ info: PreviewInfo) -> some View {
        let played = info.episodes.compactMap { episodeProgress($0, info) }.filter { $0 >= 0.95 }.count
        let rowsByID = Dictionary(grouping: info.episodes, by: \.id)
        return LazyVStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Episodes").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if played > 0 { Text("\(played) of \(info.episodes.count) watched").foregroundStyle(.secondary) }
                Spacer()
                if info.canChoose {
                    Button(info.season.isEmpty ? "Seasons" : info.season, systemImage: "chevron.down") { run(.seasons) }
                } else if !info.season.isEmpty { Text(info.season) }
            }
            if !choices.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))]) {
                    ForEach(choices, id: \.self) { season in
                        Button(season) { run(.season(season)) }
                    }
                }
            }
            ForEach(Array(info.episodes.enumerated()), id: \.offset) { _, ep in
                Button { run(.episode(ep.id)) } label: {
                    HStack(alignment: .center, spacing: 14) {
                        TitleArt(url: hideSpoilers ? nil : (RecentTitle.imageURL(ep.artwork) ?? request.item.artwork), symbol: "eye.slash")
                            .frame(width: 128, height: 72)
                            .overlay(alignment: .bottom) {
                                if let value = episodeProgress(ep, info) {
                                    ProgressView(value: value).padding(6).accessibilityHidden(true)
                                }
                            }.clipShape(RoundedRectangle(cornerRadius: 7))
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("\(ep.number). \(ep.title)").font(.headline).lineLimit(2)
                                Spacer()
                                Text(ep.length).foregroundStyle(.secondary)
                            }
                            if !hideSpoilers && !ep.summary.isEmpty { Text(ep.summary).foregroundStyle(.secondary).lineLimit(3) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "play.circle").font(.title2).foregroundStyle(.secondary)
                    }.padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Play episode \(ep.number), \(ep.title)")
                    .disabled(ep.available == false || rowsByID[ep.id]?.count != 1)
                Divider()
            }
        }.disabled(busy || !valid)
    }

    private func episodeProgress(_ episode: PreviewInfo.Episode, _ info: PreviewInfo) -> Double? {
        info.watchedFraction(episode, for: request.item, titles: history.titles)
    }

    private func run(_ value: Operation) {
        guard !busy && valid else { return }
        busy = true
        operation = value
        attempt += 1
    }

    private func perform(_ action: Operation) async {
        defer { if !Task.isCancelled { busy = false } }
        message = nil
        if browser.isPlayer && !request.play {
            if action == .play, valid {
                let origin = browser.library ?? .home
                browser.load(Browser.home)
                browser.showLibrary(origin)
                for _ in 0..<90 {
                    if Task.isCancelled || browser.sheet != .title { return }
                    if valid && !browser.loading && !browser.isPlayer { break }
                    try? await Task.sleep(for: .milliseconds(150))
                }
                guard valid, !browser.isPlayer else { message = "Return to Netflix to confirm your profile."; return }
                await perform(.open)
                if valid, details?.canPlay == true { await play() }
            } else {
                details = browser.homeState.preview(request)
                message = "You can queue this title while watching. Opening it in Netflix will leave the current video."
            }
            return
        }
        switch action {
        case .open:
            for _ in 0..<90 {
                if valid && !browser.loading { break }
                if Task.isCancelled { return }
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard valid else { message = "Return to Netflix to confirm your profile."; return }
            let response = await browser.discover(request, action: "open")
            if response == "missing" && valid {
                browser.webView.load(URLRequest(url: request.url))
            }
            await readDetails()
            if request.play && details?.canPlay == true && valid { await play() }
        case .seasons:
            if let result = await browser.discover(request, action: "seasons"), valid,
               let values = try? JSONDecoder().decode([String].self, from: Data(result.utf8)), !values.isEmpty {
                choices = values
            } else { message = "Use Show in Netflix to choose another season." }
        case .season(let value):
            choices = []
            guard let prior = details, prior.season != value else { return }
            details = nil
            guard await browser.discover(request, action: "season", selection: value) == "changed", valid else {
                message = "The season list changed. Reopen this title to refresh it."
                return
            }
            await readDetails(change: (prior, value))
        case .play: await play()
        case .episode(let id):
            guard let ep = details?.selectedEpisode(id) else { return }
            await play(ep)
        }
    }

    private func readDetails(change: (prior: PreviewInfo, season: String)? = nil) async {
        var previous: String?
        for attempt in 0..<36 {
            guard !Task.isCancelled, browser.sheet == .title else { return }
            if valid, let text = await browser.discover(request, action: "read"), valid,
               let result = try? JSONDecoder().decode(PreviewInfo.self, from: Data(text.utf8)),
               change.map({ result.refreshed(after: $0.prior, choosing: $0.season) }) ?? true {
                if change != nil && previous != text {
                    previous = text
                    try? await Task.sleep(for: .milliseconds(230))
                    continue
                }
                details = result
                browser.search.annotate(request.item, details: result)
                browser.homeState.storePreview(result, request: request)
                // Still verify a stable listing before Play, but avoid waiting
                // for optional artwork and descriptions on an explicit request.
                let playable = request.play && change == nil && result.canPlay && !result.watchPath.isEmpty
                if previous == text {
                    rememberSeason(result)
                    if playable || (result.canPlay && (!result.description.isEmpty || !result.episodes.isEmpty)) { return }
                    if attempt >= 5 && !result.episodes.isEmpty { break }
                }
                previous = text
                if playable {
                    try? await Task.sleep(for: .milliseconds(50))
                    continue
                }
            } else { previous = nil }
            try? await Task.sleep(for: .milliseconds(230))
        }
        if details == nil || details?.canPlay != true {
            message = "Netflix didn’t expose all controls for this title. Choose Show in Netflix for the full listing."
        }
    }

    // Only attach a season to a known episode when its URL or its full
    // series and episode labels identify exactly one entry in this list.
    private func rememberSeason(_ info: PreviewInfo) {
        guard valid, !history.privateViewing, !info.episodes.isEmpty else { return }
        let titles = history.titles
        for (index, episode) in info.episodes.enumerated() {
            if let title = info.historyMatch(episode, for: request.item, titles: titles) {
                history.rememberSeason(info.progress(at: index, for: request.item, playing: title.id), path: title.id)
            }
        }
    }

    private func play(_ episode: PreviewInfo.Episode? = nil) async {
        guard valid, let details else { return }
        guard let text = await browser.discover(request, action: "read"), valid,
              let verified = try? JSONDecoder().decode(PreviewInfo.self, from: Data(text.utf8)),
              verified.season == details.season, verified.watchPath == details.watchPath,
              episode.map({ verified.selectedEpisode($0.id) != nil }) ?? verified.canPlay
        else {
            message = "This Netflix listing has changed. Reopen the title to refresh it."
            return
        }
        let expected = episode?.path ?? verified.watchPath
        // Let Netflix perform its own player handoff. A direct URL load while
        // the catalogue is suspended can leave its startup poster in place.
        await browser.preparePreviewPlayback()
        guard valid else { return }
        if !expected.isEmpty {
            let target = verified.playback(request: request, path: expected, episode: episode)
            guard target.destination != nil else { message = "Use Show in Netflix to start this title."; return }
            handedOff = true
            browser.playAfterDismissal(target, history: history)
            return
        }
        // A button click can race an unrelated navigation. Reserve this
        // handoff before the player starts producing playback samples.
        let pending = CataloguePlayback.pending(request)
        let sourceDocument = browser.document
        browser.cataloguePlayback = pending
        defer {
            if browser.cataloguePlayback?.token == pending.token, !browser.isPlayer, !browser.loading {
                browser.cataloguePlayback = nil
            }
        }
        guard await browser.discover(request, action: episode == nil ? "play" : "episode",
                                     season: details.season, selection: episode?.title ?? "", number: episode?.number ?? "") == "selected"
        else { message = "Choose Show in Netflix to start playback."; return }
        for _ in 0..<40 {
            guard valid, browser.cataloguePlayback?.token == pending.token else { return }
            if let path = browser.requestedPath, browser.isPlayer {
                if episode != nil {
                    for _ in 0..<40 {
                        guard valid, browser.cataloguePlayback?.token == pending.token else { return }
                        if !browser.loading || browser.requestedPath != path { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
                let document = browser.document
                func ready() -> Bool {
                    valid && browser.cataloguePlayback?.token == pending.token && !browser.loading &&
                        browser.document == document && (document == sourceDocument || document == sourceDocument + 1) &&
                        browser.requestedPath == path && browser.webView.url?.path == path && browser.canShowInfo
                }
                if episode != nil, ready() {
                    let menu = await browser.currentEpisodeMenu(path: path, while: ready)
                    guard valid, browser.cataloguePlayback?.token == pending.token else { return }
                    if ready() {
                        browser.cataloguePlayback = verified.playback(request: request, path: path,
                            episode: episode, currentMenu: menu, document: document)
                    }
                }
                guard valid else { return }
                handedOff = true
                browser.sheet = nil
                if browser.cataloguePlayback?.confirmed == false, !history.privateViewing,
                   history.personal.queue.contains(where: { $0.id == request.item.id }) {
                    browser.showNotice("Couldn’t confirm the title. It remains in Up Next.")
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        message = "Netflix may need your attention. Choose Show in Netflix to continue."
    }
}
