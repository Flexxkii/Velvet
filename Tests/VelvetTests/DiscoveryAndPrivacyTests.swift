import Foundation
import Playback
import Testing
@testable import Velvet

@MainActor
struct DiscoveryAndPrivacyTests {
    private let sample = Reading(["state": "Playing", "position": "120", "duration": "3600"])
    private let one = "/watch/100"
    private let two = "/watch/101"

    private actor Storage: AppLockStorage {
        var state: LockEnrollment
        let unavailable: Bool
        let readOnly: Bool
        init(_ state: LockEnrollment = .neverConfigured, unavailable: Bool = false, readOnly: Bool = false) {
            self.state = state
            self.unavailable = unavailable
            self.readOnly = readOnly
        }
        func read() throws -> LockEnrollment {
            if unavailable { throw CocoaError(.fileReadNoPermission) }
            return state
        }
        func write(_ enabled: Bool) throws {
            if unavailable || readOnly { throw CocoaError(.fileWriteNoPermission) }
            state = enabled ? .enabled : .disabled
        }
    }

    @Test func authenticationFailureDoesNotChangeTheLock() async throws {
        let suite = "Gate-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = Storage()
        let declined = AppLock(defaults: defaults, domain: suite, storage: storage, authenticate: { _ in false })
        #expect(!declined.ready && declined.enabled)
        await declined.prepare()
        await declined.setEnabled(true)
        #expect(!declined.enabled && declined.failed && !defaults.bool(forKey: AppLock.key))
        #expect(await storage.state == .neverConfigured)
        let accepted = AppLock(defaults: defaults, domain: suite, storage: storage, authenticate: { _ in true })
        await accepted.prepare()
        await accepted.setEnabled(true)
        #expect(accepted.enabled && !accepted.failed && defaults.bool(forKey: AppLock.key))
        defaults.set(false, forKey: AppLock.key)
        let restarted = AppLock(defaults: defaults, domain: suite, storage: storage, authenticate: { _ in false })
        await restarted.prepare()
        await restarted.setEnabled(false)
        #expect(restarted.enabled && restarted.failed)
        #expect(await storage.state == .enabled)
        defaults.removePersistentDomain(forName: suite)
        let cleared = AppLock(defaults: defaults, domain: suite, storage: storage, authenticate: { _ in false })
        await cleared.prepare()
        #expect(cleared.enabled)
        await accepted.setEnabled(false)
        #expect(await storage.state == .disabled)
        #expect(!defaults.bool(forKey: AppLock.key))
    }

    @Test func temporaryPreferencesCannotDisableSavedAppLock() async throws {
        let suite = "Gate-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: AppLock.key)
        defaults.set(5, forKey: "lockMinutes")
        defaults.setVolatileDomain([AppLock.key: false, "lockMinutes": 0], forName: UserDefaults.argumentDomain)

        #expect(!defaults.bool(forKey: AppLock.key))
        #expect(defaults.integer(forKey: "lockMinutes") == 0)
        let storage = Storage()
        let lock = AppLock(defaults: defaults, domain: suite, storage: storage, authenticate: { _ in true })
        await lock.prepare()
        #expect(lock.enabled && lock.idleMinutes == 5)
        #expect(await storage.state == .neverConfigured)
        #expect(await lock.authorizeUnlock())
        #expect(await storage.state == .enabled)
        lock.idleMinutes = 1
        #expect(AppLock(defaults: defaults, domain: suite).idleMinutes == 1)
        lock.idleMinutes = 0
        #expect(AppLock(defaults: defaults, domain: suite).idleMinutes == 0)
        defaults.set(-1, forKey: "lockMinutes")
        #expect(AppLock(defaults: defaults, domain: suite).idleMinutes == 15)
    }

    @Test func failedFirstWriteLeavesNoLockButFailedRepairPreservesIt() throws {
        let marker = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        func fail() throws { throw CocoaError(.fileWriteNoPermission) }
        #expect(throws: CocoaError.self) { try KeychainAppLock.withMarker(at: marker, save: fail) }
        #expect(try KeychainAppLock.enrollment(data: nil, marker: marker) == .neverConfigured)
        try KeychainAppLock.withMarker(at: marker) {}
        defer { try? FileManager.default.removeItem(at: marker) }
        #expect(throws: CocoaError.self) { try KeychainAppLock.withMarker(at: marker, save: fail) }
        #expect(try KeychainAppLock.enrollment(data: nil, marker: marker) == .needsRepair)
    }

    @Test func missingOrMalformedEnrollmentRequiresAuthenticatedRepair() async throws {
        let suite = "Gate-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let marker = FileManager.default.temporaryDirectory.appending(component: suite, directoryHint: .isDirectory)
        #expect(try KeychainAppLock.enrollment(data: nil, marker: marker) == .neverConfigured)
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: marker) }
        #expect(try KeychainAppLock.enrollment(data: nil, marker: marker) == .needsRepair)
        #expect(try KeychainAppLock.enrollment(data: Data([0, 1]), marker: marker) == .needsRepair)
        #expect(try KeychainAppLock.enrollment(data: Data([1]), marker: marker) == .enabled)
        #expect(try KeychainAppLock.enrollment(data: Data([0]), marker: marker) == .disabled)
        let storage = Storage(.needsRepair)
        let denied = AppLock(defaults: defaults, domain: suite, storage: storage, authenticate: { _ in false })
        await denied.prepare()
        #expect(denied.enabled)
        #expect(await !denied.authorizeUnlock())
        #expect(await storage.state == .needsRepair)
        let lock = AppLock(defaults: defaults, domain: suite, storage: storage, authenticate: { _ in true })
        await lock.prepare()
        #expect(await lock.authorizeUnlock())
        #expect(await storage.state == .enabled)
    }

    @Test func inaccessibleStorageKeepsTheGateClosedAndFailedWritesKeepEnrollment() async throws {
        let suite = "Gate-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let browser = Browser()
        let lock = AppLock(defaults: defaults, domain: suite, storage: Storage(unavailable: true), authenticate: { _ in true })
        await lock.prepare()
        if await lock.authorizeUnlock() { Issue.record("Unlocked without resolving enrollment") }
        #expect(lock.storageFailed && lock.enabled && browser.accessLocked && !browser.hasStartedNavigation)
        let readOnly = AppLock(defaults: defaults, domain: suite, storage: Storage(.enabled, readOnly: true), authenticate: { _ in true })
        await readOnly.prepare()
        await readOnly.setEnabled(false)
        #expect(readOnly.enabled && readOnly.storageFailed)
    }

    @Test(arguments: [true, false]) func managedPolicyTakesPrecedence(required: Bool) async throws {
        let suite = "Gate-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = Storage(required ? .disabled : .enabled)
        let lock = AppLock(defaults: defaults, domain: suite, storage: storage, forcedPolicy: { required }) { _ in
            Issue.record("A managed setting cannot be edited")
            return true
        }
        await lock.prepare()
        await lock.setEnabled(!required)
        #expect(lock.enabled == required && lock.managed)
    }

    @Test func idleOnlyLocksAfterTheConfiguredDelay() {
        #expect(!AppLock.due(minutes: 0, elapsed: .seconds(6000), playing: false))
        #expect(!AppLock.due(minutes: 5, elapsed: .seconds(299), playing: false))
        #expect(!AppLock.due(minutes: 5, elapsed: .seconds(301), playing: true))
        #expect(AppLock.due(minutes: 5, elapsed: .seconds(300), playing: false))
    }

    @Test func profilePreferencesPersistWithoutFollowingAnotherViewer() throws {
        let suite = "Privacy-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Alex")
        history.recordSearch("One")
        history.setPrivacy(\.saveSearches, value: false)
        history.setPrivacy(\.hideInactive, value: true)
        history.recordSearch("Two")
        #expect(history.searches.isEmpty)
        history.setPrivacy(\.startPrivate, value: true)
        #expect(history.privateViewing)
        let restarted = WatchHistory(defaults: defaults)
        restarted.select(profile: "Other")
        #expect(restarted.privacy == ProfilePrivacy() && !restarted.privateViewing)
        restarted.recordSearch("Saved")
        restarted.select(profile: "Alex")
        #expect(restarted.privateViewing && restarted.privacy.hideInactive && restarted.searches.isEmpty)
        restarted.select(profile: "Other")
        #expect(restarted.searches == ["Saved"])
        restarted.signedOut()
        restarted.select(profile: "Alex")
        #expect(restarted.privacy == ProfilePrivacy())
    }

    @Test func seriesContinueWithoutDuplicateEpisodesOrLostHistory() throws {
        let suite = "Resume-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.select(profile: "Viewer")
        history.record(path: one, title: "Series · E1 · Sky", sample: sample)
        history.record(path: two, title: "Series · E2 · Sea", sample: sample)
        history.record(path: "/watch/103", title: "Movie", sample: sample)
        #expect(history.unfinished.map(\.id) == ["/watch/103", two])
        let episode = try #require(history.titles.first { $0.id == two })
        history.hideFromResume(episode)
        #expect(history.unfinished.count == 1 && history.titles.count == 3)
        history.select(profile: nil)
        history.select(profile: "Viewer")
        #expect(history.unfinished.count == 1)
        history.hideFromResume(episode, hidden: false)
        let next = SavedTitle(path: "/watch/102", name: "Series · E3 · Forest")
        let info = SeasonProgress(name: "Season 1", index: 2, total: 3, next: next)
        history.rememberSeason(info, path: two)
        history.record(path: two, title: episode.name, sample: sample)
        #expect(history.recent?.seasonInfo == info)
        history.complete(two)
        #expect(history.suggestions == [next] && history.unfinished.map(\.id) == ["/watch/103"])
        #expect(history.watchNext.map(\.id) == ["/watch/103", next.id])
        history.record(path: next.path, title: next.name, sample: sample)
        #expect(history.suggestions.isEmpty && history.recent?.id == next.id)
        #expect(history.watchNext.map(\.id) == [next.id, "/watch/103"])
        #expect(try LibraryArchive.decode(JSONEncoder().encode(history.archive)) == history.archive)
    }

    @Test func titleAndWatchIDsStayDistinct() throws {
        let item = SavedTitle(path: "/title/12345", name: "Film")
        #expect(item.catalogue && item.valid)
        let verified = CataloguePlayback(id: item.id, profile: "A", path: "/watch/54321", season: nil)
        #expect(verified.destination?.absoluteString == "https://www.netflix.com/watch/54321")
        for invalid in [item.id, "https://other.invalid/watch/7", "/watch/1?track=1", "/watch/1/../../"] {
            #expect(CataloguePlayback(id: item.id, profile: "A", path: invalid, season: nil).destination == nil)
        }
        #expect(ResumePoint(path: item.path, position: 25, duration: 50) == nil)
        #expect(!SavedTitle(path: "/title/12345?q=1", name: "Film").valid)
        #expect(!SavedTitle(path: "/title/12345/extra", name: "Film").valid)
        let request = PreviewRequest(item: item, profile: "A", play: true)
        #expect(request.url.absoluteString == "https://www.netflix.com/browse?jbv=12345")
        #expect(!SeasonProgress(name: "Series", index: 1, total: 2, next: item).valid)
        let legacy = Data(#"{"name":"Film","point":{"path":"/watch/12345","position":10,"duration":50}}"#.utf8)
        let title = try JSONDecoder().decode(RecentTitle.self, from: legacy)
        #expect(title.seasonInfo == nil && title.hiddenFromResume == nil && title.id != item.id)
    }
}
