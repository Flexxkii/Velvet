import AppKit
import Testing
@testable import iNetflix

struct MiniPlayerTests {
    @Test func timelineOnlyOffersValidPlaybackRanges() throws {
        var sample = ["state": "Paused", "position": "0", "duration": "3601.5"]
        let timeline = try #require(PlaybackTimeline(Reading(sample)))
        #expect(timeline.position == 0)
        #expect(timeline.destination(-10) == 0)
        #expect(timeline.destination(127.5) == 127.5)
        #expect(timeline.destination(3601.5) == 3600.5)
        #expect(timeline.destination(4000) < timeline.duration)
        for duration in ["0", "NaN", "Infinity", "604801", "1e25"] {
            sample["duration"] = duration
            #expect(PlaybackTimeline(Reading(sample)) == nil)
        }
        sample["duration"] = "120"
        sample["position"] = "121"
        #expect(PlaybackTimeline(Reading(sample)) == nil)
        sample["position"] = nil
        #expect(PlaybackTimeline(Reading(sample)) == nil)
        sample["position"] = "120"
        sample["state"] = "Ended"
        #expect(PlaybackTimeline(Reading(sample)) == nil)
    }

    @Test func onlyVideoDoubleClickRestoresOnRelease() {
        var clicks = MiniPlayerClicks()
        #expect(clicks.down(count: 1, overVideo: true) == .pass)
        #expect(clicks.up() == .pass)
        #expect(clicks.down(count: 2, overVideo: true) == .consume)
        #expect(clicks.up() == .restore)
        #expect(clicks.up() == .pass)
        #expect(clicks.down(count: 2, overVideo: false) == .pass)
        #expect(clicks.up() == .pass)
    }

    @Test func videoAspectAndFallback() {
        #expect(MiniPlayerLayout.aspect(width: nil, height: 720) == nil)
        #expect(MiniPlayerLayout.aspect(width: 1280, height: 0) == nil)
        #expect(MiniPlayerLayout.aspect(width: 0, height: 1080) == nil)
        #expect(MiniPlayerLayout.aspect(width: 3840, height: 1600) == 2.4)
        #expect(MiniPlayerLayout().aspect == 16.0 / 9)
    }

    @Test func cornerPlacementAndResizingOnSecondaryDisplay() {
        let screen = NSRect(x: -1440, y: 80, width: 1440, height: 900)
        let layout = MiniPlayerLayout()
        for corner in MiniPlayerCorner.allCases {
            let frame = layout.frame(width: 512, relativeTo: .zero, in: screen, corner: corner)
            #expect(screen.contains(frame))
            #expect(MiniPlayerCorner.near(frame, in: screen) == corner)
            let resized = layout.frame(width: 704, relativeTo: frame, in: screen)
            #expect(resized.size == NSSize(width: 704, height: 396))
            #expect(MiniPlayerCorner.near(resized, in: screen) == corner)
        }
        let edge = NSRect(x: screen.minX, y: screen.midY, width: 320, height: 180)
        #expect(MiniPlayerCorner.near(edge, in: screen) == nil)
        let tall = MiniPlayerLayout(aspect: 0.75).frame(width: 900, relativeTo: edge, in: screen)
        #expect(screen.contains(tall))
        #expect(tall.size == NSSize(width: 675, height: 900))
    }

    @MainActor private func makeWindow() -> NSWindow {
        _ = NSApplication.shared
        return NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                        styleMask: [.titled, .resizable, .closable, .fullSizeContentView],
                        backing: .buffered, defer: false)
    }

    @Test @MainActor func presetsAndCroppedVideoRestoreOriginalWindow() throws {
        let suite = "MiniTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = makeWindow()
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        let original = window.frame
        let ratio = window.aspectRatio
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame.size == NSSize(width: 512, height: 288))
        #expect(window.standardWindowButton(.closeButton)?.isHidden == true)
        controls.resizeMiniPlayer(to: .small)
        controls.moveMiniPlayer(to: .topLeft)
        let left = window.frame.minX, top = window.frame.maxY
        controls.updateMiniPlayerAspect(2.4)
        #expect(window.frame.size == NSSize(width: 384, height: 160))
        #expect(window.frame.minX == left && window.frame.maxY == top)
        #expect(window.aspectRatio.width / window.aspectRatio.height == 2.4)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame == original)
        #expect(window.aspectRatio == ratio)
        #expect(window.standardWindowButton(.closeButton)?.isHidden == false)
        defaults.set(MiniPlayerSize.large.rawValue, forKey: "miniPlayerSize")
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame.size == NSSize(width: 704, height: 396))
        #expect(window.frame.minX == left && window.frame.maxY == top)
    }

    @Test @MainActor func snapPreferenceAndCustomPosition() async throws {
        let suite = "MiniTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = makeWindow()
        let controls = WindowControls(defaults: defaults)
        controls.attach(window)
        controls.toggleMiniPlayer()
        controls.applyFrame()
        let screen = try #require(window.screen?.visibleFrame)
        let origin = NSPoint(x: screen.minX + 4, y: screen.minY + 4)
        defaults.set(false, forKey: "miniPlayerSnap")
        window.setFrameOrigin(origin)
        await Task.yield()
        controls.toggleMiniPlayer()
        controls.applyFrame()
        controls.toggleMiniPlayer()
        controls.applyFrame()
        #expect(window.frame.origin == origin)
        defaults.set(true, forKey: "miniPlayerSnap")
        window.setFrameOrigin(NSPoint(x: origin.x + 1, y: origin.y))
        let deadline = ContinuousClock.now + .seconds(2)
        while window.frame.minX != screen.minX + 24 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(window.frame.origin == NSPoint(x: screen.minX + 24, y: screen.minY + 24))
    }
}
