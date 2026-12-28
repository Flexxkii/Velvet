import Playback
import SwiftUI
import WebKit

struct DiscoverRow: Decodable, Equatable {
    let name: String
    let items: [Card]

    struct Card: Decodable, Equatable {
        let path: String
        let name: String
        let artwork: String
        var item: SavedTitle? {
            let item = SavedTitle(path: path, name: name, artwork: RecentTitle.imageURL(artwork))
            return item.valid ? item : nil
        }
    }

    static func decode(_ text: String) -> [Self] {
        guard text.utf8.count <= 1_000_000,
              let rows = try? JSONDecoder().decode([Self].self, from: Data(text.utf8)) else { return [] }
        return rows.filter { !$0.name.isEmpty && $0.items.contains { $0.item != nil } }
    }
}

struct PreviewRequest: Identifiable {
    let id = UUID()
    let item: SavedTitle
    let profile: String
    var play: Bool

    var url: URL {
        Catalogue.home.url.appending(queryItems: [URLQueryItem(name: "jbv", value: String(item.path.dropFirst(7)))])
    }
}

struct PreviewInfo: Decodable {
    let description, year, length, maturity, artwork, season, watchPath: String
    let formats: [String]
    var genres: [String]? = nil
    var format: String? = nil
    let canChoose, canPlay, resume: Bool
    let episodes: [Episode]
    struct Episode: Decodable, Identifiable {
        let number, title, summary, path, artwork, length: String
        let progress: Double?
        var available: Bool? = nil
        var reference: EpisodeReference { EpisodeReference(season: "", number: number, title: title) }
        var id: String { path + "#" + reference.id }
    }
    var metadata: String { [year, maturity, length].filter { !$0.isEmpty }.joined(separator: "   ·   ") }
}

struct CataloguePlayback {
    let id: String
    let profile: String
    let path: String
    let season: SeasonProgress?
    var confirmed = true
    var document: Int?
    let token = UUID()
    let expires = ContinuousClock.now + .seconds(25)

    static func pending(_ request: PreviewRequest) -> Self {
        Self(id: request.item.id, profile: request.profile, path: "", season: nil, confirmed: false)
    }

    func matches(path: String, profile: String?, document: Int) -> Bool {
        confirmed && self.path == path && self.profile == profile && NetflixURL.isWatchPath(path) &&
            (self.document == nil || self.document == document) && ContinuousClock.now < expires
    }

    var destination: URL? {
        guard confirmed else { return nil }
        let item = SavedTitle(path: path, name: "Netflix")
        return item.valid && !item.catalogue ? item.url : nil
    }
}

extension PreviewInfo {
    func selectedEpisode(_ id: String) -> Episode? {
        let matches = episodes.filter { $0.id == id }
        guard matches.count == 1, let episode = matches.first, episode.available != false else { return nil }
        return episode
    }

    // A changed picker label can precede replacement of the old rows. Reject
    // unchanged and partially replaced lists, even if they look stable.
    func refreshed(after previous: PreviewInfo, choosing name: String) -> Bool {
        guard season == name, !episodes.isEmpty else { return false }
        let paths = Set(previous.episodes.map(\.path).filter { !$0.isEmpty })
        let labels = Set(previous.episodes.map(\.reference.id))
        let linkless = Set(previous.episodes.filter { $0.path.isEmpty }.map(\.reference.id))
        return episodes.allSatisfy {
            $0.path.isEmpty ? !labels.contains($0.reference.id) :
                !paths.contains($0.path) && !linkless.contains($0.reference.id)
        }
    }

    // Both the progress bar and saved season metadata require a unique match
    // in both directions. Never infer a season from a matching title suffix.
    func historyMatch(_ episode: Episode, for item: SavedTitle, titles: [RecentTitle]) -> RecentTitle? {
        guard episode.available != false else { return nil }
        let matches: [RecentTitle]
        if !episode.path.isEmpty {
            guard episodes.filter({ $0.path == episode.path }).count == 1 else { return nil }
            matches = titles.filter { $0.id == episode.path }
        } else {
            guard !season.isEmpty, episode.reference.valid,
                  episodes.filter({ $0.reference == episode.reference }).count == 1 else { return nil }
            let full = [item.name, season, "E" + episode.number, episode.title].joined(separator: " · ")
            let short = [item.name, "E" + episode.number, episode.title].joined(separator: " · ")
            matches = titles.filter { title in
                guard !episodes.contains(where: { $0.path == title.id }) else { return false }
                if let known = title.seasonInfo {
                    return known.name == season && (title.name == full || title.name == short)
                }
                return title.name == full
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    func watchedFraction(_ episode: Episode, for item: SavedTitle, titles: [RecentTitle]) -> Double? {
        guard let title = historyMatch(episode, for: item, titles: titles) else { return episode.progress }
        return title.completed == true ? 1 : title.point.position / title.point.duration
    }

    func progress(at index: Int, for item: SavedTitle, playing path: String) -> SeasonProgress {
        let next = episodes.dropFirst(index + 1).first.flatMap { ep -> SavedTitle? in
            guard selectedEpisode(ep.id) != nil else { return nil }
            let name = [item.name, season, "E\(ep.number)", ep.title].filter { !$0.isEmpty }.joined(separator: " · ")
            var saved = SavedTitle(path: ep.path.isEmpty ? path : ep.path, name: String(name.prefix(512)),
                                   artwork: RecentTitle.imageURL(ep.artwork) ?? item.artwork)
            if ep.path.isEmpty {
                saved.episode = EpisodeReference(season: season, number: ep.number, title: ep.title)
            }
            return saved.valid && saved.id != path ? saved : nil
        }
        return SeasonProgress(name: season, index: index + 1, total: episodes.count, next: next)
    }

    func playback(request: PreviewRequest, path: String, episode: Episode?,
                  currentMenu: EpisodeReadout? = nil, document: Int? = nil) -> CataloguePlayback {
        let pending = CataloguePlayback.pending(request)
        guard NetflixURL.isWatchPath(path) else { return pending }
        let index: Int?
        if let episode {
            guard let row = selectedEpisode(episode.id) else { return pending }
            if row.path.isEmpty {
                let reference = EpisodeReference(season: season, number: row.number, title: row.title)
                guard document != nil,
                      !episodes.contains(where: { $0.path == path }),
                      episodes.filter({ $0.reference == row.reference }).count == 1,
                      reference.confirmsCurrent(in: currentMenu, path: path) else { return pending }
            } else if row.path != path { return pending }
            index = episodes.firstIndex { $0.id == row.id }
        } else {
            guard canPlay, watchPath == path else { return pending }
            let matches = episodes.indices.filter { episodes[$0].available != false && episodes[$0].path == path }
            index = matches.count == 1 ? matches.first : nil
        }
        return CataloguePlayback(id: request.item.id, profile: request.profile, path: path,
                                 season: index.map { progress(at: $0, for: request.item, playing: path) },
                                 document: document)
    }
}

extension Browser {
    func preview(_ item: SavedTitle, history: WatchHistory, play: Bool = false) {
        guard item.valid, item.catalogue, let profile = history.profileKey, !accessLocked else { return }
        let request = PreviewRequest(item: item, profile: profile, play: play)
        if (isPlayer && play) || url?.host != "www.netflix.com" {
            let origin = library ?? .home
            load(Self.home)
            showLibrary(origin)
        }
        previewRequest = request
        sheet = .title
    }

    func openNative(_ page: Catalogue) {
        guard !accessLocked else { return }
        if library == nil { showLibrary(.home) }
        guard library == .home else { return }
        webView.load(URLRequest(url: page.url))
    }

    func discover(_ request: PreviewRequest, action: String, season: String = "",
                  selection: String = "", number: String = "") async -> String? {
        guard !Task.isCancelled, !accessLocked, !loading, sheet == .title,
              previewRequest?.id == request.id, !isPlayer else { return nil }
        return try? await webView.callAsyncJavaScript(DiscoveryReadout.preview, arguments: [
            "action": action, "expected": request.item.path, "season": season, "selection": selection, "number": number
        ], in: nil, contentWorld: .defaultClient) as? String
    }

    func finishPreview(_ request: PreviewRequest) {
        guard previewRequest?.id == request.id else { return }
        previewRequest = nil
        if !isPlayer && !loading {
            webView.callAsyncJavaScript(DiscoveryReadout.preview, arguments: [
                "action": "close", "expected": request.item.path
            ], in: nil, in: .defaultClient, completionHandler: nil)
        }
    }
}

struct DiscoveryShelves: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    @AppStorage("shelfSize") private var size = ShelfSize.standard
    @AppStorage("stackShelves") private var stacked = false
    @State private var fresh: [DiscoverRow]?
    private var rows: [DiscoverRow] { fresh ?? browser.homeState.rows(for: history.profileKey) }
    @State private var checking = true
    @State private var revision = 0

    private struct Source: Equatable {
        let url: URL?
        let document: Int
        let revision: Int
        let profile: String?
        let paused: Bool
    }
    private var source: Source {
        .init(url: browser.url, document: browser.document, revision: revision, profile: history.profileKey,
              paused: browser.loading || browser.sheet != nil || browser.accessLocked)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Discover").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if browser.isPlayer {
                    Label("Saved this session", systemImage: "rectangle.stack").foregroundStyle(.secondary)
                } else {
                    Menu {
                        ForEach([Catalogue.home, .series, .films, .popular]) { page in
                            Button(page == .home ? "For You" : page.name) { browser.openNative(page) }
                        }
                    } label: {
                        Text(Catalogue(url: browser.url) == .home ? "For You" : Catalogue(url: browser.url)?.name ?? "Netflix")
                    }.fixedSize().accessibilityLabel("Netflix category")
                    Button("Refresh recommendations", systemImage: "arrow.clockwise") {
                        if Catalogue.query(in: browser.url) != nil { browser.openNative(.home) }
                        else { revision += 1 }
                    }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Refresh recommendations")
                }
            }
            if rows.isEmpty {
                if checking && !browser.isPlayer && browser.failure == nil { ShelfPlaceholder(size: size) }
                else {
                    HStack {
                        Text(browser.isPlayer ? "No recommendations saved yet. Loading Netflix will leave this video." : browser.failure ?? "No title rows available from this page.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Load Catalogue") { browser.openNative(.home) }
                    }
                }
            }
            if browser.failure != nil && !rows.isEmpty {
                Label("Showing saved recommendations. Reconnect to refresh.", systemImage: "wifi.slash")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                VStack(alignment: .leading, spacing: 9) {
                    Text(row.name).font(.title3.bold()).accessibilityAddTraits(.isHeader).lineLimit(2)
                    if stacked {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: size.width), spacing: 14)], alignment: .leading, spacing: 16) {
                            cards(row)
                        }
                    } else {
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 14) { cards(row) }
                                .padding(.vertical, 4)
                                .background(ShelfAnchor(store: browser.homeState, row: "discover-\(index)-\(row.name)",
                                                        profile: history.profileKey))
                                .scrollTargetLayout()
                        }.scrollIndicators(.automatic).scrollTargetBehavior(.viewAligned)
                    }
                }
            }
        }
        .task(id: source) { [source] in
            guard !source.paused, let profile = source.profile, !browser.isPlayer, browser.failure == nil else { return }
            if Catalogue.query(in: source.url) != nil {
                // A search result page must not replace the viewer’s personalized shelves.
                checking = false
                return
            }
            checking = true
            for attempt in 0..<7 {
                let text = try? await browser.webView.callAsyncJavaScript(DiscoveryReadout.rows, arguments: [:],
                    in: nil, contentWorld: .defaultClient) as? String
                guard !Task.isCancelled, self.source == source else { return }
                let results = DiscoverRow.decode(text ?? "")
                if !results.isEmpty {
                    browser.homeState.store(results, profile: profile)
                    fresh = results
                    if attempt > 0 && results.flatMap(\.items).contains(where: { !$0.artwork.isEmpty }) { break }
                } else if attempt == 6 && browser.failure == nil { fresh = [] }
                do { try await Task.sleep(for: .milliseconds(520)) } catch { return }
            }
            checking = false
        }
    }

    private func cards(_ row: DiscoverRow) -> some View {
        ForEach(row.items.compactMap(\.item)) { item in
            DiscoverCard(browser: browser, history: history, item: item, size: size)
        }
    }
}

struct ShelfPlaceholder: View {
    let size: ShelfSize
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView("Loading Netflix…").controlSize(.small)
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ForEach(0..<6, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 9).fill(.quaternary)
                            .frame(width: size.width, height: size.height)
                    }
                }
            }.scrollDisabled(true).accessibilityHidden(true)
        }
    }
}

private struct DiscoverCard: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    let item: SavedTitle
    let size: ShelfSize
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var favourite: Bool { history.personal.favourites.contains { $0.id == item.id } }
    private var queued: Bool { history.personal.queue.contains { $0.id == item.id } }

    private func open(play: Bool) {
        if item.catalogue { browser.preview(item, history: history, play: play) }
        else { history.play(item, in: browser) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open(play: false) } label: {
                TitleArt(url: item.artwork).frame(width: size.width, height: size.height)
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.catalogue ? "Details for" : "Play") \(item.name)")
            .overlay(alignment: .bottomLeading) {
                if hovering {
                    HStack(spacing: 10) {
                        Button("Play \(item.name)", systemImage: "play.fill") { open(play: true) }
                        Button(favourite ? "Remove favourite" : "Favourite", systemImage: favourite ? "heart.fill" : "heart") {
                            history.toggle(item, in: .favourites)
                        }
                        Button(queued ? "Remove from Up Next" : "Add to Up Next", systemImage: queued ? "checkmark" : "plus") {
                            history.toggle(item, in: .queue)
                        }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).font(.headline)
                    .padding(.horizontal, 12).padding(.vertical, 8).background(.regularMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark).padding(8)
                }
            }
            HStack(alignment: .top, spacing: 5) {
                Text(item.name).font(.headline).lineLimit(2)
                Spacer(minLength: 0)
                Menu { actions } label: {
                    Label("Options for \(item.name)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }.frame(width: size.width, alignment: .leading)
        .onHover { hovering = $0 }.animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: hovering)
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Play", systemImage: "play.fill") { open(play: true) }
        if item.catalogue { Button("Details…", systemImage: "info.circle") { open(play: false) } }
        LibraryActions(history: history, item: item)
    }
}
