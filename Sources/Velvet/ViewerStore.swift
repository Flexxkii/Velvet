import Foundation

/// A store is a JSON object keyed by profile digest. Keep siblings as opaque
/// JSON values. A newer or damaged record must never empty the whole object.
enum ViewerStore: String, CaseIterable {
    case privacy = "profilePrivacy.v1"
    case searches = "recentSearches.v1"
    case history = "recentTitles.v2"
    case bookmarks = "sceneBookmarks.v1"
    case personal = "personalLibrary.v1"
    case backups = "libraryBackups.v1"

    var label: String {
        switch self {
        case .privacy: "Privacy settings"
        case .searches: "Recent searches"
        case .history: "Watch history"
        case .bookmarks: "Bookmarks"
        case .personal: "Queue, favourites and collections"
        case .backups: "Library backups"
        }
    }

    struct Damage: Error, Equatable {
        let store: ViewerStore
        let entireStore: Bool
    }

    private func records(in defaults: UserDefaults) throws -> [String: Any] {
        guard let value = defaults.object(forKey: rawValue) else { return [:] }
        guard let data = value as? Data,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Damage(store: self, entireStore: true)
        }
        return object
    }

    private func decode<T: Decodable>(_ record: Any?) throws -> [T] {
        guard let record else { return [] }
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: .fragmentsAllowed),
              let entries = try? JSONDecoder().decode([T].self, from: data),
              ![Self.privacy, .backups, .personal].contains(self) || entries.count == 1 else {
            throw Damage(store: self, entireStore: false)
        }
        // Synthesized decoding bypasses ResumePoint's validating initializer.
        // An unusable history cannot establish that legacy migration succeeded.
        if self == .history, let titles = entries as? [RecentTitle],
           !titles.isEmpty, !titles.contains(where: { $0.point.valid }) {
            throw Damage(store: self, entireStore: false)
        }
        return entries
    }

    func read<T: Decodable>(_ profile: String, in defaults: UserDefaults) throws -> [T] {
        try decode(records(in: defaults)[profile])
    }

    /// Check the current record again before writing. Stage a complete value so
    /// a failed import cannot commit its history without its other lists.
    func prepare<T: Codable>(_ values: [T], for profile: String, in defaults: UserDefaults) throws -> () -> Void {
        var object = try records(in: defaults)
        let _: [T] = try decode(object[profile])
        if values.isEmpty { object.removeValue(forKey: profile) }
        else { object[profile] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(values)) }
        let bytes = object.isEmpty ? nil : try JSONSerialization.data(withJSONObject: object)
        return { defaults.set(bytes, forKey: rawValue) }
    }

    private var recoveryPrefix: String { rawValue + ".recovery." }

    func erase(in defaults: UserDefaults) {
        defaults.removeObject(forKey: rawValue)
        eraseRecovery(in: defaults)
    }

    func eraseRecovery(for profile: String? = nil, in defaults: UserDefaults) {
        // Recovery for an unreadable outer container may include several
        // viewers. Only an all-profiles deletion can remove those bytes.
        let prefix = recoveryPrefix + (profile.map { $0 + "." } ?? "")
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }

    /// Called only after explicit confirmation and a fresh check of the scope.
    func reset(_ profile: String, entireStore: Bool, in defaults: UserDefaults) throws {
        let copy = recoveryPrefix + (entireStore ? "all." : profile + ".") + UUID().uuidString
        if entireStore {
            guard let raw = defaults.object(forKey: rawValue) else { return }
            defaults.set(raw, forKey: copy)
            defaults.removeObject(forKey: rawValue)
        } else {
            var object = try records(in: defaults)
            guard let broken = object.removeValue(forKey: profile) else { return }
            let bytes = try JSONSerialization.data(withJSONObject: [profile: broken])
            let repaired = object.isEmpty ? nil : try JSONSerialization.data(withJSONObject: object)
            defaults.set(bytes, forKey: copy)
            defaults.set(repaired, forKey: rawValue)
        }
    }

    static let legacyHistory = "recentTitles.v1"

    static func migrateHistory(in defaults: UserDefaults) {
        guard let source = defaults.data(forKey: legacyHistory),
              var old = try? JSONSerialization.jsonObject(with: source) as? [String: Any],
              var current = try? history.records(in: defaults) else { return }
        // Leave malformed legacy entries recoverable until explicit deletion.
        // Never replace a newer entry, including a damaged one.
        let count = old.count
        for (profile, raw) in old {
            guard let data = try? JSONSerialization.data(withJSONObject: raw, options: .fragmentsAllowed),
                  let item = try? JSONDecoder().decode(RecentTitle.self, from: data), item.point.valid else { continue }
            if let existing = current[profile] {
                // A damaged v2 record is not proof that migration succeeded.
                // Keep v1 available until v2 is repaired or explicitly reset.
                guard let _: [RecentTitle] = try? history.decode(existing) else { continue }
            } else {
                current[profile] = [raw]
            }
            old.removeValue(forKey: profile)
        }
        guard old.count < count, let bytes = try? JSONSerialization.data(withJSONObject: current) else { return }
        defaults.set(bytes, forKey: history.rawValue)
        if old.isEmpty { defaults.removeObject(forKey: legacyHistory) }
        else if let remaining = try? JSONSerialization.data(withJSONObject: old) {
            defaults.set(remaining, forKey: legacyHistory)
        }
    }
}

struct ViewerStorageIssue: Identifiable, Equatable {
    let id = UUID()
    let profile: String
    let damage: [ViewerStore.Damage]
    var stores: [String] { damage.map { $0.store.label } }
    var affectsAllProfiles: Bool { damage.contains { $0.entireStore } }
}

struct ViewerRecords {
    let damage: [ViewerStore.Damage]
    let privacy: ProfilePrivacy
    let searches: [String]
    let personal: PersonalLibrary
    let backup: LibraryArchive?
    let titles: [RecentTitle]
    let bookmarks: [SceneBookmark]

    init(_ key: String, in defaults: UserDefaults) {
        var errors: [ViewerStore.Damage] = []
        func read<T: Decodable>(_ store: ViewerStore) -> [T] {
            do { return try store.read(key, in: defaults) }
            catch {
                errors.append(error as? ViewerStore.Damage ?? .init(store: store, entireStore: true))
                return []
            }
        }
        privacy = read(.privacy).first ?? ProfilePrivacy()
        searches = read(.searches)
        personal = read(.personal).first ?? PersonalLibrary()
        backup = read(.backups).first
        titles = read(.history)
        bookmarks = read(.bookmarks)
        damage = errors
    }
}
