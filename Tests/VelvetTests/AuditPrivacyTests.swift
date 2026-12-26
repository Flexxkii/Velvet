import Foundation
import Playback
import Testing
@testable import Velvet

@MainActor
struct AuditPrivacyTests {
    private actor TemporaryStorage: AppLockStorage {
        var reads = 0
        var writes: [Bool] = []
        func read() throws -> LockEnrollment {
            reads += 1
            if reads == 1 { throw CocoaError(.fileReadNoPermission) }
            return .needsRepair
        }
        func write(_ value: Bool) { writes.append(value) }
    }

    @Test func authenticatedRetryRepairsAfterTemporaryStorageFailure() async throws {
        let suite = "VelvetAudit-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = TemporaryStorage()
        let lock = AppLock(defaults: defaults, domain: suite, storage: storage, forcedPolicy: { nil }, authenticate: { _ in true })
        await lock.prepare()
        #expect(lock.storageFailed && lock.ready && lock.enabled)
        let authorized = await lock.authorizeUnlock()
        #expect(authorized && !lock.storageFailed && lock.enabled && !lock.checking)
        #expect(await storage.reads == 2)
        #expect(await storage.writes == [true])
    }

    @Test func privateLaunchAllowsOnlyExplicitSaveThenSignOutClearsBackup() throws {
        let suite = "VelvetAudit-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "libraryBackups")
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Demo")
        history.setPrivacy(\.startPrivate, value: true)
        let session = WatchHistory(defaults: defaults)
        session.select(profile: "Demo")
        let movie = SavedTitle(path: "/watch/204", name: "Synthetic")
        session.enqueue(movie, at: .next)
        session.beginPlayback(movie.path)
        session.record(path: movie.path, title: movie.name, sample: Reading(["state": "Playing", "position": "120", "duration": "3600"]))
        session.recordSearch("Synthetic")
        let reopened = WatchHistory(defaults: defaults)
        reopened.select(profile: "Demo")
        #expect(reopened.privateViewing && reopened.hasBackup)
        #expect(reopened.personal.queue == [movie])
        #expect(reopened.searches.isEmpty && reopened.titles.isEmpty)
        reopened.signedOut()
        let replacement = WatchHistory(defaults: defaults)
        replacement.select(profile: "Demo")
        #expect(!replacement.privateViewing && !replacement.hasBackup && replacement.personal.queue.isEmpty)
    }

    @Test(arguments: ["clear", "erase", "signOut", "disable"])
    func deletionAlsoClearsUnreadableLegacyHistory(action: String) throws {
        let suite = "VelvetAudit-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = Data(#"{"demo":{"name":"Synthetic title","point":{"path":"/watch/204","position":10}}}"#.utf8)
        defaults.set(legacy, forKey: "recentTitles.v1")
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Demo")
        history.record(path: "/watch/204", title: "Test", sample: Reading(["state":"Playing", "position":"10", "duration":"90"]))
        let movie = SavedTitle(path: "/watch/204", name: "Synthetic")
        history.enqueue(movie, at: .next)
        if action == "disable" { defaults.set(false, forKey: "rememberTitles") }
        else if action == "clear" { history.clear() }
        else if action == "erase" { history.eraseViewerData() }
        else { history.signedOut() }
        let reopened = WatchHistory(defaults: defaults)
        reopened.select(profile: "Demo")
        #expect(reopened.titles.isEmpty)
        #expect(defaults.data(forKey: "recentTitles.v1") == nil)
        #expect(defaults.data(forKey: "recentTitles.v2") == nil)
        #expect(reopened.personal.queue == (action == "clear" || action == "disable" ? [movie] : []))
    }

    @Test func oneMalformedProfileDoesNotDiscardAnotherViewersPrivacy() throws {
        let suite = "VelvetAudit-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Demo")
        history.setPrivacy(\.hideInactive, value: true)
        history.setPrivacy(\.saveSearches, value: false)
        history.setPrivacy(\.startPrivate, value: true)
        let data = try #require(defaults.data(forKey: "profilePrivacy.v1"))
        var records = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        records[ViewerPreferences.digest("Other")] = [["startPrivate": true]]
        defaults.set(try JSONSerialization.data(withJSONObject: records), forKey: "profilePrivacy.v1")
        let reopened = WatchHistory(defaults: defaults)
        reopened.select(profile: "Demo")
        reopened.recordSearch("Synthetic")
        #expect(reopened.privateViewing)
        #expect(reopened.recognized && reopened.privacy.hideInactive)
        #expect(!reopened.privacy.saveSearches)
        #expect(reopened.searches.isEmpty)
    }
}
