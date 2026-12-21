import AppKit
import CoreAudio
import Testing
@testable import iNetflix

@MainActor
struct SystemEventsTests {
    private let workspace = NotificationCenter()
    private let suite = "iNetflix.systemEventsTests.\(UUID().uuidString)"

    @Test func reconnectRequiresKnownLossAndSuppressesDuplicates() {
        var events: [SystemEvents.Event] = []
        let system = SystemEvents(workspace: workspace)
        system.start { events.append($0) }
        defer { system.stop() }
        for online in [true, true, false, false, true, true] {
            system.connectivityChanged(online: online)
        }
        #expect(events == [.offline, .online])
        system.stop()
        system.start { events.append($0) }
        system.connectivityChanged(online: true)
        #expect(events == [.offline, .online])
    }

    @Test func lockAndInactiveSessionOverlapWithoutDuplicatePauses() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let system = SystemEvents(defaults: defaults, workspace: workspace)
        var events: [SystemEvents.Event] = []
        system.start { events.append($0) }
        defer { system.stop() }
        system.lock(screen: true)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        system.lock(screen: false)
        #expect(system.isLocked)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        #expect(!system.isLocked)
        defaults.set(false, forKey: "pauseWhenLocked")
        system.lock(screen: true)
        #expect(system.isLocked)
        #expect(events == [.locked])
    }

    @Test func displayActivityFollowsPlaybackAndSleepIsSeparateFromLock() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let system = SystemEvents(defaults: defaults, workspace: workspace)
        var events: [SystemEvents.Event] = []
        system.start { events.append($0) }
        defer { system.stop() }
        system.setPlaying(true)
        let first = try #require(system.displayActivity)
        system.setPlaying(true)
        #expect(system.displayActivity === first)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(system.displayActivity == nil)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        #expect(system.displayActivity != nil)
        #expect(events.isEmpty)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        system.setPlaying(true)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(system.displayActivity == nil)
        #expect(events == [.willSleep, .didWake])
        defaults.set(false, forKey: "preventDisplaySleep")
        system.setPlaying(true)
        #expect(system.displayActivity == nil)
        defaults.set(true, forKey: "preventDisplaySleep")
        system.setPlaying(true)
        system.stop()
        #expect(system.displayActivity == nil)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        #expect(events == [.willSleep, .didWake])
    }

    @Test func identifiesHeadphoneRoutesWithoutTreatingKnownSpeakersAsHeadsets() {
        #expect(HeadphoneMonitor.isHeadphoneOutput(terminals: [kAudioStreamTerminalTypeHeadphones],
                                                   sources: [], transport: kAudioDeviceTransportTypeUSB))
        #expect(HeadphoneMonitor.isHeadphoneOutput(terminals: [], sources: [0x6864706E],
                                                   transport: kAudioDeviceTransportTypeBuiltIn))
        #expect(HeadphoneMonitor.isHeadphoneOutput(terminals: [kAudioStreamTerminalTypeUnknown],
                                                   sources: [], transport: kAudioDeviceTransportTypeBluetooth))
        #expect(!HeadphoneMonitor.isHeadphoneOutput(terminals: [kAudioStreamTerminalTypeSpeaker],
                                                    sources: [], transport: kAudioDeviceTransportTypeBluetoothLE))
        #expect(!HeadphoneMonitor.isHeadphoneOutput(terminals: [], sources: [], transport: nil))
    }
}
