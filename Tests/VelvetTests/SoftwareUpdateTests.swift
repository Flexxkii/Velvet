import CryptoKit
import Foundation
import Testing
@testable import Velvet

@MainActor
struct SoftwareUpdateTests {
    private let info = ["CFBundleShortVersionString": "1.1.0", "CFBundleVersion": "11"]

    private func item(_ version: String = "1.2.0") throws -> UpdateFeed {
        let key = Curve25519.Signing.PrivateKey()
        let payload = try JSONSerialization.data(withJSONObject: [
            "version": version, "build": 12, "bytes": 1, "sha256": String(repeating: "a", count: 64)
        ])
        let manifest = try JSONEncoder().encode(["payload": payload, "signature": key.signature(for: payload)])
        return try UpdateFeed(manifest: manifest, publicKey: key.publicKey.rawRepresentation)
    }

    @Test func updateDuringProfileRecognitionPreservesLaunchChoice() throws {
        let suite = "Update-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        #expect(!history.consumeLaunch(ready: false, sheet: nil))
        #expect(!history.consumeLaunch(ready: true, sheet: .updates))
        #expect(history.consumeLaunch(ready: true, sheet: nil))
        #expect(!history.consumeLaunch(ready: true, sheet: nil))
    }

    @Test func startupChecksOnceByDefaultAndPresentsOnlyNewVersions() async throws {
        let suite = "Update-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = SoftwareUpdate(info: info, defaults: defaults)
        var requests = 0
        await app.checkAtLaunch { requests += 1; return try item() }
        await app.checkAtLaunch { requests += 1; return try item() }
        #expect(requests == 1 && app.shouldNotify)
        await app.show { requests += 1; return try item() }
        #expect(!app.shouldNotify && requests == 1 && app.available?.version == "1.2.0")
        app.dismiss()
        #expect(app.available == nil)
        let current = SoftwareUpdate(info: info, defaults: defaults)
        await current.checkAtLaunch { try item("1.1.0") }
        #expect(!current.shouldNotify && current.available == nil && current.failure == nil)
    }

    @Test func disabledAutomaticChecksStillAllowManualChecksAndRetry() async throws {
        let suite = "Update-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: SoftwareUpdate.preference)
        let app = SoftwareUpdate(info: info, defaults: defaults)
        var requests = 0
        await app.checkAtLaunch { requests += 1; return try item() }
        #expect(requests == 0 && !app.shouldNotify)
        await app.show { throw UpdateFeed.Failure.network }
        #expect(app.failure != nil && !app.checking)
        await app.show { requests += 1; return try item() }
        #expect(requests == 1 && app.available != nil && !app.shouldNotify && app.failure == nil)
    }
}
