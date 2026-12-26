import Foundation
import Observation

@MainActor @Observable
final class SoftwareUpdate {
    enum State {
        case idle, checking, current, available(UpdateFeed), failed(String)
    }

    static let preference = "checkForUpdatesAtLaunch"
    let version: String
    private let build: Int
    private let defaults: UserDefaults
    private var started = false
    private var presented = false
    private var sharingLaunchCheck = false
    private var request: UUID?
    private(set) var shouldNotify = false
    private(set) var state: State = .idle

    var checking: Bool {
        if case .checking = state { return true }
        return false
    }

    var available: UpdateFeed? {
        if case let .available(item) = state { return item }
        return nil
    }

    var failure: String? {
        if case let .failed(message) = state { return message }
        return nil
    }

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:], defaults: UserDefaults = .standard) {
        self.defaults = defaults
        version = info["CFBundleShortVersionString"] as? String ?? ""
        build = UpdateFeed.buildNumber(info["CFBundleVersion"] as? String) ?? 0
    }

    private var enabled: Bool { defaults.object(forKey: Self.preference) as? Bool ?? true }

    func checkAtLaunch(fetch: () async throws -> UpdateFeed = UpdateFeed.latest) async {
        guard !Task.isCancelled, !started else { return }
        started = true
        guard enabled, !presented else { return }
        await check(fetch: fetch)
        guard !presented else { return }
        if !enabled { state = .idle }
        shouldNotify = available != nil
    }

    func prepareManualCheck() {
        // The menu can open a sheet while an automatic notification is deferred.
        // Share only a check in progress, even if it completes before the sheet appears.
        presented = true
        shouldNotify = false
        sharingLaunchCheck = checking
        if !checking { state = .idle }
    }

    func show(fetch: () async throws -> UpdateFeed = UpdateFeed.latest) async {
        guard !Task.isCancelled else { return }
        presented = true
        let reuse = sharingLaunchCheck || (shouldNotify && enabled)
        sharingLaunchCheck = false
        shouldNotify = false
        guard !checking, !reuse else { return }
        await check(fetch: fetch)
    }

    func dismiss() {
        request = nil
        sharingLaunchCheck = false
        shouldNotify = false
        state = .idle
    }

    private func check(fetch: () async throws -> UpdateFeed) async {
        guard UpdateFeed.components(version) != nil, build > 0 else {
            state = .failed("Open the packaged Velvet app to check for updates.")
            return
        }
        let owner = UUID()
        request = owner
        state = .checking
        let result: State
        do {
            let item = try await fetch()
            result = item.isNewer(than: version, build: build) ? .available(item) : .current
        } catch is CancellationError {
            result = .idle
        } catch {
            result = .failed(error.localizedDescription)
        }
        // Dismissal invalidates the entire request, including its cancellation or error.
        guard request == owner else { return }
        request = nil
        state = Task.isCancelled ? .idle : result
    }
}
