import SwiftUI
import Testing
@testable import iNetflix

@MainActor
struct CinemaAndMiniTests {
    @Test func explicitCinemaCanFollowADeclinedAutomaticEntry() {
        var state = PlaybackFullScreen.ready
        let initial = state.start(eligible: false)
        let retry = state.start(eligible: true)
        let explicit = state.start(eligible: true, requested: true)
        let duplicate = state.start(eligible: true, requested: true)
        #expect(!initial && !retry && explicit && !duplicate)
        let queued = state.leave()
        let restore = state.entered()
        #expect(!queued && restore && state == .ready)
        var cancelled = PlaybackFullScreen.cancelledEntry
        let cancelRestore = cancelled.entered()
        let resume = cancelled.start(eligible: true)
        #expect(cancelRestore && !resume && cancelled == .manual)
    }

    @Test func automaticMiniRestoresSpaceAndApplicationRoles() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.collectionBehavior = [.primary, .moveToActiveSpace, .fullScreenPrimary, .participatesInCycle]
        let original = window.collectionBehavior
        let mini = MiniPlayerStyle(window, followApplications: true)
        #expect(window.collectionBehavior.contains([.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]))
        #expect(window.collectionBehavior.contains(.participatesInCycle))
        #expect(!window.collectionBehavior.contains(.primary))
        mini.restore(window)
        #expect(window.collectionBehavior == original)
    }

    @Test func restoreAfterDisplayRearrangement() {
        let frame = NSRect(x: 200, y: 120, width: 900, height: 600)
        let original = NSRect(x: 0, y: 40, width: 1280, height: 800)
        let origin = CinemaOrigin(frame: frame, screenID: "external", visibleFrame: original)
        let moved = NSRect(x: -1600, y: 80, width: 1600, height: 1000)
        #expect(origin.restored(on: moved) == frame.offsetBy(dx: -1600, dy: 240))
        #expect(origin.restored(on: nil) == frame)
    }

    @Test func surroundHonorsOldPreferenceAndExplicitOverridesPerDisplay() throws {
        _ = NSApplication.shared
        let suite = "CinemaSurround-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: CinemaProfile.key("dim", "tv"))
        #expect(CinemaProfile(screenID: "tv", defaults: defaults).surround == .dim)
        for preset in CinemaPreset.allCases {
            defaults.set(preset.surround.rawValue, forKey: CinemaProfile.key("surround", "tv"))
            defaults.set(preset.exit?.rawValue, forKey: CinemaProfile.key("exit", "tv"))
            defaults.set(preset.delay, forKey: CinemaProfile.key("delay", "tv"))
            let profile = CinemaProfile(screenID: "tv", defaults: defaults)
            #expect(profile.surround == preset.surround)
            #expect(profile.exit == preset.exit)
            #expect((profile.delay ?? 0) == preset.delay)
            #expect(CinemaProfile(screenID: "desktop", defaults: defaults).surround == .off)
        }
        let panel = CinemaDimming.shade(frame: NSRect(x: 0, y: 0, width: 640, height: 480), black: true)
        #expect(panel.isOpaque && panel.backgroundColor.alphaComponent == 1)
        #expect(panel.hidesOnDeactivate && panel.ignoresMouseEvents && !panel.isVisible)
    }

    @Test func snapDistanceAndInsetAreIndependent() {
        let screen = NSRect(x: -1280, y: 40, width: 1280, height: 800)
        for corner in MiniPlayerCorner.allCases {
            let frame = MiniPlayerLayout().frame(width: 384, relativeTo: .zero, in: screen, corner: corner, inset: 36)
            #expect(MiniPlayerCorner.near(frame, in: screen, distance: 36) == corner)
            #expect(MiniPlayerCorner.near(frame, in: screen, distance: 35) == nil)
        }
    }

    @Test func windowOpacityAndTransientStateStayWithTheirMode() throws {
        _ = NSApplication.shared
        let suite = "WindowModes-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "cinemaQuiet")
        defaults.set(0.7, forKey: "miniPlayerWindowOpacity")
        let controls = WindowControls(defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        controls.attach(window)
        let frame = window.frame
        window.alphaValue = 0.9
        let alpha = window.alphaValue
        controls.applicationSwitched(playing: true)
        #expect(!controls.miniPlayer)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        let workspace = NSWorkspace.shared
        let opaque = workspace.accessibilityDisplayShouldReduceTransparency ||
            workspace.accessibilityDisplayShouldIncreaseContrast
        #expect(abs(window.alphaValue - (opaque ? 1 : 0.7)) < 0.001)
        controls.toggleCinema()
        #expect(controls.cinemaRequest == 0)
        controls.showingMiniLanguages = true
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.alphaValue == alpha && !controls.showingMiniLanguages)
        controls.toggleCinema()
        #expect(controls.cinemaRequest == 1)
        #expect(!controls.quietCinema)
        controls.prepareCinema(on: nil)
        #expect(controls.quietCinema)
        controls.finishCinema()
        #expect(!controls.quietCinema && frame == window.frame)
    }
    @Test func miniRestoresResizeIncrementsBeforeCinema() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        for step in [NSSize(width: 1, height: 1), NSSize(width: 3, height: 2)] {
            window.resizeIncrements = step
            let mini = MiniPlayerStyle(window)
            window.aspectRatio = NSSize(width: 16, height: 9)
            mini.restore(window)
            #expect(window.resizeIncrements == step)
            #expect(window.aspectRatio == .zero)
        }
        let fixed = NSSize(width: 4, height: 3)
        window.aspectRatio = fixed
        let mini = MiniPlayerStyle(window)
        window.aspectRatio = NSSize(width: 16, height: 9)
        mini.restore(window)
        #expect(window.aspectRatio == fixed)
    }
}
