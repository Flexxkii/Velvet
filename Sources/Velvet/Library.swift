import Playback
import SwiftUI
import WebKit

enum LibrarySection: Hashable {
    case home, search, watching, queue, favourites, bookmarks, recent, collection(UUID)
    static let allCases: [Self] = [.watching, .queue, .favourites, .bookmarks, .recent]

    var rawValue: String {
        switch self {
        case .home: "Home"
        case .search: "Search"
        case .watching: "Continue Watching"
        case .queue: "Up Next"
        case .favourites: "Favourites"
        case .bookmarks: "Bookmarks"
        case .recent: "Recently Watched"
        case .collection: "Collection"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .search: "magnifyingglass"
        case .watching: "play.circle"
        case .queue: "text.line.first.and.arrowtriangle.forward"
        case .favourites: "heart"
        case .bookmarks: "bookmark"
        case .recent: "clock.arrow.circlepath"
        case .collection: "folder"
        }
    }
}

extension WatchHistory {
    var folders: [String] { Set(bookmarks.compactMap(\.folder).filter { !$0.isEmpty }).sorted() }

    func play(_ item: SavedTitle, in browser: Browser) {
        if item.catalogue {
            browser.preview(item, history: self, play: true)
        } else if item.episode != nil {
            browser.openEpisode(item, history: self)
        } else {
            // A same-page resume won't create a new monitor. Arm just this
            // queue entry and let the next verified playing sample consume it.
            if let profileKey, !privateViewing, item.valid, personal.queue.contains(where: { $0.id == item.id }),
               !browser.accessLocked, !browser.loading, browser.failure == nil, browser.isPlayer,
               browser.requestedPath == item.path, browser.webView.url == browser.url {
                browser.episodeSelection = EpisodeSelection(id: item.id, path: item.path,
                                                           profile: profileKey, document: browser.document)
            }
            if let latest = titles.first(where: { $0.id == item.id }) { browser.resume(latest) }
            else { browser.play(item) }
        }
    }

    var watchNext: [SavedTitle] {
        var seen = Set<String>()
        return (unfinished.map(SavedTitle.init) + suggestions).filter { seen.insert($0.id).inserted }
    }
}

private struct Entry: Identifiable {
    let title: SavedTitle
    var scene: SceneBookmark?
    var progress: RecentTitle?
    var id: String { scene?.id.uuidString ?? title.id }
    var name: String { scene?.name ?? progress?.name ?? title.name }
    var detail: String {
        if let scene { return "\(scene.item.point.timestamp) · \(title.name)" }
        if let progress, let season = progress.seasonInfo { return season.summary + " · " + progress.remaining }
        return progress?.remaining ?? "Play on Netflix"
    }
    var remaining: Double { progress.map { $0.point.duration - $0.point.position } ?? .infinity }

    func matches(_ query: String) -> Bool {
        let text = [name, title.name, scene?.folder, scene?.notes].compactMap { $0 }.joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains(String($0)) }
    }
}

struct LibraryActions: View {
    @ObservedObject var history: WatchHistory
    let item: SavedTitle

    var body: some View {
        QueueActions(history: history, item: item)
        action(.favourites, "Add to Favourites", "Remove from Favourites")
        if !history.personal.collections.isEmpty {
            Menu("Collections", systemImage: "folder") {
                ForEach(history.personal.collections) { collection in
                    let section = LibrarySection.collection(collection.id)
                    Toggle(collection.name, isOn: Binding(get: { contains(section) },
                                                          set: { _ in history.toggle(item, in: section) }))
                }
            }
        }
    }

    private func contains(_ section: LibrarySection) -> Bool {
        history.personal.items(in: section).contains { $0.id == item.id }
    }

    private func action(_ section: LibrarySection, _ add: String, _ remove: String) -> some View {
        Button(contains(section) ? remove : add, systemImage: section.icon) { history.toggle(item, in: section) }
    }
}

struct Library: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    let section: LibrarySection
    let concealed: Bool
    @State private var editing: SceneBookmark?
    @State private var renaming: TitleCollection?
    @State private var deleting = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var folder = ""
    @State private var sort = Sort.saved
    @AppStorage("hideCompleted") private var hideCompleted = false
    @AppStorage("libraryList") private var list = false
    @AppStorage("rememberTitles") private var remember = true
    @AppStorage("playQueue") private var autoPlay = false
    private enum Sort: String, CaseIterable {
        case saved = "Default Order", title = "Title", time = "Time Remaining"
    }

    private var collection: TitleCollection? {
        guard case .collection(let id) = section else { return nil }
        return history.personal.collections.first { $0.id == id }
    }

    private var entries: [Entry] {
        let items: [Entry]
        switch section {
        case .watching:
            items = history.watchNext.map { item in
                Entry(title: item, progress: history.titles.first { $0.id == item.id })
            }
        case .recent:
            items = history.titles.filter { !hideCompleted || $0.completed != true }.map {
                Entry(title: SavedTitle($0), progress: $0)
            }
        case .bookmarks:
            items = history.bookmarks.filter { folder.isEmpty || $0.folder == folder }.map {
                Entry(title: SavedTitle($0.item), scene: $0, progress: $0.item)
            }
        default:
            items = history.personal.items(in: section).map { title in
                Entry(title: title, progress: history.titles.first { $0.id == title.id })
            }
        }
        let filtered = items.filter { $0.matches(query) }
        switch sort {
        case .saved: return filtered
        case .title: return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .time: return filtered.sorted { $0.remaining < $1.remaining }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24).padding(.vertical, 16)
            if section == .queue {
                QueueSummary(history: history, allowUndoShortcut: !searchFocused && !concealed && browser.sheet == nil)
                    .padding(.horizontal, 24)
            }
            Divider()
            content(entries).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .velvetBackground()
        .sheet(item: $editing) { SceneEditor(history: history, scene: $0, editing: true).privacyCurtain(concealed).velvetBackground(transparent: true) }
        .sheet(item: $renaming) { CollectionEditor(browser: browser, history: history, collection: $0).privacyCurtain(concealed).velvetBackground(transparent: true) }
        .onChange(of: history.profileKey) { editing = nil; renaming = nil; query = ""; folder = ""; deleting = false }
        .onChange(of: history.folders) { if !history.folders.contains(folder) { folder = "" } }
        .onDisappear { if section == .bookmarks { history.discardBookmarkUndo() } }
        .confirmationDialog("Delete this collection?", isPresented: $deleting) {
            Button("Delete Collection", role: .destructive) {
                guard let id = collection?.id else { return }
                history.edit { $0.collections.removeAll { $0.id == id } }
                browser.showLibrary(.favourites)
            }
        } message: { Text("Titles stay in your other collections and on Netflix.") }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(collection?.name ?? section.rawValue).font(.largeTitle.bold()).lineLimit(1)
                Spacer()
                if section == .recent {
                    Toggle("Hide completed", isOn: $hideCompleted).toggleStyle(.switch).controlSize(.small)
                } else if section == .queue {
                    Toggle("Autoplay", isOn: $autoPlay).toggleStyle(.switch).controlSize(.small)
                        .help("Play the next queued title automatically when playback ends")
                    Button("Add Link…", systemImage: "plus") { browser.sheet = .addQueue }.disabled(!history.recognized)
                } else if let collection {
                    Menu("Manage Collection", systemImage: "ellipsis.circle") {
                        Button("Rename…") { renaming = collection }
                        Button("Delete Collection…", role: .destructive) { deleting = true }
                    }.fixedSize()
                }
            }
            HStack(spacing: 12) {
                TextField(section == .bookmarks ? "Search scenes, titles and notes" : "Search titles", text: $query)
                    .textFieldStyle(.roundedBorder).focused($searchFocused).frame(maxWidth: 340)
                if section == .bookmarks && !history.folders.isEmpty {
                    Picker("Folder", selection: $folder) {
                        Text("All Folders").tag("")
                        ForEach(history.folders, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden().frame(maxWidth: 155)
                }
                Spacer(minLength: 0)
                if section == .queue {
                    if history.personal.queue.count > 1 {
                        Text(query.isEmpty ? "Drag to reorder" : "Clear search to reorder").foregroundStyle(.secondary)
                    }
                } else {
                    Picker("Sort", selection: $sort) {
                        ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fixedSize()
                    Picker("Layout", selection: $list) {
                        Image(systemName: "square.grid.2x2").accessibilityLabel("Grid").tag(false)
                        Image(systemName: "list.bullet").accessibilityLabel("List").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if section == .bookmarks, !concealed, let scene = history.deletedBookmark?.scene {
                HStack(spacing: 10) {
                    Text("Deleted “\(scene.name)”").lineLimit(1).foregroundStyle(.secondary)
                    Button("Undo") {
                        guard canChangeBookmarks else { return }
                        history.undoBookmarkDeletion(scene.id)
                    }
                    .keyboardShortcut(searchFocused || !canChangeBookmarks ? nil : KeyboardShortcut("z"))
                    .accessibilityLabel("Undo bookmark deletion")
                }.font(.callout)
            }
        }
    }

    private var canChangeBookmarks: Bool {
        browser.library == .bookmarks && !browser.accessLocked && !concealed && browser.sheet == nil && editing == nil
    }

    @ViewBuilder private func content(_ items: [Entry]) -> some View {
        if !history.recognized && browser.loading {
            ProgressView("Loading Netflix…")
        } else if !history.recognized {
            ContentUnavailableView {
                Label("Choose your profile", systemImage: "person.crop.circle")
            } description: { Text("Open Netflix Home to confirm the active profile.") }
            actions: { Button("Netflix Home") { browser.open(.home) } }
        } else if items.isEmpty {
            if !query.isEmpty || !folder.isEmpty {
                ContentUnavailableView.search(text: query.isEmpty ? folder : query)
            } else {
                ContentUnavailableView("No titles here yet", systemImage: section.icon, description: Text(hint))
            }
        } else if list || section == .queue {
            rows(items)
        } else {
            grid(items)
        }
    }

    private func rows(_ items: [Entry]) -> some View {
        List {
            ForEach(items) { entry in
                HStack(spacing: 16) {
                    if section == .queue {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    Button { play(entry) } label: {
                        HStack(spacing: 16) {
                            artwork(entry).frame(width: 132)
                            labels(entry)
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    menu(entry)
                }
                .moveDisabled(section != .queue || !query.isEmpty)
                .padding(.vertical, 6).contextMenu { actions(entry) }
            }
            .onMove { offsets, target in
                if section == .queue && query.isEmpty { history.moveQueue(from: offsets, to: target) }
            }
        }.listStyle(.inset).contentMargins(.bottom, browser.playerInset, for: .scrollContent)
    }

    private func grid(_ items: [Entry]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 218, maximum: 360), spacing: 20)],
                      alignment: .leading, spacing: 24) {
                ForEach(items) { entry in
                    VStack(alignment: .leading, spacing: 10) {
                        Button { play(entry) } label: { artwork(entry) }
                            .buttonStyle(.plain).accessibilityLabel("Play \(entry.name)")
                        HStack(alignment: .top) {
                            labels(entry)
                            Spacer()
                            menu(entry)
                        }
                    }.contextMenu { actions(entry) }
                }
            }.padding(24).padding(.bottom, browser.playerInset)
        }
    }

    private var hint: String {
        switch section {
        case .queue: "Add a Netflix watch link or queue a title from your library."
        case .bookmarks: "Press ⌘B during playback to save a scene."
        case .favourites, .collection: "Use the ••• menu on a title to save it here."
        default: remember ? "Titles you play on this Mac appear here." : "Turn on watch history in Settings → Advanced."
        }
    }

    private func artwork(_ entry: Entry) -> some View {
        let image = entry.title.artwork ?? history.titles.first { $0.id == entry.title.id }?.artwork
        return Rectangle().fill(.quaternary).aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                PosterImage(url: image) {
                    ZStack {
                        LinearGradient(colors: [.indigo.opacity(0.35), .black.opacity(0.55)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "play.circle").font(.largeTitle).foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let title = entry.progress {
                    ProgressView(value: title.completed == true ? 1 : title.point.position / title.point.duration)
                        .progressViewStyle(.linear).controlSize(.small).padding(.horizontal, 9).padding(.bottom, 6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
    }

    private func labels(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.name).font(.headline).lineLimit(2)
            Text(entry.detail).foregroundStyle(.secondary).lineLimit(2)
            if let scene = entry.scene {
                if let folder = scene.folder, !folder.isEmpty { Label(folder, systemImage: "folder").font(.caption) }
                if let notes = scene.notes, !notes.isEmpty { Text(notes).font(.callout).lineLimit(2) }
            }
        }
    }

    private func play(_ entry: Entry) {
        if let scene = entry.scene { browser.open(scene: scene) }
        else { history.play(entry.title, in: browser) }
    }

    private func menu(_ entry: Entry) -> some View {
        Menu { actions(entry) } label: {
            Label("More options for \(entry.name)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    @ViewBuilder private func actions(_ entry: Entry) -> some View {
        Button("Play", systemImage: "play") { play(entry) }
        LibraryActions(history: history, item: entry.title)
        if let scene = entry.scene {
            Button("Edit Bookmark…", systemImage: "pencil") { editing = scene }
            Button("Delete Bookmark", role: .destructive) {
                guard canChangeBookmarks else { return }
                searchFocused = false
                history.updateBookmark(scene, remove: true)
            }
        } else if section == .watching || section == .recent, let title = entry.progress {
            if title.completed != true {
                Button(title.hiddenFromResume == true ? "Show in Continue Watching" : "Remove from Continue Watching") {
                    history.hideFromResume(title, hidden: title.hiddenFromResume != true)
                }
            }
            Button("Remove from Local History", role: .destructive) {
                history.remove(title, watching: browser.requestedPath)
            }
        } else if section == .queue, let index = history.personal.queue.firstIndex(where: { $0.id == entry.id }) {
            Button("Move Up") { history.moveQueue(from: [index], to: index - 1) }.disabled(index == 0)
            Button("Move Down") { history.moveQueue(from: [index], to: index + 2) }
                .disabled(index + 1 == history.personal.queue.count)
        }
    }
}

/// Capture once as the sheet opens. Playback can continue while the viewer
/// gives this scene a name, without moving the saved time.
struct AddBookmark: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    let session: PlaybackSession
    @State private var scene: SceneBookmark?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let scene {
                SceneEditor(history: history, scene: scene, editing: false)
            } else if failed || !history.recognized {
                VStack(spacing: 14) {
                    Text("Can’t save this scene").font(.headline)
                    Text(history.recognized ? "Wait for playback to begin and try again." :
                        "Visit Netflix Home to confirm your profile before saving scenes.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }.padding(24).frame(width: 360)
            } else { ProgressView().frame(width: 360, height: 150) }
        }
        .onChange(of: history.profileKey) { dismiss() }
        .task {
            let path = browser.requestedPath
            let document = browser.document
            guard history.recognized, browser.canShowInfo, !browser.loading, let path,
                  let data = try? await browser.webView.evaluateJavaScript(
                    PlayerReadout.script(includeDiagnostics: false, includeSession: true),
                    in: nil, contentWorld: .defaultClient) as? [String: String],
                  browser.document == document, browser.requestedPath == path, !Task.isCancelled
            else { failed = true; return }
            let sample = Reading(data)
            guard sample.playingVideo || sample.state == "Paused",
                  let point = ResumePoint(path: path, position: sample.position, duration: sample.duration),
                  let name = session.title ?? sample.title ?? history.titles.first(where: { $0.id == path })?.name
            else { failed = true; return }
            scene = SceneBookmark(item: RecentTitle(name: String(name.prefix(180)), point: point,
                                  artwork: RecentTitle.imageURL(data["artwork"])), name: "")
        }
    }
}

private struct SceneEditor: View {
    @ObservedObject var history: WatchHistory
    @State var scene: SceneBookmark
    let editing: Bool
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(editing ? "Edit Bookmark" : "Add Bookmark", systemImage: "bookmark.fill")
                .font(.title2.bold())
            Text("\(scene.item.point.timestamp) · \(scene.item.name)")
                .foregroundStyle(.secondary).lineLimit(2)
            TextField("Scene at \(scene.item.point.timestamp)", text: $scene.name)
                .textFieldStyle(.roundedBorder).focused($focused)
                .accessibilityLabel("Bookmark name")
            HStack {
                TextField("Folder (optional)", text: Binding(get: { scene.folder ?? "" }, set: { scene.folder = $0 }))
                    .textFieldStyle(.roundedBorder)
                if !history.folders.isEmpty {
                    Menu("Choose Folder") {
                        ForEach(history.folders, id: \.self) { folder in Button(folder) { scene.folder = folder } }
                    }.fixedSize()
                }
            }
            TextField("Notes", text: Binding(get: { scene.notes ?? "" }, set: { scene.notes = $0 }), axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(3...7)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let name = scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    scene.name = name.isEmpty ? "Scene at \(scene.item.point.timestamp)" : String(name.prefix(120))
                    scene.folder = scene.folder.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }
                    scene.notes = scene.notes.map { String($0.prefix(2000)) }
                    history.updateBookmark(scene)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!history.recognized)
            }
        }.padding(22).frame(width: 422)
        .onAppear { focused = true }
    }
}
