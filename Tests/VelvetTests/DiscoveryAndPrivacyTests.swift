import Foundation
import Playback
import Testing
@testable import Velvet

@MainActor
struct DiscoveryAndPrivacyTests {
    private let sample = Reading(["state": "Playing", "position": "120", "duration": "3600"])
    private let one = "/watch/100"
    private let two = "/watch/101"

    @Test func authenticationFailureDoesNotChangeTheLock() async throws {
        let suite = "Gate-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let declined = AppLock(defaults: defaults, domain: suite) { _ in false }
        await declined.setEnabled(true)
        #expect(!declined.enabled && declined.failed && !defaults.bool(forKey: AppLock.key))
        let accepted = AppLock(defaults: defaults, domain: suite) { _ in true }
        await accepted.setEnabled(true)
        #expect(accepted.enabled && !accepted.failed && defaults.bool(forKey: AppLock.key))
        let restarted = AppLock(defaults: defaults, domain: suite) { _ in false }
        await restarted.setEnabled(false)
        #expect(restarted.enabled && restarted.failed && defaults.bool(forKey: AppLock.key))
        await accepted.setEnabled(false)
        #expect(!defaults.bool(forKey: AppLock.key))
    }

    @Test func temporaryPreferencesCannotDisableSavedAppLock() throws {
        let suite = "Gate-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: AppLock.key)
        defaults.set(5, forKey: "lockMinutes")
        defaults.setVolatileDomain([AppLock.key: false, "lockMinutes": 0], forName: UserDefaults.argumentDomain)

        #expect(!defaults.bool(forKey: AppLock.key))
        #expect(defaults.integer(forKey: "lockMinutes") == 0)
        #expect(AppLock.isRequired(defaults: defaults, domain: suite))
        let lock = AppLock(defaults: defaults, domain: suite)
        #expect(lock.enabled && lock.idleMinutes == 5)
        lock.idleMinutes = 1
        #expect(AppLock(defaults: defaults, domain: suite).idleMinutes == 1)
        lock.idleMinutes = 0
        #expect(AppLock(defaults: defaults, domain: suite).idleMinutes == 0)
        defaults.set(-1, forKey: "lockMinutes")
        #expect(AppLock(defaults: defaults, domain: suite).idleMinutes == 15)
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
        history.record(path: next.path, title: next.name, sample: sample)
        #expect(history.suggestions.isEmpty && history.recent?.id == next.id)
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
