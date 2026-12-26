import Foundation
import Testing
@testable import Velvet

@MainActor
struct AuditLibraryTests {
    private func isolated(_ body: @MainActor (UserDefaults) async throws -> Void) async throws {
        let suite = "AuditLibraryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await body(defaults)
    }

    private func film() throws -> RecentTitle {
        let point = try #require(ResumePoint(path: "/watch/47", position: 37, duration: 250))
        return RecentTitle(name: "Synthetic", point: point)
    }

    @Test func lastSceneMovedBetweenFoldersPersistsAcrossUndoAndReopen() async throws {
        try await isolated { defaults in
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "Viewer")
            var scene = SceneBookmark(item: try film(), name: "Look", folder: "Old", notes: "Note")
            history.updateBookmark(scene)
            scene.folder = "New"
            history.updateBookmark(scene)
            #expect(history.folders == ["New"])
            history.updateBookmark(scene, remove: true)
            #expect(history.folders.isEmpty)
            history.undoBookmarkDeletion(scene.id)
            let reopened = WatchHistory(defaults: defaults)
            reopened.select(profile: "Viewer")
            #expect(reopened.folders == ["New"])
            let exported = try reopened.archive.exportData()
            let imported = try LibraryArchive.decode(exported)
            #expect(imported.bookmarks == [scene])
        }
    }

    @Test func editingThirdLibraryPreservesHealthyAndMalformedSiblings() async throws {
        try await isolated { defaults in
            let domain = "personalLibrary.v1"
            let key = ViewerPreferences.digest("Healthy")
            let sibling = ViewerPreferences.digest("Malformed")
            let film = SavedTitle(path: "/watch/44", name: "Synthetic")
            let intact = PersonalLibrary(favourites: [film])
            let encoded = try JSONEncoder().encode([key: [intact]])
            var raw = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            raw[sibling] = [["queue": "unexpected type", "favourites": [], "collections": []]]
            defaults.set(try JSONSerialization.data(withJSONObject: raw), forKey: domain)
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "Third")
            history.enqueue(film, at: .next)
            let rewritten = try #require(defaults.data(forKey: domain))
            let written = try #require(JSONSerialization.jsonObject(with: rewritten) as? [String: Any])
            #expect(written[ViewerPreferences.digest("Third")] != nil)
            let damaged = try #require(written[sibling] as? NSArray)
            #expect(damaged.isEqual(raw[sibling]))
            let reopened = WatchHistory(defaults: defaults)
            reopened.select(profile: "Healthy")
            #expect(reopened.personal == intact)
            reopened.select(profile: "Third")
            #expect(reopened.personal.queue == [film])
            reopened.select(profile: "Malformed")
            #expect(!reopened.recognized)
            #expect(reopened.storageIssue?.profile == sibling)
        }
    }

    @Test func restoresUndoAndRedoHidingAnImportedTitle() async throws {
        try await isolated { defaults in
            defaults.set(true, forKey: "libraryBackups")
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "Viewer")
            let key = try #require(history.profileKey)
            let title = try film()
            let input = LibraryArchive(titles: [title], bookmarks: [], personal: .init())
            try await history.importArchive(input, for: key) { true }
            #expect(history.unfinished == [title])
            history.hideFromResume(title)
            #expect(history.unfinished.isEmpty)
            #expect(history.titles.count == 1)
            try await history.restoreBackup(for: key) { true }
            #expect(history.unfinished == [title])
            try await history.restoreBackup(for: key) { true }
            #expect(history.unfinished.isEmpty)
            #expect(history.titles.first?.hiddenFromResume == true)
        }
    }

    @Test func ambiguousEquivalentNamesRequireVerifiedAvatars() async throws {
        try await isolated { defaults in
            let viewer = ViewerPreferences(defaults: defaults)
            let a = "Ren\u{00E9}"
            let b = "Rene\u{0301}"
            #expect(a == b)
            viewer.observePicker([["name": a], ["name": b]])
            let unresolved = [a, b].compactMap { viewer.identity($0, avatar: nil) }
            #expect(unresolved.isEmpty)
        }
    }

    @Test func independentImportsKeepBothCollectionsAndStableLabels() async throws {
        try await isolated { defaults in
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "Viewer")
            let key = try #require(history.profileKey)
            let local = TitleCollection(name: "Weekend")
            history.edit { $0.collections = [local] }
            let other = TitleCollection(name: "weekend", items: [SavedTitle(try film())])
            let input = LibraryArchive(titles: [], bookmarks: [], personal: .init(collections: [other]))
            let archive = try LibraryArchive.decode(input.exportData())
            try await history.importArchive(archive, for: key) { true }
            var renamed = other
            renamed.name = "weekend (2)"
            #expect(history.personal.collections == [local, renamed])
            let revision = history.libraryRevision
            try await history.importArchive(archive, for: key) { true }
            #expect(history.libraryRevision == revision)
            let reopened = WatchHistory(defaults: defaults)
            reopened.select(profile: "Viewer")
            #expect(reopened.personal.collections == [local, renamed])
        }
    }

    @Test func conflictingLongNamesRespectLengthAndExistingSuffixes() async throws {
        let name = String(repeating: "é", count: 80)
        let local = TitleCollection(name: name)
        let second = TitleCollection(name: String(name.prefix(76)) + " (2)")
        let incoming = TitleCollection(name: name.decomposedStringWithCanonicalMapping)
        let current = LibraryArchive(titles: [], bookmarks: [], personal: .init(collections: [local, second]))
        let other = LibraryArchive(titles: [], bookmarks: [], personal: .init(collections: [incoming]))
        let result = try await LibraryArchive.Change.merge(other).prepare(current: current, historyEnabled: true)
        let last = try #require(result?.personal.collections.last)
        #expect(last.id == incoming.id)
        #expect(last.name == String(name.prefix(76)) + " (3)")
        #expect(last.name.count == 80)
    }

    @Test func equivalentLegacyEpisodesKeepFirstOccurrencePerListOnLoadImportAndRestore() async throws {
        try await isolated { defaults in
            var first = SavedTitle(path: "/watch/47", name: "First")
            first.episode = EpisodeReference(season: "Season 1", number: "2", title: "Crème")
            var second = SavedTitle(path: first.path, name: "Second")
            second.episode = EpisodeReference(season: "Season 1", number: "2", title: "Cre\u{0300}me")
            var other = SavedTitle(path: "/watch/48", name: "Different path")
            other.episode = first.episode
            let group = TitleCollection(name: "Saved", items: [second, first])
            let personal = PersonalLibrary(queue: [first, other, second], favourites: [second, first], collections: [group])
            let key = ViewerPreferences.digest("Viewer")
            defaults.set(try JSONEncoder().encode([key: [personal]]), forKey: "personalLibrary.v1")
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "Viewer")
            #expect(history.personal.queue == [first, other])
            #expect(history.personal.favourites == [second])
            #expect(history.personal.collections.first?.items == [second])
            let legacy = LibraryArchive(titles: [], bookmarks: [], personal: personal)
            let decoded = try LibraryArchive.decode(JSONEncoder().encode(legacy))
            #expect(decoded.personal == history.personal)
            let empty = LibraryArchive(titles: [], bookmarks: [], personal: .init())
            let restored = try await LibraryArchive.Change.restore(legacy).prepare(current: empty, historyEnabled: true)
            #expect(restored == decoded)
            var invalid = legacy
            invalid.personal.queue = [first, first]
            let data = try JSONEncoder().encode(invalid)
            #expect(throws: LibraryError.invalid) { _ = try LibraryArchive.decode(data) }
        }
    }
}
