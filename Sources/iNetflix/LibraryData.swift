import Foundation
import Playback

/// A queue or collection entry deliberately has no viewing history.
struct SavedTitle: Codable, Equatable, Identifiable {
    let path: String
    let name: String
    let artwork: URL?
    var duration: Double?
    var episode: EpisodeReference?
    var id: String { episode.map { path + "#" + $0.id } ?? path }
    var catalogue: Bool { path.hasPrefix("/title/") }
    var isEpisode: Bool { episode != nil || name.contains(" · E") || name.contains(" · Chapter ") || name.contains(" · Season ") }
    var url: URL { Catalogue.home.url.deletingLastPathComponent().appending(path: path) }

    init(path: String, name: String, artwork: URL? = nil) {
        self.path = path
        self.name = name
        self.artwork = artwork
    }

    init(_ title: RecentTitle) {
        self.init(path: title.id, name: title.name, artwork: title.artwork)
        duration = title.point.duration
    }

    var valid: Bool {
        (path.wholeMatch(of: /\/watch\/[0-9]{1,16}/) != nil ||
         (episode == nil && path.wholeMatch(of: /\/title\/[0-9]{1,16}/) != nil)) &&
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 512 &&
        (episode?.valid ?? true) &&
        (duration.map { $0.isFinite && $0 > 0 && $0 <= 604_800 } ?? true) &&
        (artwork == nil || RecentTitle.imageURL(artwork?.absoluteString) != nil)
    }
}

struct TitleCollection: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var items: [SavedTitle] = []
}

struct PersonalLibrary: Codable, Equatable {
    var queue: [SavedTitle] = []
    var favourites: [SavedTitle] = []
    var collections: [TitleCollection] = []

    func next(after path: String) -> SavedTitle? { queue.first { $0.id != path } }

    enum Placement { case next, last }

    mutating func enqueue(_ item: SavedTitle, at placement: Placement) {
        guard item.valid else { return }
        queue.removeAll { $0.id == item.id }
        queue.insert(item, at: placement == .next ? 0 : queue.count)
    }

    mutating func toggle(_ title: SavedTitle, in section: LibrarySection) {
        guard title.valid else { return }
        func toggleItem(_ list: inout [SavedTitle]) {
            if let index = list.firstIndex(where: { $0.id == title.id }) { list.remove(at: index) }
            else { list.append(title) }
        }
        switch section {
        case .queue: toggleItem(&queue)
        case .favourites: toggleItem(&favourites)
        case .collection(let id):
            if let index = collections.firstIndex(where: { $0.id == id }) { toggleItem(&collections[index].items) }
        default: break
        }
    }

    func items(in section: LibrarySection) -> [SavedTitle] {
        switch section {
        case .queue: queue
        case .favourites: favourites
        case .collection(let id): collections.first { $0.id == id }?.items ?? []
        default: []
        }
    }
}

enum LibraryError: LocalizedError {
    case invalid, tooLarge, profileChanged
    var errorDescription: String? {
        switch self {
        case .invalid: "Choose an unmodified iNetflix library export."
        case .tooLarge: "This library exceeds the 8 MB import limit."
        case .profileChanged: "The active profile changed. Please try again."
        }
    }
}

struct LibraryArchive: Equatable, Codable {
    var version = 1
    var titles: [RecentTitle]
    var bookmarks: [SceneBookmark]
    var personal: PersonalLibrary
    static let maxBytes = 8 * 1024 * 1024

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw LibraryError.tooLarge }
        func unique<T: Identifiable>(_ list: [T]) -> Bool { Set(list.map(\.id)).count == list.count }
        func valid(_ item: RecentTitle) -> Bool { item.point.valid && SavedTitle(item).valid && (item.seasonInfo?.valid ?? true) }
        guard let value = try? JSONDecoder().decode(Self.self, from: data), value.version == 1,
              value.titles.count <= 20, unique(value.titles), value.titles.allSatisfy(valid),
              unique(value.bookmarks), value.bookmarks.allSatisfy({
                  valid($0.item) && !$0.name.isEmpty && $0.name.count <= 120 &&
                  ($0.folder?.count ?? 0) <= 80 && ($0.notes?.count ?? 0) <= 2000
              }), unique(value.personal.collections),
              value.personal.collections.allSatisfy({ !$0.name.isEmpty && $0.name.count <= 80 }),
              ([value.personal.queue, value.personal.favourites] + value.personal.collections.map(\.items))
                .allSatisfy({ unique($0) && $0.allSatisfy(\.valid) })
        else { throw LibraryError.invalid }
        return value
    }

    /// Keep local order, edits and playback positions. Re-imports are idempotent.
    mutating func merge(_ incoming: Self, historyEnabled: Bool) {
        func append<T: Identifiable>(_ other: [T], to list: inout [T]) {
            var known = Set(list.map(\.id))
            for item in other where known.insert(item.id).inserted { list.append(item) }
        }
        if historyEnabled {
            append(incoming.titles, to: &titles)
            titles = Array(titles.prefix(20))
        }
        append(incoming.bookmarks, to: &bookmarks)
        append(incoming.personal.queue, to: &personal.queue)
        append(incoming.personal.favourites, to: &personal.favourites)
        for group in incoming.personal.collections {
            if let index = personal.collections.firstIndex(where: { $0.id == group.id }) {
                append(group.items, to: &personal.collections[index].items)
            } else { personal.collections.append(group) }
        }
    }
}

struct SeasonProgress: Codable, Equatable {
    let name: String
    let index: Int
    let total: Int
    let next: SavedTitle?
    var valid: Bool {
        name.count <= 120 && total > 0 && total <= 1000 && (1...total).contains(index) &&
            (next.map { $0.valid && !$0.catalogue } ?? true)
    }
    var summary: String {
        [name, "Episode \(index) of \(total)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
