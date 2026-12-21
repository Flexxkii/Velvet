import AppKit
import Testing
@testable import iNetflix

@MainActor
struct ImmersivePlaybackTests {
    @Test func automaticFullScreenOnlyRestoresAnAutomaticEntry() {
        var state = PlaybackFullScreen.ready
        let manual = [state.start(eligible: false), state.start(eligible: true), state.leave()]
        #expect(manual == [false, false, false])
        let auto = [state.start(eligible: true), state.entered(), state.start(eligible: true), state.leave(), state.leave()]
        #expect(auto == [true, false, false, true, false])
        let start = state.start(eligible: true)
        let restore = state.entered()
        #expect(start && !restore)
        state.relinquish()
        let afterUserExit = [state.start(eligible: true), state.leave()]
        #expect(afterUserExit == [false, false])
    }

    @Test func defersRestorationDuringFullScreenAnimation() {
        var state = PlaybackFullScreen.ready
        let transitions = [state.start(eligible: true), state.leave(), state.leave(), state.entered(), state.leave()]
        #expect(transitions == [true, false, false, true, false])
        #expect(state == .ready)
        var declined = PlaybackFullScreen.leaveAfterEntry
        declined.relinquish()
        #expect(declined == .ready)
    }

    @Test func finishEstimateRequiresAdvancingVideoAndKnownRate() {
        let now = Date(timeIntervalSince1970: 1234)
        var sample = ["state": "Playing", "duration": "3600", "position": "600", "rate": "1.5"]
        #expect(Reading(sample).estimatedFinish(at: now) == now.addingTimeInterval(2000))
        sample["state"] = "Paused"
        #expect(Reading(sample).estimatedFinish(at: now) == nil)
        sample["state"] = "Playing"
        sample["rate"] = nil
        #expect(Reading(sample).estimatedFinish(at: now) == nil)
        sample["rate"] = "1"
        sample["position"] = "3600"
        #expect(Reading(sample).estimatedFinish(at: now) == nil)
    }

    @Test func seekFeedbackUsesDestinationAndDiscountsOrdinaryProgress() {
        func sample(_ position: Int, state: String = "Playing", duration: Int = 600) -> Reading {
            Reading(["state": state, "position": "\(position)", "duration": "\(duration)", "rate": "2"])
        }
        let start = sample(70)
        #expect(sample(80).seekDestination(from: start, elapsed: 5) == nil)
        #expect(sample(82).seekDestination(from: start, elapsed: 1) == 82)
        #expect(sample(62).seekDestination(from: start, elapsed: 1) == 62)
        #expect(sample(600, state: "Ended").seekDestination(from: start, elapsed: 1) == nil)
        #expect(sample(0, duration: 900).seekDestination(from: start, elapsed: 1) == nil)
        #expect(sample(80, state: "Paused").seekDestination(from: sample(70, state: "Paused"), elapsed: 50) == 80)
    }

    // Never order the test window onscreen. Use real AppKit title bar buttons.
    private func testWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.toolbar = NSToolbar()
        window.titlebarAppearsTransparent = false
        return window
    }

    @Test(.timeLimit(.minutes(1))) func restoresWindowAfterPlayback() async throws {
        let window = testWindow()
        let controls = ImmersivePlayback(idleInterval: .milliseconds(30))
        defer { controls.stop() }
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for type in buttons { #expect(window.standardWindowButton(type)?.isHidden == false) }
        controls.setActive(true, window: window)
        #expect(!controls.hidden)
        let deadline = ContinuousClock.now + .seconds(2)
        while !controls.hidden && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(controls.hidden)
        window.toolbar?.isVisible = false
        #expect(window.titlebarAppearsTransparent)
        for type in buttons { #expect(window.standardWindowButton(type)?.isHidden == true) }
        controls.setActive(false, window: nil)
        window.toolbar?.isVisible = true
        #expect(!controls.hidden)
        #expect(!window.titlebarAppearsTransparent)
        for type in buttons { #expect(window.standardWindowButton(type)?.isHidden == false) }
    }

    @Test(.timeLimit(.minutes(1))) func pauseCancelsPendingHide() async throws {
        let window = testWindow()
        let controls = ImmersivePlayback(idleInterval: .milliseconds(30))
        controls.setActive(true, window: window)
        controls.stop()
        try await Task.sleep(for: .milliseconds(80))
        #expect(!controls.hidden)
        #expect(window.standardWindowButton(.closeButton)?.isHidden == false)
    }
}
