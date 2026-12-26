import Foundation
import Testing
@testable import Velvet

@MainActor
struct ViewerStoreTests {
    private func isolated(_ test: (UserDefaults) throws -> Void) throws {
        let suite = "ViewerStoreTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try test(defaults)
    }

    private let movie = SavedTitle(path: "/watch/9", name: "Test")
    private let playing = Reading(["state": "Playing", "position": "32", "duration": "90"])

    private func populate(_ history: WatchHistory, name: String) throws {
        history.select(profile: name)
        history.toggle(movie, in: .favourites)
        history.enqueue(movie, at: .next)
        history.recordSearch(name)
        history.record(path: movie.path, title: movie.name, sample: playing)
        let item = try #require(history.recent)
        history.updateBookmark(SceneBookmark(item: item, name: name))
        history.setPrivacy(\.hideInactive, value: true)
    }

    @Test(arguments: ViewerStore.allCases)
    func malformedSiblingDoesNotPreventSavingOrRestoringAnotherViewer(_ store: ViewerStore) throws {
        try isolated { defaults in
            defaults.set(true, forKey: "libraryBackups")
            let history = WatchHistory(defaults: defaults)
            if store == .searches {
                // Healthy opts out below, which deletes that viewer's searches.
                history.select(profile: "Search keeper")
                history.recordSearch("Keep this")
            }
            try populate(history, name: "Healthy")
            history.setPrivacy(\.saveSearches, value: false)
            history.setPrivacy(\.startPrivate, value: true)
            let key = ViewerPreferences.digest("Broken")
            let bytes = try #require(defaults.data(forKey: store.rawValue))
            var records = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            records[key] = [["bad": "fixture"]]
            defaults.set(try JSONSerialization.data(withJSONObject: records), forKey: store.rawValue)
            let third = WatchHistory(defaults: defaults)
            try populate(third, name: "Third")
            let reopened = WatchHistory(defaults: defaults)
            reopened.select(profile: "Third")
            #expect(reopened.personal.queue == [movie])
            #expect(reopened.bookmarks.first?.name == "Third")
            #expect(reopened.searches == ["Third"])
            #expect(reopened.hasBackup && reopened.recent?.id == movie.id)
            reopened.select(profile: "Healthy")
            #expect(reopened.recognized && reopened.privateViewing)
            #expect(reopened.privacy.hideInactive && !reopened.privacy.saveSearches)
            #expect(reopened.personal.favourites == [movie])
            #expect(reopened.bookmarks.first?.name == "Healthy")
            reopened.select(profile: "Broken")
            let issue = try #require(reopened.storageIssue)
            #expect(!issue.affectsAllProfiles && issue.stores == [store.label])
            reopened.recoverStorage(issue)
            #expect(reopened.recognized && reopened.storageIssue == nil)
            reopened.select(profile: "Healthy")
            #expect(reopened.personal.favourites == [movie])
            if store == .searches {
                reopened.select(profile: "Search keeper")
                #expect(reopened.searches == ["Keep this"])
            }
        }
    }

    @Test(arguments: ViewerStore.allCases)
    func unreadableContainerStaysUntouchedUntilExplicitResetAndErasure(_ store: ViewerStore) throws {
        try isolated { defaults in
            let raw = Data("truncated".utf8)
            defaults.set(raw, forKey: store.rawValue)
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "A")
            let issue = try #require(history.storageIssue)
            #expect(issue.affectsAllProfiles && !history.recognized)
            history.setPrivate(false)
            history.recordSearch("Hidden")
            history.record(path: movie.path, title: movie.name, sample: playing)
            history.enqueue(movie, at: .next)
            #expect(history.privateViewing && history.privacy.hideInactive && !history.privacy.saveSearches)
            #expect(history.searches.isEmpty && history.titles.isEmpty && history.personal.queue.isEmpty)
            #expect(defaults.data(forKey: store.rawValue) == raw)
            history.select(profile: "B")
            history.recoverStorage(issue)
            #expect(defaults.data(forKey: store.rawValue) == raw)
            let current = try #require(history.storageIssue)
            history.recoverStorage(current)
            #expect(history.recognized && history.storageIssue == nil)
            let saved = try #require(defaults.dictionaryRepresentation().keys.first { $0.hasPrefix(store.rawValue + ".recovery.") })
            #expect(defaults.data(forKey: saved) == raw)
            history.eraseViewerData()
            #expect(defaults.object(forKey: saved) == nil)
        }
    }

    @Test func damageAfterSelectionStopsAnEditWithoutReplacingTheBrokenBytes() throws {
        try isolated { defaults in
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "Viewer")
            let raw = Data("invalid".utf8)
            defaults.set(raw, forKey: ViewerStore.personal.rawValue)
            history.enqueue(movie, at: .next)
            #expect(history.storageIssue != nil && history.personal.queue.isEmpty)
            #expect(defaults.data(forKey: ViewerStore.personal.rawValue) == raw)
            history.signedOut()
            #expect(history.storageIssue == nil && !history.recognized)
            #expect(defaults.data(forKey: ViewerStore.personal.rawValue) == nil)
        }
    }

    @Test func clearingDamagedStoresRefreshesOnlyTheAffectedWarnings() throws {
        try isolated { defaults in
            for store in [ViewerStore.searches, .history, .backups] {
                defaults.set(Data("damaged".utf8), forKey: store.rawValue)
            }
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "Viewer")
            #expect(history.storageIssue?.damage.count == 3)
            history.clearSearches()
            #expect(history.storageIssue?.damage.count == 2 && !history.recognized)
            history.clearBackups()
            #expect(history.storageIssue?.stores == [ViewerStore.history.label])
            history.clear()
            #expect(history.storageIssue == nil && history.recognized && history.titles.isEmpty)
        }
    }

    enum CurrentHistory: CaseIterable { case truncated, wrongType, invalidPosition }

    @Test(arguments: CurrentHistory.allCases)
    func legacyHistorySurvivesUnreadableCurrentHistoryUntilConfirmedRecovery(_ current: CurrentHistory) throws {
        try isolated { defaults in
            let key = ViewerPreferences.digest("A")
            let point = try #require(ResumePoint(path: movie.path, position: 5, duration: 10))
            let old = RecentTitle(name: "Recoverable", point: point)
            let legacy = try JSONEncoder().encode([key: old])
            let malformed: Data
            switch current {
            case .truncated: malformed = Data("truncated".utf8)
            case .wrongType: malformed = try JSONEncoder().encode([key: ["invalid"]])
            case .invalidPosition:
                let record: [String: Any] = ["name": old.name,
                    "point": ["path": movie.path, "position": 11, "duration": 10]]
                malformed = try JSONSerialization.data(withJSONObject: [key: [record]])
            }
            defaults.set(legacy, forKey: ViewerStore.legacyHistory)
            defaults.set(malformed, forKey: ViewerStore.history.rawValue)
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "A")
            let issue = try #require(history.storageIssue)
            #expect(issue.affectsAllProfiles == (current == .truncated))
            #expect(defaults.data(forKey: ViewerStore.legacyHistory) == legacy)
            #expect(defaults.data(forKey: ViewerStore.history.rawValue) == malformed)
            history.recoverStorage(issue)
            #expect(history.storageIssue == nil && history.recent == old)
            #expect(defaults.object(forKey: ViewerStore.legacyHistory) == nil)
            let reopened = WatchHistory(defaults: defaults)
            reopened.select(profile: "A")
            #expect(reopened.recent == old)
        }
    }

    @Test func validLegacyRecordsMigrateAlongsideDamageWithoutReplacingNewerHistory() throws {
        try isolated { defaults in
            let a = ViewerPreferences.digest("A")
            let b = ViewerPreferences.digest("B")
            let point = try #require(ResumePoint(path: movie.path, position: 5, duration: 10))
            let old = RecentTitle(name: "Original", point: point)
            let new = RecentTitle(name: "Current", point: point)
            let bytes = try JSONEncoder().encode([a: old, b: old])
            var records = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            records["damaged"] = ["name": "Incomplete"]
            defaults.set(try JSONSerialization.data(withJSONObject: records), forKey: ViewerStore.legacyHistory)
            defaults.set(try JSONEncoder().encode([b: [new]]), forKey: ViewerStore.history.rawValue)
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "A")
            #expect(history.recent == old)
            history.select(profile: "B")
            #expect(history.recent == new)
            let remaining = try #require(defaults.data(forKey: ViewerStore.legacyHistory))
            let malformed = try JSONDecoder().decode([String: [String: String]].self, from: remaining)
            #expect(malformed == ["damaged": ["name": "Incomplete"]])
            history.clear()
            #expect(defaults.object(forKey: ViewerStore.legacyHistory) == nil)
        }
    }

    @Test(arguments: [false, true])
    func clearingProfileSearchesRemovesOnlyThatViewersRecoveryCopies(disable: Bool) throws {
        try isolated { defaults in
            let store = ViewerStore.searches
            let a = ViewerPreferences.digest("A")
            let b = ViewerPreferences.digest("B")
            let history = WatchHistory(defaults: defaults)
            let whole = Data("truncated".utf8)
            defaults.set(whole, forKey: store.rawValue)
            history.select(profile: "A")
            history.recoverStorage(try #require(history.storageIssue))
            history.select(profile: nil)
            let broken = try JSONEncoder().encode([a: [1], b: [2]])
            defaults.set(broken, forKey: store.rawValue)
            for name in ["B", "A"] {
                history.select(profile: name)
                history.recoverStorage(try #require(history.storageIssue))
                history.recordSearch(name)
            }
            func copies() -> [Data] {
                defaults.dictionaryRepresentation().compactMap { key, value in
                    key.hasPrefix(store.rawValue + ".recovery.") ? value as? Data : nil
                }
            }
            #expect(copies().count == 3)
            if disable { history.setPrivacy(\.saveSearches, value: false) }
            else { history.clearProfileSearches() }
            #expect(history.searches.isEmpty)
            let remaining = copies()
            #expect(remaining.count == 2 && remaining.contains(whole))
            let other = try #require(remaining.first { $0 != whole })
            let decoded = try JSONDecoder().decode([String: [Int]].self, from: other)
            #expect(decoded == [b: [2]])
            history.select(profile: "B")
            #expect(history.searches == ["B"])
            history.clearSearches()
            #expect(copies().isEmpty)
        }
    }

    @Test func retryUsesRepairedRecordAndNeverExposesDataWithEmptyPrivacyRecord() throws {
        try isolated { defaults in
            let original = WatchHistory(defaults: defaults)
            original.select(profile: "A")
            #expect(original.privacy == ProfilePrivacy() && !original.privateViewing)
            original.enqueue(movie, at: .last)
            original.setPrivacy(\.saveSearches, value: false)
            let key = ViewerStore.privacy.rawValue
            let repaired = try #require(defaults.data(forKey: key))
            defaults.set(try JSONEncoder().encode([ViewerPreferences.digest("A"): [ProfilePrivacy]()]), forKey: key)
            let history = WatchHistory(defaults: defaults)
            history.select(profile: "A")
            #expect(!history.recognized && history.personal.queue.isEmpty)
            defaults.set(repaired, forKey: key)
            history.retryStorage()
            #expect(history.recognized && !history.privacy.saveSearches)
            #expect(history.personal.queue == [movie])
        }
    }
}
