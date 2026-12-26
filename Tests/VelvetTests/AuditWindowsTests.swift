import AppKit
import Testing
@testable import Velvet

@MainActor
struct AuditWindowsTests {
    @Test func miniGeometryAcrossPortraitAndStackedScreens() {
        let screens = [
            NSRect(x: -1080, y: -430, width: 1080, height: 1840),
            NSRect(x: 150, y: 920, width: 1280, height: 680),
            NSRect(x: 0, y: -768, width: 1024, height: 720)
        ]
        for screen in screens {
            for aspect: CGFloat in [0.5, 0.75, 16.0 / 9, 2.4, 4] {
                let layout = MiniPlayerLayout(aspect: aspect)
                for corner in MiniPlayerCorner.allCases {
                    for size in MiniPlayerSize.allCases {
                        let frame = layout.frame(width: size.width, relativeTo: .zero, in: screen, corner: corner, inset: 48)
                        #expect(screen.contains(frame))
                        #expect(abs(frame.height - frame.width / aspect) <= 0.5)
                        #expect(frame.width >= MiniPlayerLayout.minimum.width)
                        #expect(frame.height >= MiniPlayerLayout.minimum.height)
                        let repeated = layout.frame(width: frame.width, relativeTo: frame, in: screen)
                        #expect(repeated == frame)
                    }
                }
            }
        }
    }

    @Test func dimmingSkipsExemptOverlapAndSpanningWindow() {
        let player = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let high = player.offsetBy(dx: 0, dy: 900)
        let low = player.offsetBy(dx: 0, dy: -900)
        let left = player.offsetBy(dx: -1440, dy: 0)
        let window = player.insetBy(dx: 30, dy: -1).offsetBy(dx: 0, dy: 1)
        let candidates = [high, low, player, left, low, player.offsetBy(dx: 1439, dy: 0)]
        let targets = CinemaDimming.targets(screens: candidates, playback: player, window: window,
                                           excluded: [left.offsetBy(dx: -1, dy: 0)])
        #expect(targets == [low])
    }

    @Test func displayTiePrefersActiveAndRejectsEmptyPreferred() {
        func display(_ id: String, _ width: CGFloat, _ hdr: Double) -> CinemaDisplay {
            CinemaDisplay(id: id, name: id, frame: NSRect(x: 0, y: 0, width: width, height: 900),
                          headroom: CinemaHeadroom(current: 1, potential: hdr))
        }
        let screens = [display("first", 1200, 4), display("empty", 0, 12),
                       display("unknown", 1200, .nan), display("active", 1200, 4)]
        for fallback in CinemaFallback.allCases {
            let selected = CinemaDisplay.select(from: screens, preferred: "empty", current: "active", fallback: fallback)
            #expect(selected?.id == "active")
        }
    }

    @Test func repeatedDeparturesKeepPendingCancellationUntilEntry() {
        var mode = PlaybackFullScreen.cancelledEntry
        let actions = [mode.leave(exit: .manual), mode.leave(exit: .manual), mode.entered(), mode.entered()]
        #expect(actions == [false, false, true, false])
        #expect(mode == .ready)
    }

    @Test func cinemaRestoresByIdentityBeforeFittingAfterResolutionChange() {
        let old = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let source = NSRect(x: 0, y: 0, width: 1280, height: 900)
        let neighbor = source.offsetBy(dx: 1280, dy: 0)
        let original = NSRect(x: 1560, y: 740, width: 900, height: 600)
        let origin = CinemaOrigin(frame: original, screenID: "source", visibleFrame: old)
        let minimum = NSSize(width: 760, height: 450)
        let fitted = origin.fittedFrame(displays: [("neighbor", neighbor), ("source", source)],
                                        fallback: neighbor, minimum: minimum)
        #expect(source.contains(fitted))
        #expect(fitted.size == original.size)
        #expect(fitted.maxX == source.maxX)
        #expect(fitted.maxY == source.maxY - 100)

        let unplugged = origin.fittedFrame(displays: [("neighbor", neighbor)], fallback: neighbor, minimum: minimum)
        #expect(neighbor.contains(unplugged))
        let remaining = NSRect(x: -800, y: -640, width: 800, height: 640)
        let moved = origin.fittedFrame(displays: [("remaining", remaining)], fallback: remaining, minimum: minimum)
        #expect(remaining.contains(moved))
        #expect(moved.width == remaining.width)
    }

    @Test func interruptedSpaceReconcilesAndAllowsNextModeSwitch() throws {
        _ = NSApplication.shared
        let suite = "AuditSpace-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        let original = window.frame
        controls.prepareCinema(on: nil)
        let center = NotificationCenter.default
        center.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        controls.toggleMiniPlayer()
        controls.recoverInterruptedSpace()
        #expect(!controls.cinemaMode && !controls.fullScreen && !controls.miniPlayer)
        #expect(!controls.cinemaBlack && controls.columns == .all)
        #expect(window.frame == original)

        center.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        center.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        controls.recoverInterruptedSpace() // A normal completion cancelled the timeout.
        #expect(controls.fullScreen)
        center.post(name: NSWindow.willExitFullScreenNotification, object: window)
        controls.recoverInterruptedSpace()
        #expect(!controls.fullScreen && window.titlebarAccessoryViewControllers.isEmpty)
        controls.toggleMiniPlayer()
        #expect(controls.miniPlayer)
    }
}
