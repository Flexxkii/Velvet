import SwiftUI

enum Shelf: String, CaseIterable, Identifiable {
    case resume, queue, discover, favourites, recent, scenes, collections
    var id: String { rawValue }
    var section: LibrarySection? {
        switch self {
        case .resume: .watching
        case .queue: .queue
        case .favourites: .favourites
        case .recent: .recent
        case .scenes: .bookmarks
        case .collections, .discover: nil
        }
    }

    var name: String { self == .discover ? "Discover on Netflix" : section?.rawValue ?? "Collections" }

    static func ordered(_ setting: String) -> [Shelf] {
        var seen = Set<Shelf>()
        return (setting.split(separator: ",").compactMap { Shelf(rawValue: String($0)) } + allCases)
            .filter { seen.insert($0).inserted }
    }
}

struct HomeSettings: View {
    @AppStorage("shelfSize") private var size = ShelfSize.standard
    @AppStorage("stackShelves") private var stacked = false
    @AppStorage("homeOrder") private var order = ""
    @AppStorage("homeHidden") private var hidden = ""
    @Environment(\.dismiss) private var dismiss

    @AppStorage("hideCompleted") private var hideCompleted = false
    var body: some View {
        let shelves = Shelf.ordered(order)
        VStack(alignment: .leading, spacing: 16) {
            Text("Customize Home").font(.title2.bold())
            Picker("Card size", selection: $size) {
                ForEach(ShelfSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Toggle("Show recommendations in a grid", isOn: $stacked)
            Toggle("Hide completed titles in Recently Watched", isOn: $hideCompleted)
            Text("Choose the sections to show. Drag to reorder them.").foregroundStyle(.secondary)
            List {
                ForEach(shelves) { shelf in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                        Toggle(shelf.name, isOn: Binding(get: {
                            !hidden.split(separator: ",").contains(Substring(shelf.id))
                        }, set: { visible in
                            var keys = Set(hidden.split(separator: ",").map(String.init))
                            if visible { keys.remove(shelf.id) } else { keys.insert(shelf.id) }
                            hidden = keys.sorted().joined(separator: ",")
                        }))
                    }.padding(.vertical, 4)
                }
                .onMove { offsets, target in
                    var sorted = shelves
                    sorted.move(fromOffsets: offsets, toOffset: target)
                    order = sorted.map(\.id).joined(separator: ",")
                }
            }.listStyle(.bordered)
            HStack {
                Button("Restore Defaults") { order = ""; hidden = ""; size = .standard; stacked = false; hideCompleted = false }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 442, height: 472)
    }
}

struct TitleArt: View {
    let url: URL?
    var symbol = "play.rectangle"
    var body: some View {
        Rectangle().fill(.clear).overlay {
            AsyncImage(url: RecentTitle.imageURL(url?.absoluteString)) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    LinearGradient(colors: [.indigo.opacity(0.65), .black.opacity(0.85)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: symbol).font(.title2).foregroundStyle(.white.opacity(0.75))
                }
            }
        }.clipped().accessibilityHidden(true)
    }
}

struct HomeDashboard: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredTitle: String?
    @AppStorage("shelfSize") private var size = ShelfSize.standard
    @AppStorage("stackShelves") private var stacked = false
    @AppStorage("homeOrder") private var order = ""
    @AppStorage("homeHidden") private var hidden = ""

    @AppStorage("hideCompleted") private var hideCompleted = false
    private var recentItems: [RecentTitle] {
        let featured = hidden.split(separator: ",").contains("resume") ? nil : history.recent?.id
        return history.titles.filter { $0.id != featured && (!hideCompleted || $0.completed != true) }
    }

    var body: some View {
        let shelves = Shelf.ordered(order).filter { !hidden.split(separator: ",").contains(Substring($0.id)) && hasData($0) }
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 12) {
                    Text("Home").font(.largeTitle.bold())
                    Spacer()
                    if !browser.isPlayer {
                        Button("Browse Netflix", systemImage: "rectangle.stack") { browser.open(.home) }
                    }
                    Button("Search", systemImage: "magnifyingglass", action: browser.showSearch)
                        .labelStyle(.iconOnly).help("Search (⌘F)")
                    Button("Customize Home", systemImage: "slider.horizontal.3") { browser.sheet = .homeSettings }
                        .labelStyle(.iconOnly).help("Customize Home")
                }
                if !history.recognized {
                    if browser.loading { ShelfPlaceholder(size: size) }
                    else {
                        ContentUnavailableView("Choose your profile", systemImage: "person.crop.circle",
                            description: Text("Open Browse Netflix to confirm the active profile."))
                    }
                } else if shelves.isEmpty {
                    ContentUnavailableView("Your Home is empty", systemImage: "house",
                        description: Text("Play a title, save a favourite or choose more sections in Customize Home."))
                } else {
                    ForEach(shelves) { shelf in
                        if shelf == .discover {
                            DiscoveryShelves(browser: browser, history: history).id(history.profileKey)
                        } else if shelf == .resume {
                            if let recent = history.recent { hero(recent) }
                            if history.unfinished.count > 1 || !history.suggestions.isEmpty { strip(shelf) }
                        } else { strip(shelf) }
                    }
                }
            }.padding(24).padding(.bottom, browser.playerInset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ShelfAnchor(store: browser.homeState, row: "vertical", profile: history.profileKey))
        }.background(.background)
        .onAppear { if let profile = history.profileKey { browser.homeState.bind(profile) } }
    }

    private func hasData(_ shelf: Shelf) -> Bool {
        switch shelf {
        case .discover: true
        case .resume: history.recent != nil || !history.suggestions.isEmpty
        case .recent: !recentItems.isEmpty
        case .scenes: !history.bookmarks.isEmpty
        case .collections: !history.personal.collections.isEmpty
        case .queue: !history.personal.queue.isEmpty
        case .favourites: !history.personal.favourites.isEmpty
        }
    }

    private func hero(_ title: RecentTitle) -> some View {
        ZStack(alignment: .leading) {
            Color.black
            GeometryReader { geo in
                TitleArt(url: title.artwork)
                    .frame(width: max(geo.size.width * 0.72, geo.size.height * 1.65))
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                 .init(color: .black, location: 0.52)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }.clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.36)], startPoint: .center, endPoint: .bottom)
            LinearGradient(colors: [.black.opacity(0.96), .black.opacity(contrast == .increased ? 0.9 : 0.58), .clear],
                           startPoint: .leading, endPoint: .trailing)
            VStack(alignment: .leading, spacing: 11) {
                Label("Continue Watching", systemImage: "play.circle.fill")
                    .font(.headline).foregroundStyle(.white.opacity(0.82))
                let parts = title.name.components(separatedBy: " · ")
                Text(parts.first ?? title.name).font(.system(size: 34, weight: .bold, design: .rounded)).lineLimit(2)
                if parts.count > 1 {
                    Text(parts.dropFirst().joined(separator: " · ")).font(.title3).lineLimit(2)
                }
                HStack(spacing: 12) {
                    ProgressView(value: title.point.position / title.point.duration).frame(maxWidth: 116)
                    if let season = title.seasonInfo { Text(season.summary).font(.callout) }
                    Text(title.remaining).font(.callout).monospacedDigit()
                }
                HStack(spacing: 12) {
                    Button("Resume", systemImage: "play.fill") { browser.resume(title) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    Menu("More", systemImage: "ellipsis") {
                        LibraryActions(history: history, item: SavedTitle(title))
                        Button("Remove from Continue Watching") { history.hideFromResume(title) }
                        Button("Show Continue Watching") { browser.showLibrary(.watching) }
                    }.fixedSize()
                }.padding(.top, 5)
            }
            .foregroundStyle(.white).environment(\.colorScheme, .dark)
            .padding(28).frame(maxWidth: 486, alignment: .leading)
        }
        .frame(minHeight: 282).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func strip(_ shelf: Shelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(shelf == .resume ? (history.suggestions.isEmpty ? "More to Resume" : "Watch Next") : shelf.name).font(.title2.bold())
                Spacer()
                if let section = shelf.section {
                    Button("Show All") { browser.showLibrary(section) }.buttonStyle(.link)
                        .accessibilityLabel("Show all \(shelf.name)")
                } else {
                    Button("New Collection…") { browser.sheet = .newCollection }.buttonStyle(.link)
                }
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    switch shelf {
                    case .scenes:
                        ForEach(history.bookmarks.prefix(12)) { scene in
                            tile(SavedTitle(scene.item), name: scene.name,
                                 detail: "\(scene.item.point.timestamp) · \(scene.item.name)") { browser.open(scene: scene) }
                        }
                    case .collections:
                        ForEach(history.personal.collections.prefix(12)) { group in
                            Button { browser.showLibrary(.collection(group.id)) } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    TitleArt(url: group.items.first?.artwork, symbol: "folder").frame(height: size.height)
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                    Label(group.name, systemImage: "folder").font(.headline).lineLimit(1)
                                    Text(group.items.count == 1 ? "1 title" : "\(group.items.count) titles")
                                        .foregroundStyle(.secondary)
                                }.frame(width: size.width, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    default:
                        ForEach(items(shelf)) { item in
                            tile(item) { history.play(item, in: browser) }
                        }
                    }
                }.padding(.vertical, 4)
                    .background(ShelfAnchor(store: browser.homeState, row: shelf.id, profile: history.profileKey))
                    .scrollTargetLayout()
            }.scrollIndicators(.automatic).scrollTargetBehavior(.viewAligned)
        }
    }

    private func items(_ shelf: Shelf) -> [SavedTitle] {
        switch shelf {
        case .resume: history.suggestions + history.unfinished.dropFirst().prefix(12).map(SavedTitle.init)
        case .recent: recentItems.prefix(12).map(SavedTitle.init)
        default: Array(history.personal.items(in: shelf.section ?? .recent).prefix(12))
        }
    }

    private func tile(_ item: SavedTitle, name: String? = nil, detail: String? = nil,
                      open: @escaping () -> Void) -> some View {
        let progress = history.titles.first { $0.id == item.id }
        return VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                TitleArt(url: item.artwork ?? progress?.artwork)
                    .frame(height: size.height)
                    .scaleEffect(hoveredTitle == item.id && !reduceMotion ? 1.035 : 1)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: hoveredTitle)
                    .overlay(alignment: .bottom) {
                        if let progress, progress.completed != true {
                            ProgressView(value: progress.point.position / progress.point.duration).padding(8)
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).accessibilityLabel("Play \(name ?? item.name)")
                .onHover { hoveredTitle = $0 ? item.id : nil }
            HStack(alignment: .top) {
                Text(name ?? item.name).font(.headline).lineLimit(2)
                Spacer(minLength: 2)
                Menu { LibraryActions(history: history, item: item) } label: {
                    Label("More options for \(item.name)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            if let text = detail ?? progress?.remaining { Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
        }.frame(width: size.width, alignment: .leading)
        .contextMenu { LibraryActions(history: history, item: item) }
    }
}
