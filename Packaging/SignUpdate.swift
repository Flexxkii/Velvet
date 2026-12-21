// Build with swiftc. Only the release maintainer needs this tool.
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

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--init"] {
    print(try signingKey(create: true).publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}

guard arguments.count == 2, let info = NSDictionary(contentsOfFile: "Packaging/Info.plist"),
      let version = info["CFBundleShortVersionString"] as? String,
      let buildText = info["CFBundleVersion"] as? String, let build = Int(buildText),
      let expectedKey = info["VelvetUpdatePublicKey"] as? String else {
    fail("Run from the project root with the verified release DMG and output JSON paths.")
}

let key = try signingKey(create: false)
guard key.publicKey.rawRepresentation.base64EncodedString() == expectedKey else {
    fail("This Keychain key does not match the public key in Velvet.")
}
let file = URL(fileURLWithPath: arguments[0])
guard file.lastPathComponent == "Velvet-\(version)-arm64-unnotarized.dmg" else {
    fail("The disk image filename must match the release version and architecture.")
}
let data = try Data(contentsOf: file)
guard (1...67_108_864).contains(data.count) else { fail("Invalid disk image size.") }
let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
let payload = try JSONSerialization.data(withJSONObject: [
    "version": version, "build": build, "bytes": data.count, "sha256": digest
], options: .sortedKeys)
let signature = try key.signature(for: payload)
guard key.publicKey.isValidSignature(signature, for: payload) else { fail("Could not verify the signature.") }
let envelope = try JSONSerialization.data(withJSONObject: [
    "payload": payload.base64EncodedString(), "signature": signature.base64EncodedString()
], options: [.prettyPrinted, .sortedKeys])
try envelope.write(to: URL(fileURLWithPath: arguments[1]), options: .atomic)
print("Signed Velvet \(version) (\(build)) · \(data.count) bytes · SHA-256 \(digest)")
