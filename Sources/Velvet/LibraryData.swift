import Darwin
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
        (NetflixURL.isWatchPath(path) ||
         (episode == nil && path.wholeMatch(of: /\/title\/[0-9]{1,16}/) != nil)) &&
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 512 &&
        (episode?.valid ?? true) &&
        (duration.map { $0.isFinite && $0 > 0 && $0 <= 604_800 } ?? true) &&
        (artwork == nil || RecentTitle.imageURL(artwork?.absoluteString) != nil)
    }

    // Older exports prefixed the original UTF-8 length, before normalization.
    // Check their original keys so migration cannot hide a duplicate or bad item.
    fileprivate var legacyID: String {
        guard let episode else { return path }
        return path + "#" + [episode.season, episode.number, episode.title]
            .map { "\($0.utf8.count):\($0)" }.joined()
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

    mutating func normalizeLegacyEpisodes() {
        func keepFirst(_ items: inout [SavedTitle]) {
            var seen = Set<String>()
            items.removeAll { $0.episode != nil && !seen.insert($0.id).inserted }
        }
        keepFirst(&queue)
        keepFirst(&favourites)
        for index in collections.indices { keepFirst(&collections[index].items) }
    }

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

enum LibraryError: LocalizedError, Equatable {
    case invalid, tooLarge, tooManyEntries, profileChanged, libraryChanged
    var errorDescription: String? {
        switch self {
        case .invalid: "Choose an unmodified Velvet library export."
        case .tooLarge: "This library exceeds the 8 MiB limit."
        case .tooManyEntries: "Import allows 20 recent titles, 100 collections, 1,000 entries per list and 5,000 total entries including collections."
        case .profileChanged: "The active profile changed. Please try again."
        case .libraryChanged: "The library or its settings changed. Please try again."
        }
    }
}

struct LibraryArchive: Equatable, Codable {
    var version = 1
    var titles: [RecentTitle]
    var bookmarks: [SceneBookmark]
    var personal: PersonalLibrary
    static let maxBytes = 8 * 1024 * 1024

    @concurrent static func read(from url: URL) async throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        // Check the open file itself. A URL may cache an earlier size, and a
        // non-regular file must not block a worker while opening or reading.
        guard url.isFileURL else { throw LibraryError.invalid }
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw LibraryError.invalid }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw LibraryError.invalid }
        guard info.st_size <= maxBytes else { throw LibraryError.tooLarge }
        // Keep the read bounded even if the file grows after the size check.
        let data = try file.read(upToCount: maxBytes + 1) ?? Data()
        guard data.count <= maxBytes else { throw LibraryError.tooLarge }
        guard data.count == info.st_size else { throw LibraryError.invalid }
        try Task.checkCancellation()
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw LibraryError.tooLarge }
        guard var value = try? JSONDecoder().decode(Self.self, from: data) else { throw LibraryError.invalid }
        try value.checkImportLimits()
        try value.validate(legacyIDs: true)
        value.personal.normalizeLegacyEpisodes()
        return value
    }

    func checkImportLimits() throws {
        guard titles.count <= 20, personal.collections.count <= 100, bookmarks.count <= 1_000,
              personal.queue.count <= 1_000, personal.favourites.count <= 1_000 else { throw LibraryError.tooManyEntries }
        var total = titles.count + bookmarks.count + personal.queue.count + personal.favourites.count + personal.collections.count
        for group in personal.collections {
            guard group.items.count <= 1_000 else { throw LibraryError.tooManyEntries }
            total += group.items.count
        }
        guard total <= 5_000 else { throw LibraryError.tooManyEntries }
    }

    private func validate(legacyIDs: Bool = false) throws {
        func unique<T: Identifiable>(_ list: [T]) -> Bool { Set(list.map(\.id)).count == list.count }
        func valid(_ item: RecentTitle) -> Bool { item.point.valid && SavedTitle(item).valid && (item.seasonInfo?.valid ?? true) }
        guard version == 1, titles.count <= 20, unique(titles), titles.allSatisfy(valid),
              unique(bookmarks), bookmarks.allSatisfy({
                  valid($0.item) && !$0.name.isEmpty && $0.name.count <= 120 &&
                  ($0.folder?.count ?? 0) <= 80 && ($0.notes?.count ?? 0) <= 2000
              }), unique(personal.collections),
              personal.collections.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 80 }),
              ([personal.queue, personal.favourites] + personal.collections.map(\.items))
                .allSatisfy({ items in
                    items.allSatisfy(\.valid) &&
                        (legacyIDs ? Set(items.map(\.legacyID)).count == items.count : unique(items))
                })
        else { throw LibraryError.invalid }
    }

    // Existing local libraries and their backups may predate the import limits.
    func exportData() throws -> Data {
        try validate()
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxBytes else { throw LibraryError.tooLarge }
        return data
    }

    enum Change {
        case merge(LibraryArchive)
        case restore(LibraryArchive)

        @concurrent func prepare(current: LibraryArchive, historyEnabled: Bool) async throws -> LibraryArchive? {
            try Task.checkCancellation()
            var result = current
            switch self {
            case .merge(let incoming):
                try current.checkImportLimits()
                try incoming.checkImportLimits()
                result.merge(incoming, historyEnabled: historyEnabled)
                try result.checkImportLimits()
            case .restore(let backup):
                result = backup
                if !historyEnabled { result.titles = [] }
                try result.validate(legacyIDs: true)
                result.personal.normalizeLegacyEpisodes()
            }
            guard result != current else { return nil }
            _ = try result.exportData()
            return result
        }
    }

    /// Keep local order, edits and playback positions. Re-imports are idempotent.
    private mutating func merge(_ incoming: Self, historyEnabled: Bool) {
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
        var indices: [UUID: Int] = [:]
        for (index, group) in personal.collections.enumerated() { indices[group.id] = index }
        for var group in incoming.personal.collections {
            if let index = indices[group.id] {
                append(group.items, to: &personal.collections[index].items)
            } else {
                let base = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
                group.name = base
                var number = 2
                while personal.collections.contains(where: {
                    $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        .localizedCaseInsensitiveCompare(group.name) == .orderedSame
                }) {
                    let suffix = " (\(number))"
                    group.name = String(base.prefix(80 - suffix.count)) + suffix
                    number += 1
                }
                indices[group.id] = personal.collections.count
                personal.collections.append(group)
            }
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
