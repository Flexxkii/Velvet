import CryptoKit
import Foundation
import Testing
@testable import Velvet

@MainActor
struct AuditUpdatesTests {
    private let info = ["CFBundleShortVersionString": "6.8.9", "CFBundleVersion": "301"]
    private func syntheticRelease(_ version: String = "6.9.0") throws -> UpdateFeed {
        let key = Curve25519.Signing.PrivateKey()
        let payload = try JSONSerialization.data(withJSONObject: [
            "version": version, "build": 302, "bytes": 7, "sha256": String(repeating: "b", count: 64)
        ])
        let manifest = try JSONEncoder().encode(["payload": payload, "signature": key.signature(for: payload)])
        return try UpdateFeed(manifest: manifest, publicKey: key.publicKey.rawRepresentation)
    }

    @Test func launchOptOutDuringFetchAndSubsequentManualCheck() async throws {
        let suite = "AuditUpdates-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = SoftwareUpdate(info: info, defaults: defaults)
        await app.checkAtLaunch {
            defaults.set(false, forKey: SoftwareUpdate.preference)
            return try syntheticRelease()
        }
        #expect(!app.shouldNotify)
        var manual = 0
        await app.show { manual += 1; return try syntheticRelease("6.9.1") }
        #expect(manual == 1 && app.available?.version == "6.9.1")
        #expect(!app.checking && !app.shouldNotify && app.failure == nil)
        app.dismiss()
        await app.show { manual += 1; return try syntheticRelease("6.9.1") }
        #expect(manual == 2 && app.available?.version == "6.9.1")
    }

    @Test func manualDismissDuringLaunchFetchThenReopen() async throws {
        let suite = "AuditUpdates-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = SoftwareUpdate(info: info, defaults: defaults)
        var requests = 0
        await app.checkAtLaunch {
            await app.show { requests += 1; return try syntheticRelease() }
            #expect(app.checking && requests == 0)
            app.dismiss()
            return try syntheticRelease()
        }
        #expect(!app.shouldNotify && !app.checking)
        await app.show { requests += 1; return try syntheticRelease("6.9.1") }
        #expect(requests == 1 && app.available?.version == "6.9.1")
        #expect(app.failure == nil && !app.shouldNotify)
    }

    @Test func cancelledManualCheckThenImmediateReopen() async throws {
        let suite = "AuditUpdates-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = SoftwareUpdate(info: info, defaults: defaults)
        let oldRequest = Task { @MainActor in
            var secondRequests = 0
            await app.show {
                app.dismiss()
                withUnsafeCurrentTask { $0?.cancel() }
                let reopened = Task { @MainActor in
                    await app.show { secondRequests += 1; return try syntheticRelease("6.9.1") }
                }
                await reopened.value
                return try syntheticRelease()
            }
            #expect(secondRequests == 1 && app.failure == nil && app.available?.version == "6.9.1")
        }
        await oldRequest.value
        #expect(!app.checking && !app.shouldNotify)
        #expect(app.failure == nil && app.available?.version == "6.9.1")
    }

    @Test func invalidLocalVersionAndUnpackagedBuild() async throws {
        let suite = "AuditUpdates-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var invalid = info
        invalid["CFBundleShortVersionString"] = "6.08.9"
        let app = SoftwareUpdate(info: invalid, defaults: defaults)
        await app.show { Issue.record("Fetched with an invalid version"); return try syntheticRelease() }
        #expect(app.failure == "Open the packaged Velvet app to check for updates.")
        #expect(app.available == nil)
        let unpackaged = SoftwareUpdate(info: [:], defaults: defaults)
        await unpackaged.show { Issue.record("Fetched without bundle metadata"); throw UpdateFeed.Failure.manifest }
        #expect(unpackaged.failure == app.failure)
        #expect(unpackaged.failure != nil && unpackaged.available == nil)
    }

    @Test func sharedLaunchCheckCanFinishInVisibleSheet() async throws {
        let suite = "AuditUpdates-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = SoftwareUpdate(info: info, defaults: defaults)
        guard case .idle = app.state else { Issue.record("Expected initial idle state"); return }
        await app.checkAtLaunch {
            await app.show { Issue.record("Duplicate request"); return try syntheticRelease() }
            #expect(app.checking)
            return try syntheticRelease()
        }
        #expect(app.available?.version == "6.9.0" && !app.shouldNotify)
        app.dismiss()
        guard case .idle = app.state else { Issue.record("Expected idle after dismissal"); return }
        await app.show { try syntheticRelease("6.8.9") }
        guard case .current = app.state else { Issue.record("Expected current after completed check"); return }
    }

    @Test func olderLaunchFailureDoesNotReplaceNewResult() async throws {
        let suite = "AuditUpdates-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = SoftwareUpdate(info: info, defaults: defaults)
        await app.checkAtLaunch {
            await app.show { Issue.record("Duplicate request"); return try syntheticRelease() }
            app.dismiss()
            await app.show { try syntheticRelease("6.9.1") }
            throw UpdateFeed.Failure.network
        }
        #expect(app.available?.version == "6.9.1" && !app.shouldNotify && app.failure == nil)
    }

    @Test(arguments: [true, false])
    func explicitMenuSharesOnlyAnUnfinishedLaunchCheck(duringFetch: Bool) async throws {
        let suite = "AuditUpdates-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = SoftwareUpdate(info: info, defaults: defaults)
        await app.checkAtLaunch {
            if duringFetch { app.prepareManualCheck() }
            return try syntheticRelease()
        }
        if !duringFetch { app.prepareManualCheck() }
        var requests = 0
        await app.show { requests += 1; return try syntheticRelease("6.9.1") }
        #expect(requests == (duringFetch ? 0 : 1))
        #expect(app.available?.version == (duringFetch ? "6.9.0" : "6.9.1"))
        #expect(!app.shouldNotify)
    }

    @Test func preCancelledTasksCannotConsumeLaunchOrReplaceFreshResult() async throws {
        let suite = "AuditUpdates-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = SoftwareUpdate(info: info, defaults: defaults)
        let staleLaunch = Task { @MainActor in
            await app.checkAtLaunch { Issue.record("Cancelled launch fetched"); return try syntheticRelease() }
        }
        staleLaunch.cancel()
        await staleLaunch.value
        await app.checkAtLaunch { try syntheticRelease("6.9.1") }
        #expect(app.shouldNotify && app.available?.version == "6.9.1")
        await app.show { Issue.record("Fetched again for notification"); return try syntheticRelease() }
        let staleSheet = Task { @MainActor in
            await app.show { Issue.record("Cancelled sheet fetched"); return try syntheticRelease() }
        }
        staleSheet.cancel()
        await staleSheet.value
        #expect(!app.shouldNotify && app.available?.version == "6.9.1")
    }

    @Test func releaseNumbersMatchBundleRules() {
        for invalid in ["", "+1", "-1", "0", "03", "1.1", "999999999999999999999999"] {
            #expect(UpdateFeed.buildNumber(invalid) == nil)
        }
        #expect(UpdateFeed.buildNumber("13") == 13)
        #expect(UpdateFeed.components("6.08.9") == nil)
        #expect(UpdateFeed.components("6.8.9") == [6, 8, 9])
    }
}
