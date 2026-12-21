import Foundation
import Testing
@testable import iNetflix

@MainActor
struct LibraryTests {
    private let one = SavedTitle(path: "/watch/1", name: "One")
    private let two = SavedTitle(path: "/watch/2", name: "Two")

    private func isolated(_ test: (WatchHistory, UserDefaults) throws -> Void) throws {
        let suite = "LibraryTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Viewer")
        try test(history, defaults)
    }

    @Test func queueCollectionAndFavouriteAreIsolatedAndPersisted() throws {
        try isolated { history, defaults in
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

    @Test func oldBookmarksMigrateAndNotesRoundTripWithoutProfileOrAccountData() throws {
        try isolated { history, defaults in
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
            #expect(throws: LibraryError.self) { try history.importArchive(data, for: key) }
            #expect(history.bookmarks.isEmpty)
        }
    }

    @Test func importKeepsLocalValuesAndRespectsHistoryOptOut() throws {
        try isolated { history, defaults in
            let key = try #require(history.profileKey)
            let point = try #require(ResumePoint(path: one.path, position: 5, duration: 10))
            let title = RecentTitle(name: one.name, point: point)
            var scene = SceneBookmark(item: title, name: "Local")
            history.updateBookmark(scene)
            scene.name = "Older"
            history.toggle(two, in: .queue)
            let input = LibraryArchive(titles: [title], bookmarks: [scene], personal: PersonalLibrary(queue: [one, two]))
            let data = try JSONEncoder().encode(input)
            defaults.set(false, forKey: "rememberTitles")
            try history.importArchive(data, for: key)
            try history.importArchive(data, for: key)
            #expect(history.titles.isEmpty)
            #expect(history.personal.queue == [two, one])
            #expect(history.bookmarks.map(\.name) == ["Local"])
            defaults.set(true, forKey: "rememberTitles")
            try history.importArchive(data, for: key)
            #expect(history.titles == [title])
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

    @Test func backupRestoreClearAndErasure() throws {
        try isolated { history, defaults in
            history.toggle(one, in: .queue)
            #expect(!history.hasBackup)
            let key = try #require(history.profileKey)
            defaults.set(true, forKey: "libraryBackups")
            history.toggle(one, in: .queue)
            #expect(history.hasBackup)
            history.select(profile: "Second")
            #expect(!history.hasBackup)
            history.select(profile: "Viewer")
            try history.restoreBackup(for: key)
            #expect(history.personal.queue == [one])
            history.clear()
            #expect(!history.hasBackup)
            #expect(history.personal.queue == [one])
            history.eraseViewerData(whileWatching: one.path)
            history.record(path: one.path, title: one.name, sample: Reading(["state": "Playing", "duration": "90", "position": "15"]))
            #expect(history.titles.isEmpty && history.personal.queue.isEmpty && !history.hasBackup)
        }
    }

    @Test func restoreReversesEditsAndCanBeUndone() throws {
        try isolated { history, defaults in
            defaults.set(true, forKey: "libraryBackups")
            let key = try #require(history.profileKey)
            let point = try #require(ResumePoint(path: one.path, position: 5, duration: 10))
            var scene = SceneBookmark(item: RecentTitle(name: "Title", point: point), name: "Scene", notes: "First")
            history.updateBookmark(scene)
            scene.notes = "Second"
            history.updateBookmark(scene)
            try history.restoreBackup(for: key)
            #expect(history.bookmarks.first?.notes == "First")
            try history.restoreBackup(for: key)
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
