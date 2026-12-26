// Compile alongside UpdateFeed.swift so release staging uses the app’s actual reader.
import CryptoKit
import Foundation
import Security

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

func signingKey(create: Bool) throws -> Curve25519.Signing.PrivateKey {
    let attributes: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.github.Flexxkii.Velvet.update-signing",
        kSecAttrAccount as String: "Velvet Ed25519"
    ]
    var query = attributes
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    let result = SecItemCopyMatching(query as CFDictionary, &item)
    if result == errSecSuccess, let bytes = item as? Data {
        return try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
    }
    guard create, result == errSecItemNotFound else {
        fail("Could not read the Velvet update signing key from Keychain (\(result)).")
    }
    let key = Curve25519.Signing.PrivateKey()
    var record = attributes
    record[kSecValueData as String] = key.rawRepresentation
    record[kSecAttrLabel as String] = "Velvet release signing key"
    let added = SecItemAdd(record as CFDictionary, nil)
    guard added == errSecSuccess else { fail("Keychain could not store the signing key (\(added)).") }
    return key
}

struct Release {
    let version: String
    let build: Int
    let publicKey: String?

    init(plist: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: plist))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = info["CFBundleShortVersionString"] as? String,
              UpdateFeed.components(version) != nil,
              let build = UpdateFeed.buildNumber(info["CFBundleVersion"] as? String) else {
            fail("Expected a canonical three-part version and positive integer build in \(plist).")
        }
        self.version = version
        self.build = build
        publicKey = info["VelvetUpdatePublicKey"] as? String
    }

    func manifest(for data: Data, key: Curve25519.Signing.PrivateKey, previous: Release?) throws -> Data {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let payload = try JSONSerialization.data(withJSONObject: [
            "version": version, "build": build, "bytes": data.count, "sha256": digest
        ], options: .sortedKeys)
        let signature = try key.signature(for: payload)
        let envelope = try JSONSerialization.data(withJSONObject: [
            "payload": payload.base64EncodedString(), "signature": signature.base64EncodedString()
        ], options: [.prettyPrinted, .sortedKeys])
        let feed = try UpdateFeed(manifest: envelope, publicKey: key.publicKey.rawRepresentation)
        try feed.verify(data)
        if let previous, !feed.isNewer(than: previous.version, build: previous.build) {
            fail("Both version and build must advance beyond \(previous.version) (\(previous.build)).")
        }
        return envelope
    }
}

@main
struct SignUpdate {
    static func main() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--init"] {
            print(try signingKey(create: true).publicKey.rawRepresentation.base64EncodedString())
            return
        }

        let staging = arguments.first == "--release" && arguments.count == 4
        guard staging || (arguments.first == "--check" && arguments.count <= 2) else {
            fail("Use package.sh to validate metadata or stage a release.")
        }
        let release = try Release(plist: "Packaging/Info.plist")
        let previous = arguments.count > 1 ? try Release(plist: arguments[1]) : nil
        // Only release preflight and staging supply a baseline. Older installations
        // can verify a release only with the public key already bundled in them.
        if let pinned = previous?.publicKey, release.publicKey != pinned {
            fail("The update public key differs from the previous release.")
        }

        // Exercise the real writer and reader without release credentials. Check the
        // version advance here as well, before any access to the release Keychain.
        _ = try release.manifest(for: Data("Velvet installer fixture".utf8),
                                 key: Curve25519.Signing.PrivateKey(), previous: previous)
        guard staging else {
            print("Verified synthetic update for Velvet \(release.version) (\(release.build)).")
            return
        }
        let file = URL(fileURLWithPath: arguments[2])
        guard file.lastPathComponent == "Velvet-\(release.version)-arm64-unnotarized.dmg" else {
            fail("The disk image filename must match the release version and architecture.")
        }
        let data = try Data(contentsOf: file)
        guard (1...67_108_864).contains(data.count) else { fail("Invalid disk image size.") }
        let key = try signingKey(create: false)
        guard key.publicKey.rawRepresentation.base64EncodedString() == release.publicKey else {
            fail("This Keychain key does not match the public key in Velvet.")
        }
        let envelope = try release.manifest(for: data, key: key, previous: previous)
        try envelope.write(to: URL(fileURLWithPath: arguments[3]), options: .atomic)
        print("Signed Velvet \(release.version) (\(release.build)) · \(data.count) bytes")
    }
}
