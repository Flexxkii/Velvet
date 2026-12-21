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

    private func settle() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    // Keep this window offscreen. Simulate visibility only after restoring
    // its frame, and intercept the call that would ask macOS for a Space.
    private final class FullScreenProbe: NSWindow {
        var ready = false
        var toggles = 0
        override var isVisible: Bool { ready }
        override func toggleFullScreen(_ sender: Any?) {
            toggles += 1
            #expect(aspectRatio == .zero)
            #expect(level == .normal)
        }
    }

    @Test func nativeFullScreenWaitsForMiniFrameRestoration() async throws {
        _ = NSApplication.shared
        let suite = "NativeSpace-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = FullScreenProbe(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                                     styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        let original = window.frame
        window.resizeIncrements = NSSize(width: 3, height: 2)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        controls.toggleFullScreen()
        #expect(!controls.miniPlayer && window.toggles == 0)
        controls.applyFrame()
        #expect(window.frame == original && window.resizeIncrements == NSSize(width: 3, height: 2))
        window.ready = true
        await settle()
        await settle()
        #expect(window.toggles == 1)
        controls.toggleFullScreen()
        controls.cancelModeSwitch()
        await settle()
        #expect(window.toggles == 1)
        window.ready = false
    }

    @Test func windowOpacityAndTransientStateStayWithTheirMode() async throws {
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
        controls.showingMiniLanguages = true
        controls.toggleCinema()
        #expect(!controls.miniPlayer && controls.cinemaRequest == 0)
        controls.applyFrame()
        #expect(window.alphaValue == alpha && !controls.showingMiniLanguages)
        #expect(window.frame == frame && window.aspectRatio == .zero)
        await settle()
        #expect(controls.cinemaRequest == 1)
        #expect(!controls.quietCinema)
        controls.prepareCinema(on: nil)
        #expect(controls.quietCinema)
        controls.finishCinema()
        #expect(!controls.quietCinema && frame == window.frame)
    }

    @Test func cancelPendingCinemaWhenLeavingMiniForTheLibrary() async throws {
        _ = NSApplication.shared
        let suite = "CancelCinema-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        controls.toggleCinema()
        controls.applyFrame()
        controls.cancelModeSwitch()
        await settle()
        #expect(!controls.miniPlayer && controls.cinemaRequest == 0 && !controls.cinemaBlack)
    }

    @Test func miniWaitsForCinemaToReleaseItsSpaceAndKeepsBothFrames() async throws {
        _ = NSApplication.shared
        let suite = "SpaceExit-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        let frame = window.frame
        controls.toggleMiniPlayer()
        controls.applyFrame()
        controls.resizeMiniPlayer(to: .small)
        let mini = window.frame
        controls.toggleMiniPlayer()
        controls.applyFrame()
        controls.prepareCinema(on: nil)
        let center = NotificationCenter.default
        defaults.set(true, forKey: "cinemaFade")
        center.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        #expect(controls.cinemaBlack == !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        center.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        #expect(!controls.cinemaBlack)
        controls.toggleMiniPlayer()
        center.post(name: NSWindow.willExitFullScreenNotification, object: window)
        #expect(!controls.miniPlayer && controls.fullScreen)
        center.post(name: NSWindow.didExitFullScreenNotification, object: window)
        #expect(!controls.cinemaBlack && !controls.cinemaMode && !controls.fullScreen)
        await settle()
        #expect(controls.miniPlayer)
        controls.applyFrame()
        #expect(window.frame == mini)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame == frame)
    }

    @Test func cinemaBorrowsAndReturnsExistingSpace() throws {
        _ = NSApplication.shared
        let suite = "BorrowCinema-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        let immersion = ImmersivePlayback()
        controls.attach(window)
        controls.columns = .all
        let center = NotificationCenter.default
        center.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        center.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        immersion.toggleCinema(controls: controls)
        #expect(controls.fullScreen && controls.cinemaMode && controls.columns == .detailOnly)
        immersion.toggleCinema(controls: controls)
        #expect(controls.fullScreen && !controls.cinemaMode && controls.columns == .all)
    }

    @Test func preferredDisplayWinsAndFallbackUsesPotentialHeadroom() {
        func screen(_ id: String, _ width: CGFloat, _ potential: Double) -> CinemaDisplay {
            CinemaDisplay(id: id, name: id, frame: NSRect(x: 0, y: 0, width: width, height: 900),
                          headroom: CinemaHeadroom(current: 1, potential: potential))
        }
        let screens = [screen("desk", 1920, 1), screen("hdr", 1600, 8), screen("tv", 3840, 4)]
        func choice(_ fallback: CinemaFallback, _ preferred: String? = "removed") -> String? {
            CinemaDisplay.select(from: screens, preferred: preferred, current: "desk", fallback: fallback)?.id
        }
        #expect(choice(.current) == "desk")
        #expect(choice(.hdr) == "hdr")
        #expect(choice(.largest) == "tv")
        #expect(choice(.hdr, "tv") == "tv")
        #expect(CinemaDisplay.select(from: [], preferred: nil, current: nil, fallback: .hdr) == nil)
    }

    @Test func protectAnUncoveredSecondaryDisplayAndClampInvalidStrength() throws {
        _ = NSApplication.shared
        let suite = "DimStrength-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = CinemaProfile.key("dimStrength", "tv")
        defaults.set(4.5, forKey: key)
        #expect(CinemaProfile(screenID: "tv", defaults: defaults).dimStrength == 0.65)
        defaults.set(0.35, forKey: key)
        defaults.set(true, forKey: CinemaProfile.key("keepVisible", "desk"))
        let profile = CinemaProfile(screenID: "tv", defaults: defaults)
        #expect(CinemaProfile(screenID: "desk", defaults: defaults).keepVisible)
        let tv = NSRect(x: 0, y: 0, width: 1280, height: 900)
        let desk = tv.offsetBy(dx: 1280, dy: 0)
        let left = tv.offsetBy(dx: -1280, dy: 0)
        let targets = CinemaDimming.targets(screens: [desk, tv, left], playback: tv, window: tv, excluded: [desk])
        #expect(targets == [left])
        let shade = CinemaDimming.shade(frame: left, strength: profile.dimStrength)
        #expect(abs(shade.backgroundColor.alphaComponent - 0.35) < 0.001)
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
