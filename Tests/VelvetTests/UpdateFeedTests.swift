import CryptoKit
import Foundation
import Testing
@testable import Velvet

struct UpdateFeedTests {
    private let key = Curve25519.Signing.PrivateKey()
    private var publicKey: Data { key.publicKey.rawRepresentation }
    private let release: [String: Any] = [
        "version": "1.10.0", "build": 20, "bytes": 3,
        "sha256": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    ]

    private func signed(_ fields: [String: Any]) throws -> Data {
        let payload = try JSONSerialization.data(withJSONObject: fields, options: .prettyPrinted)
        let signature = try key.signature(for: payload)
        return try JSONEncoder().encode(["payload": payload, "signature": signature])
    }

    @Test func numericVersionsAndBuildMustBothAdvance() throws {
        let feed = try UpdateFeed(manifest: signed(release), publicKey: publicKey)
        #expect(feed.isNewer(than: "1.9.9", build: 19))
        #expect(!feed.isNewer(than: "1.9.9", build: 20))
        #expect(!feed.isNewer(than: "1.9.9", build: 21))
        #expect(!feed.isNewer(than: "1.10.0", build: 19))
        #expect(!feed.isNewer(than: "1.10.1", build: 19))
        #expect(!feed.isNewer(than: "2.0.0", build: 1))
        #expect(!feed.isNewer(than: "1.0", build: 1))
        #expect(feed.filename == "Velvet-1.10.0-arm64-unnotarized.dmg")
        #expect(feed.downloadURL.absoluteString ==
                "https://github.com/Flexxkii/Velvet/releases/download/v1.10.0/Velvet-1.10.0-arm64-unnotarized.dmg")
    }

    @Test func installerRequiresExactSizeAndHash() throws {
        let feed = try UpdateFeed(manifest: signed(release), publicKey: publicKey)
        try feed.verify(Data("abc".utf8))
        for content in ["abd", "ab", "abcd"] {
            #expect(throws: UpdateFeed.Failure.installer) { try feed.verify(Data(content.utf8)) }
        }
    }

    @MainActor @Test(arguments: [true, false])
    func installerAndFinderUseOnlyThePrivateCopy(opened: Bool) async throws {
        let feed = try UpdateFeed(manifest: signed(release), publicKey: publicKey)
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let export = folder.appending(component: "My Download.dmg")
        let data = Data("abc".utf8)
        var target: URL?
        var revealed: URL?
        let result = try await UpdateSheet.saveAndOpen(data, to: export, release: feed, open: { url in
            target = url
            #expect((try? Data(contentsOf: export)) == data)
            // A change to the export at handoff must leave the installation untouched.
            do { try Data("new".utf8).write(to: export, options: .atomic) }
            catch { Issue.record(error) }
            return opened
        }, reveal: { revealed = $0 })

        let installer = try #require(target)
        let directory = installer.deletingLastPathComponent()
        try #require(directory.lastPathComponent.hasPrefix("Velvet-") && directory.deletingLastPathComponent() == files.temporaryDirectory)
        defer { try? files.removeItem(at: directory) }
        #expect(result == opened)
        #expect(revealed == (opened ? nil : installer))
        #expect(installer.lastPathComponent == feed.filename)
        let attributes = try files.attributesOfItem(atPath: directory.path)
        #expect(attributes[.posixPermissions] as? Int == 0o700)
        #expect(try Data(contentsOf: export) == Data("new".utf8))
        try feed.verify(Data(contentsOf: installer))
    }

    @MainActor @Test func unverifiedInstallerIsNeitherExportedNorOpened() async throws {
        let feed = try UpdateFeed(manifest: signed(release), publicKey: publicKey)
        let export = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try Data("existing".utf8).write(to: export, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: export) }
        await #expect(throws: UpdateFeed.Failure.installer) {
            _ = try await UpdateSheet.saveAndOpen(Data("abd".utf8), to: export, release: feed,
                open: { _ in Issue.record("Opened an unverified installer"); return false },
                reveal: { _ in Issue.record("Revealed an unverified installer") })
        }
        #expect(try Data(contentsOf: export) == Data("existing".utf8))
    }

    @MainActor @Test func failedOrCancelledExportDoesNotHandOffAnInstaller() async throws {
        let feed = try UpdateFeed(manifest: signed(release), publicKey: publicKey)
        let missing = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        func save() async throws -> Bool {
            try await UpdateSheet.saveAndOpen(Data("abc".utf8), to: missing.appending(component: feed.filename),
                release: feed, open: { _ in Issue.record("Opened after export failure"); return false },
                reveal: { _ in Issue.record("Revealed after export failure") })
        }
        await #expect(throws: CocoaError.self) { _ = try await save() }
        let cancelled = Task { @MainActor in try await save() }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { _ = try await cancelled.value }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test func signatureCoversOriginalPayloadBytesAndRequiresTrustedKey() throws {
        let data = try signed(release)
        let otherKey = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        #expect(throws: UpdateFeed.Failure.manifest) { _ = try UpdateFeed(manifest: data, publicKey: otherKey) }
        let valid = try JSONDecoder().decode([String: Data].self, from: data)
        for field in ["payload", "signature"] {
            var changed = valid
            changed[field]?.append(0x20)
            let modified = try JSONEncoder().encode(changed)
            #expect(throws: UpdateFeed.Failure.manifest) {
                _ = try UpdateFeed(manifest: modified, publicKey: publicKey)
            }
        }
        let oversized = data + Data(repeating: 0x20, count: 8192)
        #expect(throws: UpdateFeed.Failure.manifest) { _ = try UpdateFeed(manifest: oversized, publicKey: publicKey) }
    }

    @Test func rejectInvalidSignedMetadataAndUnexpectedFields() throws {
        let invalid: [String: [Any]] = [
            "version": ["1.0", "01.2.3", "1.2.3.4", "1..2", "-1.0.0", "1.2.3-beta", "1.2.3/other", "1.2.+3"],
            "build": [0, -1, true, "20"],
            "bytes": [0, -1, 64 * 1024 * 1024 + 1, 1.5],
            "sha256": ["", String(repeating: "A", count: 64), String(repeating: "0", count: 63)],
            "url": ["https://example.org/installer"]
        ]
        for (field, values) in invalid {
            for value in values {
                var fields = release
                fields[field] = value
                let data = try signed(fields)
                #expect(throws: UpdateFeed.Failure.manifest) {
                    _ = try UpdateFeed(manifest: data, publicKey: publicKey)
                }
            }
        }
    }

    @Test func redirectsStayOnGitHubOverHTTPS() throws {
        for address in ["https://github.com/Flexxkii/Velvet/releases/download/v1.1.0/velvet-update.json",
                        "https://release-assets.githubusercontent.com/download?token=example"] {
            let url = try #require(URL(string: address))
            #expect(ReleaseRedirects.allows(url))
        }
        for address in ["http://github.com", "https://github.com:8080", "https://github.com.example.org",
                        "https://other.example.org@github.com", "https://example.org"] {
            let url = try #require(URL(string: address))
            #expect(!ReleaseRedirects.allows(url))
        }
    }
}
