import Accessibility
import Playback
import SwiftUI
import WebKit

struct SearchHit: Identifiable, Equatable {
    enum Kind: String { case film, series }
    enum Scope: String, CaseIterable {
        case all = "All", films = "Films", series = "Series", library = "Library"
    }

    var id: String { scene?.uuidString ?? item.id }
    let item: SavedTitle
    var kind: Kind?
    var genres: [String] = []
    var local = false
    var scene: UUID?
    var bookmark: String?
    var detail = ""
    var name: String { bookmark ?? item.name }

    func matches(_ scope: Scope, genre: String) -> Bool {
        guard genre.isEmpty || genres.contains(genre) else { return false }
        switch scope {
        case .all: return true
        case .library: return local
        case .series: return kind == .series
        case .films: return kind == .film
        }
    }

    static func scopes(for hits: [Self], watching: Bool, genre: String) -> [Scope] {
        guard watching else { return Scope.allCases }
        return Scope.allCases.filter { scope in
            scope == .all || scope == .library || hits.contains { $0.matches(scope, genre: genre) }
        }
    }

    mutating func apply(_ details: PreviewInfo) {
        if !details.episodes.isEmpty || !details.season.isEmpty ||
            details.length.localizedCaseInsensitiveContains("season") || details.length.lowercased() == "limited series" {
            kind = .series
        } else if let kind = details.format.flatMap(SearchHit.Kind.init) { self.kind = kind }
        if let genres = details.genres, !genres.isEmpty { self.genres = genres }
    }

    static func decode(_ text: String) -> [Self] { sample(text) ?? [] }

    // Only an explicit empty array represents a successful search with no cards.
    static func sample(_ text: String?) -> [Self]? {
        struct Card: Decodable {
            let path, name, artwork, kind: String
            let genres: [String]
        }
        guard let text, text.utf8.count <= 1_000_000,
              let cards = try? JSONDecoder().decode([Card].self, from: Data(text.utf8)) else { return nil }
        var seen = Set<String>()
        let hits: [Self] = cards.prefix(150).compactMap { card in
            let item = SavedTitle(path: card.path, name: card.name, artwork: RecentTitle.imageURL(card.artwork))
            guard item.valid, item.name.count <= 180, seen.insert(item.id).inserted else { return nil }
            let genres = card.genres.prefix(8).filter { !$0.isEmpty && $0.count <= 50 }
            return Self(item: item, kind: Kind(rawValue: card.kind), genres: genres)
        }
        return !cards.isEmpty && hits.isEmpty ? nil : hits
    }

    // Use the same word matching, collection tags, scene names and notes as ⌘K.
    static func library(_ term: String, titles: [RecentTitle], bookmarks: [SceneBookmark],
                        personal: PersonalLibrary, catalogue: [Self] = []) -> [Self] {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let saved = QuickAction.savedActions(titles: titles, bookmarks: bookmarks, personal: personal)
        let rows = QuickAction.ranked(saved.titles + saved.scenes, for: term, including: Set(catalogue.map(\.id)))
        let local = rows.compactMap { row -> Self? in
            guard let item = row.item else { return nil }
            var hit = Self(item: item, kind: row.isEpisode ? .series : nil, local: true, detail: row.detail)
            if case .scene(let id) = row.id {
                hit.scene = id
                hit.bookmark = row.name
            }
            return hit
        }
        guard !catalogue.isEmpty else { return local }
        // The merged card displays the current catalogue name. Preserve the rank
        // of a matching saved name even if Netflix has since renamed the title.
        let exactSavedIDs = Set(local.lazy.filter { QuickAction.exact($0.name, term: term) }.map(\.id))
        let merged = combine(catalogue, local: local)
        var exact = [Self](), remaining = [Self]()
        for hit in merged {
            if exactSavedIDs.contains(hit.id) || (hit.local && QuickAction.exact(hit.name, term: term)) {
                exact.append(hit)
            } else { remaining.append(hit) }
        }
        return exact + remaining
    }

    @MainActor
    static func discovered(_ term: String, in home: HomeState, profile: String?) -> [Self] {
        let words = term.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let profile, !words.isEmpty else { return [] }
        var seen = Set<String>()
        var hits = [Self]()
        for row in home.rows(for: profile) {
            for card in row.items where words.allSatisfy({ card.name.localizedStandardContains($0) }) {
                guard let item = card.item, seen.insert(item.id).inserted else { continue }
                var hit = Self(item: item, detail: "Discover")
                if item.catalogue, let details = home.preview(PreviewRequest(item: item, profile: profile, play: false)) {
                    hit.apply(details)
                }
                hits.append(hit)
            }
        }
        return hits
    }

    static func combine(_ online: [Self], local: [Self]) -> [Self] {
        var saved = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let combined = online.map { result in
            guard let match = saved.removeValue(forKey: result.id) else { return result }
            var hit = result
            hit.kind = result.kind ?? match.kind
            hit.local = true
            hit.detail = match.detail
            return hit
        }
        return combined + local.filter { saved[$0.id] != nil }
    }

    static func move(_ step: Int, from selection: String?, in rows: [Self]) -> Self? {
        guard !rows.isEmpty else { return nil }
        guard let index = rows.firstIndex(where: { $0.id == selection }) else {
            return step < 0 ? nil : rows.first
        }
        let next = index + step
        guard next >= 0 else { return nil }
        return rows[min(next, rows.count - 1)]
    }
}

/// Search results live only in this window. A catalogue navigation can
/// temporarily clear the verified profile while the new page loads.
@MainActor
final class NetflixSearchSession: ObservableObject {
    @Published private(set) var profileKey: String?
    @Published private(set) var query = ""
    @Published private(set) var submitted = ""
    @Published private(set) var results: [SearchHit] = []
    @Published private(set) var pending: UUID?
    @Published private(set) var readFailed = false
    @Published var focusRevision = 0

    func edit(_ text: String, profile: String) {
        if profile != profileKey { reset(); profileKey = profile }
        query = text
        if text.trimmingCharacters(in: .whitespacesAndNewlines) != submitted {
            pending = nil
            results = []
            submitted = ""
            readFailed = false
        }
    }

    func begin(_ term: String, profile: String) {
        edit(term, profile: profile)
        results = []
        readFailed = false
        submitted = term
        pending = UUID()
    }

    func receive(_ hits: [SearchHit]?, request: UUID, profile: String, finished: Bool) {
        guard request == pending, profile == profileKey else { return }
        if finished || hits?.isEmpty == false { results = hits ?? [] }
        if finished {
            readFailed = hits == nil
            pending = nil
        }
    }

    func annotate(_ item: SavedTitle, details: PreviewInfo) {
        guard let index = results.firstIndex(where: { $0.item.id == item.id }) else { return }
        // A preview can open before the final artwork refresh. A late
        // search sample must not discard the verified preview metadata.
        if pending != nil { pending = nil }
        var hit = results[index]
        hit.apply(details)
        if hit != results[index] { results[index] = hit }
    }

    func reset() {
        pending = nil
        profileKey = nil
        readFailed = false
        query = ""
        submitted = ""
        results = []
    }
}

extension Browser {
    func showSearch() {
        guard !accessLocked else { return }
        showLibrary(.search)
        search.focusRevision += 1
    }

    func submitSearch(_ text: String, history: WatchHistory) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accessLocked, let url = Catalogue.search(term) else { return }
        guard let profile = history.profileKey else { load(url); return }
        showLibrary(.search)
        guard library == .search else { return }
        history.recordSearch(term)
        search.begin(term, profile: profile)
        cancelPendingSeek()
        cataloguePlayback = nil
        webView.load(URLRequest(url: url))
    }
}

extension View {
    func confirmNetflixSearch(isPresented: Binding<Bool>, action: @escaping () -> Void) -> some View {
        alert("Leave the current video?", isPresented: isPresented) {
            Button("Keep Watching", role: .cancel) {}
            Button("Search Netflix", action: action)
        } message: {
            Text("Searching the full Netflix catalogue stops playback.")
        }
    }
}

struct NetflixSearch: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    @ObservedObject private var model: NetflixSearchSession
    @State private var scope = SearchHit.Scope.all
    @State private var genre = ""
    @State private var selection: String?
    @State private var confirmingSearch = false

    init(browser: Browser, history: WatchHistory) {
        self.browser = browser
        self.history = history
        self.model = browser.search
    }

    private var term: String { model.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var currentProfile: String? {
        guard !browser.accessLocked, let key = history.profileKey,
              model.profileKey == nil || model.profileKey == key else { return nil }
        return key
    }

    var body: some View {
        Group {
            if let profile = currentProfile {
                GeometryReader { geometry in
                    let columns = max(1, Int((geometry.size.width - 30) / 190))
                    let catalogue = browser.isPlayer
                        ? SearchHit.discovered(term, in: browser.homeState, profile: profile)
                        : model.results
                    let hits = SearchHit.library(term, titles: history.titles, bookmarks: history.bookmarks,
                                                 personal: history.personal, catalogue: catalogue)
                    let genres = Set(hits.flatMap(\.genres)).sorted()
                    let scopes = SearchHit.scopes(for: hits, watching: browser.isPlayer, genre: genre)
                    let rows = hits.filter { $0.matches(scope, genre: genre) }
                    VStack(spacing: 0) {
                        header(rows, columns: columns, profile: profile, genres: genres, scopes: scopes)
                        Divider()
                        if term.isEmpty {
                            suggestions
                        } else {
                            grid(rows, columns: columns, profile: profile)
                        }
                    }
                    .onChange(of: rows.contains { $0.id == selection }, initial: true) { _, visible in
                        if !visible { selection = nil }
                    }
                    .onChange(of: scopes, initial: true) {
                        if !scopes.contains(scope) { scope = .all }
                    }
                    .onChange(of: genres, initial: true) {
                        if !genres.contains(genre) { genre = "" }
                    }
                }
            } else if browser.loading {
                ProgressView("Loading Netflix…")
            } else {
                ContentUnavailableView {
                    Label("Confirm your profile", systemImage: "person.crop.circle")
                } description: {
                    Text("Choose a profile in Netflix to see your searches and library.")
                } actions: {
                    Button("Browse Netflix") { browser.open(.home) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .velvetBackground()
        .confirmNetflixSearch(isPresented: $confirmingSearch, action: submit)
        .onChange(of: currentProfile) { confirmingSearch = false }
        .onChange(of: model.query) { scope = .all; genre = ""; selection = nil; confirmingSearch = false }
        .onChange(of: model.pending) { if model.pending != nil { selection = nil } }
        .onChange(of: scope) { selection = nil }
        .onChange(of: genre) { selection = nil }
        .onChange(of: model.focusRevision) { selection = nil }
        .task(id: readRequest) { [readRequest] in
            if let readRequest { await read(readRequest) }
        }
    }

    private func header(_ rows: [SearchHit], columns: Int, profile: String, genres: [String],
                        scopes: [SearchHit.Scope]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Search").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if !browser.isPlayer, model.pending != nil { ProgressView().controlSize(.small).accessibilityLabel("Searching Netflix") }
                if !browser.isPlayer, !model.submitted.isEmpty, model.pending == nil {
                    Button("Show in Netflix", systemImage: "arrow.up.right.square") {
                        if Catalogue.query(in: browser.url) == model.submitted { browser.closeLibrary() }
                        else if let url = Catalogue.search(model.submitted) { browser.load(url) }
                    }
                }
            }
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    PaletteField(text: Binding(get: { model.query }, set: { model.edit($0, profile: profile) }),
                                 move: { move($0 * columns, in: rows) }, submit: {
                        if let selected = rows.first(where: { $0.id == selection }) { open(selected) }
                        else if browser.isPlayer { move(1, in: rows) }
                        else { submit() }
                    }, cancel: {
                        if selection != nil { selection = nil }
                        else if !term.isEmpty { model.edit("", profile: profile) }
                        else { browser.closeLibrary() }
                    }, placeholder: "Titles, collections, bookmarks and notes", fieldLabel: "Search",
                                 fieldHelp: browser.isPlayer
                                    ? "Search your library and Discover. Return selects the first result. Search Netflix leaves the video."
                                    : "Type to search your library. Return searches Netflix. Use Down to select a result, then Return to open it.",
                                 horizontal: { step in
                        guard selection != nil else { return false }
                        move(step, in: rows)
                        return true
                    }, focusRevision: model.focusRevision)
                    .frame(height: 26)
                    if !model.query.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") {
                            model.edit("", profile: profile)
                            model.focusRevision += 1
                        }.buttonStyle(.borderless).labelStyle(.iconOnly)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                Button(browser.isPlayer ? "Search Netflix…" : "Search Netflix") {
                    if browser.isPlayer { confirmingSearch = true }
                    else { submit() }
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(term.isEmpty)
            }
            if browser.isPlayer {
                Text("Search your library and titles loaded from Discover. Search Netflix leaves the current video.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !term.isEmpty {
                HStack {
                    Picker("Filter results", selection: Binding(
                        get: { scopes.contains(scope) ? scope : .all }, set: { scope = $0 }
                    )) {
                        ForEach(scopes, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 340)
                    if !genres.isEmpty {
                        Picker("Genre", selection: $genre) {
                            Text("All genres").tag("")
                            ForEach(genres, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().frame(maxWidth: 160)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    private var suggestions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !browser.isPlayer {
                    Text("Typing searches your library. Press Return to search Netflix.")
                        .foregroundStyle(.secondary)
                }
                if !history.privateViewing && !history.searches.isEmpty {
                    HStack {
                        Text("Recent searches").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Clear All") { history.clearProfileSearches() }
                    }.padding(.top, 12)
                    ForEach(history.searches, id: \.self) { term in
                        HStack {
                            Button(term, systemImage: "clock") {
                                guard let key = currentProfile else { return }
                                model.edit(term, profile: key)
                                model.focusRevision += 1
                            }.buttonStyle(.plain)
                            Spacer()
                            Button("Forget \(term)", systemImage: "xmark") { history.forgetSearch(term) }
                                .buttonStyle(.borderless).labelStyle(.iconOnly)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24).padding(.bottom, browser.playerInset)
        }
    }

    private func grid(_ rows: [SearchHit], columns: Int, profile: String) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(statusText(count: rows.count)).foregroundStyle(.secondary)
                        if !browser.isPlayer, model.readFailed { Button("Retry", action: submit) }
                    }
                    if rows.isEmpty, browser.isPlayer || model.pending == nil {
                        ContentUnavailableView {
                            if !browser.isPlayer && model.readFailed {
                                Label("Netflix results unavailable", systemImage: "exclamationmark.triangle")
                            } else {
                                Label("No matching titles", systemImage: "magnifyingglass")
                            }
                        } description: {
                            Text(emptyDescription)
                        } actions: {
                            if scope != .all || !genre.isEmpty {
                                Button("Clear Filters") { scope = .all; genre = "" }
                            }
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: columns),
                              alignment: .leading, spacing: 20) {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 8) {
                                card(row)
                                if browser.isPlayer { queueButton(row.item, profile: profile) }
                            }.id(row.id)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(24).padding(.bottom, browser.playerInset)
            }
            .onChange(of: selection, initial: true) { if let selection { reader.scrollTo(selection, anchor: browser.embeddedPlayer ? .top : nil) } }
        }
    }

    private func statusText(count: Int) -> String {
        if browser.isPlayer { return count == 1 ? "1 match" : "\(count) matches" }
        if model.pending != nil { return "Searching Netflix for “\(model.submitted)”…" }
        if model.submitted.isEmpty { return count == 1 ? "Your library · 1 match" : "Your library · \(count) matches" }
        if model.readFailed { return browser.failure ?? "Couldn’t read Netflix results. Try again or open Netflix." }
        if model.results.isEmpty { return count == 0 ? "No Netflix matches" : "No Netflix matches. Showing library matches." }
        return count == 1 ? "1 result · \(model.submitted)" : "\(count) results · \(model.submitted)"
    }

    private var emptyDescription: String {
        if !browser.isPlayer && model.readFailed { return "Choose Retry or Show in Netflix to check the results." }
        if scope == .films || scope == .series { return "Only titles with a known format appear in this filter." }
        if browser.isPlayer { return "Try another title or choose Search Netflix to leave the video and search the full catalogue." }
        if model.submitted.isEmpty { return "Press Return to search Netflix for “\(term)”." }
        return "Try another search or open the results in Netflix."
    }

    private func queueButton(_ item: SavedTitle, profile: String) -> some View {
        let queued = history.personal.queue.contains { $0.id == item.id }
        return Button(queued ? "Queued" : "Up Next", systemImage: queued ? "checkmark" : "plus") {
            guard currentProfile == profile, browser.library == .search, browser.sheet == nil else { return }
            history.toggle(item, in: .queue)
        }
        .accessibilityLabel(queued ? "Remove \(item.name) from Up Next" : "Add \(item.name) to Up Next")
        .help(queued ? "Remove from Up Next" : "Add to Up Next")
    }

    private func card(_ row: SearchHit) -> some View {
        let selected = row.id == selection
        let subtitle = row.detail.isEmpty ? (row.local ? "In your library" : row.genres.first ?? "Netflix") : row.detail
        return Button {
            selection = row.id
            open(row)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                TitleArt(url: row.item.artwork, symbol: row.scene == nil ? "film" : "bookmark")
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 11).stroke(Color.accentColor, lineWidth: 3).padding(-3)
                        }
                    }
                Text(row.name).font(.headline).lineLimit(2)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(row.item.catalogue ? "Details for" : "Play") \(row.name), \(subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if row.item.catalogue { Button("Details…", systemImage: "info.circle") { open(row) } }
            Button("Play", systemImage: "play.fill") { open(row, play: true) }
            LibraryActions(history: history, item: row.item)
        }
    }

    private func move(_ step: Int, in rows: [SearchHit]) {
        let next = SearchHit.move(step, from: selection, in: rows)
        selection = next?.id
        if let next { AccessibilityNotification.Announcement(next.name + " " + next.detail).post() }
    }

    private func submit() {
        guard currentProfile != nil, browser.library == .search, browser.sheet == nil else { return }
        browser.submitSearch(term, history: history)
    }

    private func open(_ hit: SearchHit, play: Bool = false) {
        guard currentProfile != nil, browser.library == .search, browser.sheet == nil else { return }
        if let id = hit.scene {
            if let scene = history.bookmarks.first(where: { $0.id == id }) { browser.open(scene: scene) }
        } else if hit.item.catalogue {
            browser.preview(hit.item, history: history, play: play)
        } else { history.play(hit.item, in: browser) }
    }

    private struct Request: Equatable {
        let id: UUID
        let document: Int
        let profile: String
        let term: String
    }

    private var readRequest: Request? {
        guard !browser.isPlayer, let id = model.pending, let key = currentProfile,
              browser.library == .search, browser.sheet == nil, !browser.loading else { return nil }
        return Request(id: id, document: browser.document, profile: key, term: model.submitted)
    }

    private func read(_ request: Request) async {
        var previous: [SearchHit]?
        for attempt in 0..<10 {
            guard !Task.isCancelled, readRequest == request else { return }
            var hits: [SearchHit]?
            if Catalogue.query(in: browser.url) == request.term, browser.webView.url == browser.url {
                let text = try? await browser.webView.callAsyncJavaScript(SearchReadout.results,
                    arguments: ["expected": request.term], in: nil, contentWorld: .defaultClient) as? String
                guard !Task.isCancelled, readRequest == request else { return }
                if Catalogue.query(in: browser.url) == request.term, browser.webView.url == browser.url {
                    hits = SearchHit.sample(text)
                }
            }
            let settled = hits != nil && hits == previous && attempt >= 3
            let finished = settled || attempt == 9
            model.receive(hits, request: request.id, profile: request.profile, finished: finished)
            if finished { return }
            previous = hits
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        }
    }
}
