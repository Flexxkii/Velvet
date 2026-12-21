import Foundation
import Testing
@testable import Velvet

@MainActor
struct LibraryTests {
    private let one = SavedTitle(path: "/watch/1", name: "One")
    private let two = SavedTitle(path: "/watch/2", name: "Two")

    private func isolated(_ test: @MainActor (WatchHistory, UserDefaults) async throws -> Void) async throws {
        let suite = "LibraryTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Viewer")
        try await test(history, defaults)
    }

    @Test func queueCollectionAndFavouriteAreIsolatedAndPersisted() async throws {
        try await isolated { history, defaults in
            let group = TitleCollection(name: "Evening")
            history.edit { $0.collections.append(group) }
            history.toggle(one, in: .collection(group.id))
            history.toggle(two, in: .favourites)
            history.toggle(one, in: .queue)
            history.toggle(two, in: .queue)
            history.moveQueue(from: [1], to: 0)
            #expect(history.personal.queue == [two, one])
            #expect(history.personal.next(after: two.id) == one)
            history.moveQueue(from: [9], to: 1)
            history.select(profile: "Second")
            #expect(history.personal == PersonalLibrary())
            history.select(profile: nil)
            history.toggle(one, in: .queue)
            #expect(history.personal == PersonalLibrary())
            let reopened = WatchHistory(defaults: defaults)
            reopened.select(profile: "Viewer")
            #expect(reopened.personal.queue == [two, one])
            reopened.beginPlayback(two.path)
            #expect(reopened.personal.queue == [one])
            #expect(reopened.personal.favourites == [two])
            #expect(reopened.personal.items(in: .collection(group.id)) == [one])
            reopened.signedOut()
            history.select(profile: "Viewer")
            #expect(history.personal == PersonalLibrary())
        }
    }

    @Test func oldBookmarksMigrateAndNotesRoundTripWithoutProfileOrAccountData() async throws {
        try await isolated { history, defaults in
            let key = try #require(history.profileKey)
            let point = try #require(ResumePoint(path: one.path, position: 5, duration: 10))
            let title = RecentTitle(name: one.name, point: point)
            var scene = SceneBookmark(item: title, name: "Old")
            let old = try JSONEncoder().encode([key: [scene]])
            #expect(!String(decoding: old, as: UTF8.self).contains("folder"))
            defaults.set(old, forKey: "sceneBookmarks.v1")
            history.select(profile: nil)
            history.select(profile: "Viewer")
            #expect(history.bookmarks == [scene])
            scene.notes = "Opening shot"
            scene.folder = "Nature"
            history.updateBookmark(scene)
            #expect(history.folders == ["Nature"])
            history.toggle(one, in: .queue)
            let data = try JSONEncoder().encode(history.archive)
            #expect(!String(decoding: data, as: UTF8.self).contains("Viewer"))
            #expect(try LibraryArchive.decode(data) == history.archive)
            history.select(profile: "Second")
            let incoming = try LibraryArchive.decode(data)
            await #expect(throws: LibraryError.profileChanged) {
                try await history.importArchive(incoming, for: key) { true }
            }
            #expect(history.bookmarks.isEmpty)
        }
    }

    @Test func undoBookmarkDeletionRestoresSceneInPlaceAndPersistsOnce() async throws {
        try await isolated { history, defaults in
            let point = try #require(ResumePoint(path: one.path, position: 15.75, duration: 90))
            let title = RecentTitle(name: one.name, point: point)
            let scene = SceneBookmark(item: title, name: "Lookout", folder: "Ocean", notes: "Ship on horizon")
            let original = [SceneBookmark(item: title, name: "Newest"), scene, SceneBookmark(item: title, name: "Oldest")]
            for item in original.reversed() { history.updateBookmark(item) }
            history.updateBookmark(scene, remove: true)
            #expect(history.deletedBookmark?.scene == scene)
            #expect(history.archive.bookmarks == [original[0], original[2]])
            let beforeUndo = WatchHistory(defaults: defaults)
            beforeUndo.select(profile: "Viewer")
            #expect(beforeUndo.deletedBookmark == nil)
            #expect(beforeUndo.bookmarks == history.bookmarks)
            history.undoBookmarkDeletion(scene.id)
            history.undoBookmarkDeletion(scene.id)
            #expect(history.deletedBookmark == nil)
            #expect(history.bookmarks == original)
            let restored = WatchHistory(defaults: defaults)
            restored.select(profile: "Viewer")
            #expect(restored.bookmarks == original)
        }
    }

    @Test func bookmarkUndoOnlyAppliesToTheLatestDeletion() async throws {
        try await isolated { history, _ in
            let point = try #require(ResumePoint(path: one.path, position: 5, duration: 10))
            let title = RecentTitle(name: one.name, point: point)
            let first = SceneBookmark(item: title, name: "First")
            let second = SceneBookmark(item: title, name: "Second")
            history.updateBookmark(first)
            history.updateBookmark(second)
            history.updateBookmark(first, remove: true)
            history.updateBookmark(second, remove: true)
            history.undoBookmarkDeletion(first.id)
            #expect(history.bookmarks.isEmpty)
            #expect(history.deletedBookmark?.scene == second)
            var replacement = second
            replacement.name = "Edited"
            history.updateBookmark(replacement)
            history.updateBookmark(second, remove: true)
            history.undoBookmarkDeletion(second.id)
            #expect(history.deletedBookmark == nil)
            #expect(history.bookmarks == [replacement])
        }
    }

    @Test func bookmarkUndoIsDiscardedWhenLeavingBookmarksOrChangingViewerData() async throws {
        try await isolated { history, _ in
            let point = try #require(ResumePoint(path: one.path, position: 5, duration: 10))
            let scene = SceneBookmark(item: RecentTitle(name: one.name, point: point), name: "One")
            let key = try #require(history.profileKey)
            let archive = LibraryArchive(titles: [], bookmarks: [], personal: PersonalLibrary(queue: [one]))
            let changes: [@MainActor () async throws -> Void] = [
                { history.discardBookmarkUndo() },
                { history.setPrivate(true) },
                { try await history.importArchive(archive, for: key) { true } },
                { history.eraseViewerData() },
                { history.select(profile: "Another viewer") }
            ]
            for change in changes {
                history.updateBookmark(scene)
                history.updateBookmark(scene, remove: true)
                #expect(history.deletedBookmark != nil)
                try await change()
                #expect(history.deletedBookmark == nil)
                history.undoBookmarkDeletion(scene.id)
                #expect(history.bookmarks.isEmpty)
            }
        }
    }

    @Test func importKeepsLocalValuesAndRespectsHistoryOptOut() async throws {
        try await isolated { history, defaults in
            let key = try #require(history.profileKey)
            let point = try #require(ResumePoint(path: one.path, position: 5, duration: 10))
            let title = RecentTitle(name: one.name, point: point)
            var scene = SceneBookmark(item: title, name: "Local")
            history.updateBookmark(scene)
            scene.name = "Older"
            history.toggle(two, in: .queue)
            let input = LibraryArchive(titles: [title], bookmarks: [scene], personal: PersonalLibrary(queue: [one, two]))
            defaults.set(false, forKey: "rememberTitles")
            try await history.importArchive(input, for: key) { true }
            try await history.importArchive(input, for: key) { true }
            #expect(history.titles.isEmpty)
            #expect(history.personal.queue == [two, one])
            #expect(history.bookmarks.map(\.name) == ["Local"])
            defaults.set(true, forKey: "rememberTitles")
            try await history.importArchive(input, for: key) { true }
            #expect(history.titles == [title])
        }
    }

    @Test func importRejectsOverBudgetListsBeforeMerging() throws {
        let items = (1...1_001).map { SavedTitle(path: "/watch/\($0)", name: "One") }
        let groups = (1...101).map { TitleCollection(name: "List \($0)") }
        let title = RecentTitle(name: "One", point: try #require(ResumePoint(path: one.path, position: 5, duration: 10)))
        let scenes = (1...1_001).map { SceneBookmark(item: title, name: "Scene \($0)") }
        let empty = LibraryArchive(titles: [], bookmarks: [], personal: .init())
        var large = empty
        func reject(_ archive: LibraryArchive) throws {
            let bytes = try JSONEncoder().encode(archive)
            #expect(throws: LibraryError.tooManyEntries) { _ = try LibraryArchive.decode(bytes) }
        }
        large.titles = Array(repeating: title, count: 21)
        try reject(large)
        large = empty
        large.bookmarks = scenes
        try reject(large)
        large = empty
        large.personal.queue = items
        try reject(large)
        #expect(try !large.exportData().isEmpty)
        large.personal = PersonalLibrary(favourites: items)
        try reject(large)
        large.personal = PersonalLibrary(collections: groups)
        try reject(large)
        large.personal.collections = [TitleCollection(name: "List", items: items)]
        try reject(large)
        large.personal.collections = groups.prefix(5).map { TitleCollection(id: $0.id, name: $0.name, items: Array(items.prefix(1_000))) }
        try reject(large)
    }

    @Test func fileImportLimitsAndIdempotentMergeAtCapacity() async throws {
        let items = (1...49).map { SavedTitle(path: "/watch/\($0)", name: "Title") }
        let groups = (1...100).map { TitleCollection(name: "List \($0)", items: items) }
        let input = LibraryArchive(titles: [], bookmarks: [], personal: .init(collections: groups))
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(input).write(to: file)
        let archive = try await LibraryArchive.read(from: file)
        try await isolated { history, defaults in
            let key = try #require(history.profileKey)
            history.edit { $0.collections = [TitleCollection(id: groups[0].id, name: "Local", items: [two])] }
            defaults.set(true, forKey: "libraryBackups")
            try await history.importArchive(archive, for: key) { true }
            let revision = history.libraryRevision
            #expect(history.personal.collections.count == 100)
            #expect(history.personal.collections.first?.name == "Local")
            let expected = [two] + items.filter { $0.id != two.id }
            #expect(history.personal.collections.first?.items == expected)
            try await history.importArchive(archive, for: key) { true }
            let extra = LibraryArchive(titles: [], bookmarks: [], personal: .init(queue: [one]))
            await #expect(throws: LibraryError.tooManyEntries) {
                try await history.importArchive(extra, for: key) { true }
            }
            #expect(history.libraryRevision == revision)
            #expect(history.personal.queue.isEmpty)
            try await history.restoreBackup(for: key) { true }
            #expect(history.personal.collections.count == 1)
            #expect(history.personal.collections.first?.items == [two])
        }
        try Data(count: LibraryArchive.maxBytes + 1).write(to: file)
        await #expect(throws: LibraryError.tooLarge) { _ = try await LibraryArchive.read(from: file) }
        await #expect(throws: LibraryError.invalid) { _ = try await LibraryArchive.read(from: file.deletingLastPathComponent()) }
    }

    @Test func cancelledImportPreservesAnExistingLibraryAndItsBackup() async throws {
        try await isolated { history, defaults in
            let key = try #require(history.profileKey)
            let groups = (1...101).map { TitleCollection(name: "List \($0)") }
            history.edit { $0.collections = groups }
            defaults.set(true, forKey: "libraryBackups")
            history.edit { $0.collections.removeAll() }
            let input = LibraryArchive(titles: [], bookmarks: [], personal: .init(queue: [one]))
            let pending = Task { @MainActor in
                try await history.importArchive(input, for: key) { true }
            }
            pending.cancel()
            await #expect(throws: CancellationError.self) { try await pending.value }
            #expect(history.personal.queue.isEmpty)
            try await history.restoreBackup(for: key) { true }
            #expect(history.personal.collections == groups)
        }
    }

    @Test func importRechecksAccessEditsAndHistoryBeforePublishing() async throws {
        try await isolated { history, defaults in
            let key = try #require(history.profileKey)
            let input = LibraryArchive(titles: [], bookmarks: [], personal: .init(queue: [one]))
            // Change state on the second access check, after background preparation.
            var open = true
            await #expect(throws: LibraryError.profileChanged) {
                try await history.importArchive(input, for: key) {
                    defer { open = false }
                    return open
                }
            }
            for change in [{ history.toggle(two, in: .queue) }, { defaults.set(false, forKey: "rememberTitles") }] {
                var prepared = false
                await #expect(throws: LibraryError.libraryChanged) {
                    try await history.importArchive(input, for: key) {
                        if prepared { change() }
                        prepared = true
                        return true
                    }
                }
                #expect(history.personal.queue == [two])
            }
            #expect(history.libraryRevision == 0)
        }
    }

    @Test func rejectUntrustedArtworkPathsInvalidVersionsAndDuplicateIDs() throws {
        let forged = SavedTitle(path: "/watch/42", name: "Bad", artwork: URL(string: "https://example.net/image.jpg"))
        for items in [[forged], [SavedTitle(path: "/logout", name: "Bad")], [one, one]] {
            let input = LibraryArchive(titles: [], bookmarks: [], personal: PersonalLibrary(queue: items))
            let bytes = try JSONEncoder().encode(input)
            #expect(throws: LibraryError.self) { _ = try LibraryArchive.decode(bytes) }
        }
        let input = LibraryArchive(version: 99, titles: [], bookmarks: [], personal: .init())
        let bytes = try JSONEncoder().encode(input)
        #expect(throws: LibraryError.self) { _ = try LibraryArchive.decode(bytes) }
    }

    @Test func backupRestoreClearAndErasure() async throws {
        try await isolated { history, defaults in
            history.toggle(one, in: .queue)
            #expect(!history.hasBackup)
            let key = try #require(history.profileKey)
            defaults.set(true, forKey: "libraryBackups")
            history.toggle(one, in: .queue)
            #expect(history.hasBackup)
            history.select(profile: "Second")
            #expect(!history.hasBackup)
            history.select(profile: "Viewer")
            try await history.restoreBackup(for: key) { true }
            #expect(history.personal.queue == [one])
            history.clear()
            #expect(!history.hasBackup)
            #expect(history.personal.queue == [one])
            history.eraseViewerData(whileWatching: one.path)
            history.record(path: one.path, title: one.name, sample: Reading(["state": "Playing", "duration": "90", "position": "15"]))
            #expect(history.titles.isEmpty && history.personal.queue.isEmpty && !history.hasBackup)
        }
    }

    @Test func restoreReversesEditsAndCanBeUndone() async throws {
        try await isolated { history, defaults in
            defaults.set(true, forKey: "libraryBackups")
            let key = try #require(history.profileKey)
            let point = try #require(ResumePoint(path: one.path, position: 5, duration: 10))
            var scene = SceneBookmark(item: RecentTitle(name: "Title", point: point), name: "Scene", notes: "First")
            history.updateBookmark(scene)
            scene.notes = "Second"
            history.updateBookmark(scene)
            try await history.restoreBackup(for: key) { true }
            #expect(history.bookmarks.first?.notes == "First")
            try await history.restoreBackup(for: key) { true }
            #expect(history.bookmarks.first?.notes == "Second")
        }
    }

    @Test func queueOnlyAdvancesAfterUninterruptedCountdownWithMatchingProfile() {
        var queue = QueuePlayback()
        @discardableResult func sample(_ now: Double, _ state: String = "Playing", auto: Bool = true,
                                      profile: String? = "A", allow: Bool = true, card: Bool = true) -> QueuePlayback.Offer? {
            queue.observe(path: one.id, profile: profile, next: two, state: state, remaining: 15,
                          postplay: card, allowed: allow, automatic: auto, now: now)
        }
        sample(0, card: false)
        #expect(queue.offer?.item == two && queue.offer?.countdown == nil)
        sample(1, auto: false)
        #expect(queue.offer?.countdown == nil)
        sample(2)
        sample(3, "Paused")
        #expect(queue.offer == nil)
        sample(4)
        sample(6, allow: false)
        #expect(queue.offer == nil)
        sample(7)
        sample(14)
        #expect(queue.offer?.countdown == 5)
        sample(15, profile: nil)
        #expect(queue.offer == nil)
        sample(16, profile: "B")
        for t in 17...21 { sample(Double(t), "Ended") }
        #expect(queue.offer?.countdown == 1)
        let due = sample(22, "Ended")
        #expect(due?.item == two && due?.profile == "A")
        queue.cancel()
        sample(23)
        #expect(queue.offer == nil)
    }
}
