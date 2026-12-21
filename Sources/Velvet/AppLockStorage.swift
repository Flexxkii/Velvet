import Foundation
import Security

enum LockEnrollment: Equatable {
    case neverConfigured, enabled, disabled, needsRepair
}

protocol AppLockStorage: Sendable {
    func read() async throws -> LockEnrollment
    func write(_ enabled: Bool) async throws
}

/// Use the login Keychain's application ACL. Ad hoc builds don't have a
/// provisioned access group for the data protection Keychain.
actor KeychainAppLock: AppLockStorage {
    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.github.Flexxkii.Velvet.app-lock",
        kSecAttrAccount as String: "Enrollment"
    ]

    // This marker can only require authentication. It never grants access.
    // Keep it after disabling so a missing record differs from a fresh install.
    private func marker() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appending(path: "Velvet/AppLockEnrolled", directoryHint: .isDirectory)
    }

    static func enrollment(data: Data?, marker: URL) throws -> LockEnrollment {
        guard let data else {
            do {
                _ = try FileManager.default.attributesOfItem(atPath: marker.path)
                return .needsRepair
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return .neverConfigured
            }
        }
        if data == Data([1]) { return .enabled }
        if data == Data([0]) { return .disabled }
        return .needsRepair
    }

    func read() throws -> LockEnrollment {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return try Self.enrollment(data: nil, marker: marker()) }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return try Self.enrollment(data: data, marker: marker())
    }

    // Roll back only a new, empty marker if the first Keychain write fails.
    // An existing marker must survive a failed repair.
    static func withMarker(at url: URL, save: () throws -> Void) throws {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var created = false
        do {
            try files.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            created = true
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            // A prior enrollment already left its marker.
        }
        do { try save() }
        catch {
            if created { _ = rmdir(url.path) }
            throw error
        }
    }

    func write(_ enabled: Bool) throws {
        let value = Data([enabled ? 1 : 0])
        try Self.withMarker(at: marker()) {
            var status = SecItemUpdate(query as CFDictionary, [kSecValueData: value] as CFDictionary)
            if status == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = value
                item[kSecAttrLabel as String] = "Velvet App Lock"
                status = SecItemAdd(item as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
    }
}
