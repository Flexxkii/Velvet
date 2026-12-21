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
    let canChoose, canPlay, resume: Bool
    let episodes: [Episode]
    struct Episode: Decodable, Identifiable {
        let number, title, summary, path, artwork, length: String
        let progress: Double?
        var id: String { number + " " + title }
    }
    var metadata: String { [year, maturity, length].filter { !$0.isEmpty }.joined(separator: "   ·   ") }
}

struct CataloguePlayback {
    let id: String
    let profile: String
    let path: String
    let season: SeasonProgress?
    let expires = ContinuousClock.now + .seconds(25)

    var destination: URL? {
        let item = SavedTitle(path: path, name: "Netflix")
        return item.valid && !item.catalogue ? item.url : nil
    }
}

extension PreviewInfo {
    func progress(at index: Int, for item: SavedTitle, playing path: String) -> SeasonProgress {
        let next = episodes.dropFirst(index + 1).first.flatMap { ep -> SavedTitle? in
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

    func playback(request: PreviewRequest, path: String, episode: Episode?) -> CataloguePlayback {
        let index = episodes.firstIndex { episode == nil ? $0.path == path : $0.id == episode?.id }
        return CataloguePlayback(id: request.item.id, profile: request.profile, path: path,
                                 season: index.map { progress(at: $0, for: request.item, playing: path) })
    }
}

extension Browser {
    func preview(_ item: SavedTitle, history: WatchHistory, play: Bool = false) {
        guard item.valid, item.catalogue, let profile = history.profileKey, !accessLocked else { return }
        let request = PreviewRequest(item: item, profile: profile, play: play)
        if isPlayer || url?.host != "www.netflix.com" {
            load(Self.home)
            showLibrary(.home)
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
    @State private var rows: [DiscoverRow] = []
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
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Discover").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    ForEach([Catalogue.home, .series, .films, .popular]) { page in
                        Button(page == .home ? "For You" : page.name) { browser.openNative(page) }
                    }
                } label: {
                    Text(Catalogue(url: browser.url) == .home ? "For You" : Catalogue(url: browser.url)?.name ?? "Netflix")
                }.fixedSize().accessibilityLabel("Netflix category")
                Button("Refresh recommendations", systemImage: "arrow.clockwise") { revision += 1 }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Refresh recommendations")
            }
            if rows.isEmpty {
                if checking && !browser.isPlayer { ProgressView("Reading Netflix recommendations…").frame(maxWidth: .infinity) }
                else {
                    HStack {
                        Text(browser.isPlayer ? "Open the catalogue to see recommendations." : "No title rows available from this page.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Load Catalogue") { browser.openNative(.home) }
                    }
                }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 9) {
                    Text(row.name).font(.title3.bold()).accessibilityAddTraits(.isHeader).lineLimit(2)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(row.items.compactMap(\.item)) { item in
                                DiscoverCard(browser: browser, history: history, item: item)
                            }
                        }.padding(.vertical, 4)
                    }.scrollIndicators(.automatic)
                }
            }
        }
        .task(id: source) { [source] in
            guard !source.paused, source.profile != nil, !browser.isPlayer else { return }
            checking = true
            for attempt in 0..<7 {
                let text = try? await browser.webView.callAsyncJavaScript(DiscoveryReadout.rows, arguments: [:],
                    in: nil, contentWorld: .defaultClient) as? String
                guard !Task.isCancelled, self.source == source else { return }
                let results = DiscoverRow.decode(text ?? "")
                if !results.isEmpty {
                    rows = results
                    if attempt > 0 && results.flatMap(\.items).contains(where: { !$0.artwork.isEmpty }) { break }
                } else if attempt == 6 { rows = [] }
                do { try await Task.sleep(for: .milliseconds(520)) } catch { return }
            }
            checking = false
        }
    }
}

private struct DiscoverCard: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    let item: SavedTitle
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
                TitleArt(url: item.artwork).frame(width: 212, height: 119)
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
        }.frame(width: 212, alignment: .leading)
        .onHover { hovering = $0 }.animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: hovering)
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Play", systemImage: "play.fill") { open(play: true) }
        if item.catalogue { Button("Details…", systemImage: "info.circle") { open(play: false) } }
        LibraryActions(history: history, item: item)
    }
}
