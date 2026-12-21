import Foundation
import Observation

@MainActor @Observable
final class SoftwareUpdate {
    static let preference = "checkForUpdatesAtLaunch"
    let version: String
    private let build: Int
    private let defaults: UserDefaults
    private var started = false
    private var presented = false
    private(set) var shouldNotify = false
    private(set) var checking = false
    private(set) var available: UpdateFeed?
    private(set) var failure: String?

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:], defaults: UserDefaults = .standard) {
        self.defaults = defaults
        version = info["CFBundleShortVersionString"] as? String ?? ""
        build = Int(info["CFBundleVersion"] as? String ?? "") ?? 0
    }

    private var enabled: Bool { defaults.object(forKey: Self.preference) as? Bool ?? true }

    func checkAtLaunch(fetch: () async throws -> UpdateFeed = UpdateFeed.latest) async {
        guard !started else { return }
        started = true
        guard enabled, !presented else { return }
        await check(fetch: fetch)
        shouldNotify = enabled && !presented && available != nil
    }

    func show(fetch: () async throws -> UpdateFeed = UpdateFeed.latest) async {
        presented = true
        shouldNotify = false
        if available == nil { await check(fetch: fetch) }
    }

    func dismiss() {
        available = nil
    }

    private func check(fetch: () async throws -> UpdateFeed) async {
        guard !checking else { return }
        checking = true
        failure = nil
        available = nil
        defer { checking = false }
        do {
            let item = try await fetch()
            try Task.checkCancellation()
            guard !version.isEmpty, build > 0 else {
                failure = "Open the packaged Velvet app to check for updates."
                return
            }
            if item.isNewer(than: version, build: build) { available = item }
        } catch {
            failure = error.localizedDescription
        }
    }
}
