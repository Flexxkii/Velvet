import LocalAuthentication
import SwiftUI

struct ProfilePrivacy: Codable, Equatable {
    var startPrivate = false
    var hideInactive = false
    var saveSearches = true
}

/// This gate controls access to the app's windows. Netflix owns the WebKit
/// session and macOS handles authentication. Velvet receives only the result.
@MainActor
final class AppLock: ObservableObject {
    static let key = "requireAuthentication"
    private static let idleKey = "lockMinutes"
    static let delays = [1, 5, 15, 30, 60]
    private static let appDomain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
    @Published private(set) var enabled: Bool
    @Published var idleMinutes: Int {
        didSet { defaults.set(idleMinutes, forKey: Self.idleKey) }
    }
    var managed: Bool { defaults.objectIsForced(forKey: Self.key) }
    var idleManaged: Bool { defaults.objectIsForced(forKey: Self.idleKey) }
    @Published private(set) var checking = false
    @Published private(set) var failed = false
    private let defaults: UserDefaults
    private let authenticate: @MainActor (String) async -> Bool
    private var generation = 0
    private var lastInput = ContinuousClock.now

    // Honor managed policy and saved settings, ignoring temporary launch preferences.
    static func isRequired(defaults: UserDefaults = .standard, domain: String = appDomain) -> Bool {
        if defaults.objectIsForced(forKey: key) { return defaults.bool(forKey: key) }
        return defaults.persistentDomain(forName: domain)?[key] as? Bool ?? false
    }

    init(defaults: UserDefaults = .standard, domain: String = AppLock.appDomain,
         authenticate: @escaping @MainActor (String) async -> Bool = { reason in
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }) {
        self.defaults = defaults
        self.authenticate = authenticate
        enabled = Self.isRequired(defaults: defaults, domain: domain)
        let minutes = defaults.objectIsForced(forKey: Self.idleKey) ? defaults.integer(forKey: Self.idleKey)
            : defaults.persistentDomain(forName: domain)?[Self.idleKey] as? Int ?? 15
        idleMinutes = minutes == 0 || Self.delays.contains(minutes) ? minutes : 15
    }

    private func verify(_ reason: String) async -> Bool {
        guard !checking else { return false }
        checking = true
        failed = false
        let attempt = generation
        let success = await authenticate(reason)
        checking = false
        guard generation == attempt, !Task.isCancelled else { return false }
        failed = !success
        lastInput = .now
        return success
    }

    func setEnabled(_ value: Bool) async {
        guard !managed, enabled != value, await verify(value ? "Enable Velvet App Lock" : "Turn off Velvet App Lock") else { return }
        defaults.set(value, forKey: Self.key)
        enabled = value
    }

    func unlock(_ browser: Browser) async {
        guard browser.accessLocked, await verify("Unlock Velvet") else { return }
        browser.unlockContent()
    }

    func lock(_ browser: Browser, controls: WindowControls, session: PlaybackSession, menuBar: MenuBarController) {
        generation += 1
        failed = false
        guard enabled, !browser.accessLocked else { return }
        controls.cancelModeSwitch()
        controls.releaseFullScreen()
        controls.showingInfo = false
        controls.showingMiniLanguages = false
        if controls.miniPlayer {
            controls.toggleMiniPlayer()
            controls.applyFrame()
        }
        menuBar.remove()
        session.pause(browser)
        browser.lockContent()
        controls.window?.title = "Velvet"
    }

    static func due(minutes: Int, elapsed: Duration, playing: Bool) -> Bool {
        !playing && delays.contains(minutes) && elapsed >= .seconds(minutes * 60)
    }

    /// Count input in this app only. A movie playing uninterrupted is active use.
    func observeIdle(session: PlaybackSession, browser: Browser, lock: () -> Void) async {
        let minutes = idleMinutes
        guard enabled, minutes > 0 else { return }
        lastInput = .now
        let events: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                            .mouseMoved, .leftMouseDragged, .scrollWheel, .gesture]
        let observer = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.lastInput = .now }
            return event
        }
        defer { if let observer { NSEvent.removeMonitor(observer) } }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            let playing = browser.isPlayer && !browser.failedPlayer && (browser.library == nil || browser.embeddedPlayer) &&
                session.reading.playingVideo && (session.lastPlayerResponse.map { $0.duration(to: .now) < .seconds(5) } ?? false)
            if playing { lastInput = .now }
            if Self.due(minutes: minutes, elapsed: lastInput.duration(to: .now), playing: playing) {
                lock()
                return
            }
        }
    }
}

struct LockedSettings: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 18) {
            Label("Unlock Velvet to change Settings", systemImage: "lock")
            Button("Show Velvet") { openWindow(id: "player") }
        }.frame(width: 420, height: 190)
    }
}

struct LockScreen: View {
    @ObservedObject var lock: AppLock
    let browser: Browser

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 35)).foregroundStyle(.secondary)
            Text("Velvet is locked").font(.title2.bold())
            if lock.failed { Text("Authentication didn’t finish. Try again.").foregroundStyle(.secondary) }
            Button("Unlock Velvet") { Task { await lock.unlock(browser) } }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(lock.checking)
        }
        .padding(24)
        .frame(minWidth: 320, maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
        .velvetBackground()
        .navigationTitle("Velvet")
    }
}

struct PrivacySettings: View {
    @ObservedObject var lock: AppLock
    @ObservedObject var history: WatchHistory

    var body: some View {
        Section {
            Toggle("Require authentication to open Velvet", isOn: Binding(get: { lock.enabled }, set: { value in
                Task { await lock.setEnabled(value) }
            })).disabled(lock.checking || lock.managed)
            if lock.enabled {
                Picker("Lock after inactivity", selection: $lock.idleMinutes) {
                    Text("Never").tag(0)
                    ForEach(AppLock.delays, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                }.disabled(lock.idleManaged)
            }
            if lock.failed { Text("Authentication didn’t finish. Your setting is unchanged.").foregroundStyle(.secondary) }
        } header: { Text("App Lock") } footer: {
            Text("Unlock with Touch ID or your Mac’s sign-in method. The app also locks when your Mac locks. Watching a video keeps the idle timer paused.")
        }
        Section {
            Toggle("Start in Private Viewing", isOn: binding(\.startPrivate))
            Toggle("Conceal the window when inactive", isOn: binding(\.hideInactive))
            Toggle("Save searches for this profile", isOn: binding(\.saveSearches))
        } header: { Text("Current Netflix profile") } footer: {
            Text(history.recognized ? "These preferences apply to this profile on this Mac. The setting for all profiles takes priority when search history is off." : "Choose a profile in Netflix to change its preferences.")
        }.disabled(!history.recognized)
    }

    private func binding(_ key: WritableKeyPath<ProfilePrivacy, Bool>) -> Binding<Bool> {
        Binding(get: { history.privacy[keyPath: key] }, set: { history.setPrivacy(key, value: $0) })
    }
}
