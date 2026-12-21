import AppKit
import Testing
@testable import iNetflix

@MainActor
struct CinemaDisplayTests {
    @Test func profileMatchesPlaybackScreenAndDimmingRequiresOptIn() throws {
        let suite = "CinemaProfiles-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(CinemaExit.titleEnds.rawValue, forKey: CinemaProfile.key("exit", "external"))
        defaults.set(true, forKey: CinemaProfile.key("dim", "external"))
        defaults.set(6.0, forKey: CinemaProfile.key("delay", "external"))
        let external = CinemaProfile(screenID: "external", defaults: defaults)
        #expect(external.exit == .titleEnds && external.delay == 6 && external.dim)
        defaults.set(99, forKey: CinemaProfile.key("delay", "builtin"))
        for screen in ["builtin", "", nil] {
            let profile = CinemaProfile(screenID: screen, defaults: defaults)
            #expect(profile.exit == nil && profile.delay == nil && !profile.dim)
        }
    }

    @Test func dimmingSkipsMirroredAdjacentWindowAndMissingDisplays() {
        let main = NSRect(x: 0, y: 0, width: 1400, height: 900)
        let left = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
        let screens = [main, left, main, left]
        #expect(CinemaDimming.targets(screens: screens, playback: main, window: main) == [left])
        #expect(CinemaDimming.targets(screens: [left], playback: main, window: main).isEmpty)
        let spanning = main.offsetBy(dx: -200, dy: 0)
        #expect(CinemaDimming.targets(screens: screens, playback: main, window: spanning).isEmpty)
        #expect(WindowControls.needsDisplayFallback(left, displays: [main]))
        #expect(!WindowControls.needsDisplayFallback(main, displays: [main]))
        #expect(!WindowControls.needsDisplayFallback(left, displays: []))
    }

    @Test func shadesAreClickThroughAndHideOnDeactivation() {
        _ = NSApplication.shared
        let shade = CinemaDimming.shade(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        #expect(!shade.isVisible && shade.ignoresMouseEvents && shade.hidesOnDeactivate)
        #expect(shade.styleMask.contains(.nonactivatingPanel))
        #expect(!shade.isOpaque && shade.backgroundColor.alphaComponent < 1)
    }

    @Test func headroomDistinguishesAvailableAndPotentialValues() {
        let screen = CinemaHeadroom(current: 1, potential: 8)
        #expect(screen.summary.contains("now") && screen.summary.contains("potential"))
        #expect(CinemaHeadroom(current: .nan, potential: 4).summary == "Unavailable")
    }

    @Test func fullScreenAndSleepRestoreWindowControls() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        let workspace = NotificationCenter()
        let immersion = ImmersivePlayback(idleInterval: .milliseconds(50), workspace: workspace)
        defer { immersion.stop() }
        func waitUntilHidden(_ expected: Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while immersion.hidden != expected && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(immersion.hidden == expected)
        }
        immersion.setActive(true, window: window)
        try await waitUntilHidden(true)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        #expect(!immersion.hidden && window.standardWindowButton(.closeButton)?.isHidden == false)
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        try await waitUntilHidden(true)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        try await waitUntilHidden(false)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await waitUntilHidden(true)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(!immersion.hidden)
    }
}
