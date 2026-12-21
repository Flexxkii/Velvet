import AppKit
import Combine
import CoreAudio
import Network

@MainActor
final class SystemEvents: ObservableObject {
    enum Event {
        case locked, headphonesDisconnected, willSleep, didWake, offline, online
    }

    var onAccessLock: (() -> Void)?
    var onPrivacyLock: (() -> Void)?
    private let defaults: UserDefaults
    private let workspace: NotificationCenter
    private var handle: (@MainActor (Event) -> Void)?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var network: NWPathMonitor?
    private var connected: Bool?
    private var audio: HeadphoneMonitor?
    private(set) var displayActivity: (any NSObjectProtocol)?
    private var playing = false
    private var asleep = false
    private var screensAsleep = false
    private var screenLocked = false
    private var sessionInactive = false

    var isLocked: Bool { screenLocked || sessionInactive }

    init(defaults: UserDefaults = .standard, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.defaults = defaults
        self.workspace = workspace
    }

    isolated deinit { stop() }

    func start(_ handle: @escaping @MainActor (Event) -> Void) {
        self.handle = handle
        guard network == nil else { return }
        listen(workspace, NSWorkspace.willSleepNotification) {
            $0.asleep = true
            $0.setPlaying(false)
            $0.handle?(.willSleep)
        }
        listen(workspace, NSWorkspace.didWakeNotification) {
            $0.asleep = false
            $0.handle?(.didWake)
        }
        listen(workspace, NSWorkspace.screensDidSleepNotification) {
            $0.screensAsleep = true
            $0.updateDisplay()
        }
        listen(workspace, NSWorkspace.screensDidWakeNotification) {
            $0.screensAsleep = false
            $0.updateDisplay()
        }
        listen(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.lock(session: true) }
        listen(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.lock(session: false) }

        // Session switching and the lock screen are separate on macOS. These
        // distributed notifications are best-effort, never a reason to play.
        let distributed = DistributedNotificationCenter.default()
        listen(distributed, .init("com.apple.screenIsLocked")) { $0.lock(screen: true) }
        listen(distributed, .init("com.apple.screenIsUnlocked")) { $0.lock(screen: false) }

        let monitor = NWPathMonitor()
        network = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            MainActor.assumeIsolated {
                guard let self, let monitor, monitor === self.network else { return }
                self.connectivityChanged(online: path.status == .satisfied)
            }
        }
        monitor.start(queue: .main)
    }

    private func listen(_ center: NotificationCenter, _ name: Notification.Name,
                        _ action: @escaping @MainActor (SystemEvents) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.handle != nil else { return }
                action(self)
            }
        }
        observers.append((center, token))
    }

    func lock(screen: Bool? = nil, session: Bool? = nil) {
        let wasLocked = isLocked
        if let screen { screenLocked = screen }
        if let session { sessionInactive = session }
        updateDisplay()
        if isLocked, !wasLocked { onAccessLock?() }
        if isLocked, !wasLocked, defaults.bool(forKey: "privateOnLock") { onPrivacyLock?() }
        if isLocked, !wasLocked, defaults.object(forKey: "pauseWhenLocked") as? Bool ?? true {
            handle?(.locked)
        }
    }

    func connectivityChanged(online: Bool) {
        let previous = connected
        connected = online
        if !online, previous != false { handle?(.offline) }
        if online, previous == false { handle?(.online) }
    }

    func setPlaying(_ playing: Bool, monitorAudio: Bool? = nil) {
        self.playing = playing && !asleep
        updateDisplay()
        if (monitorAudio ?? self.playing) && !asleep && defaults.bool(forKey: "pauseWhenHeadphonesDisconnect") {
            if audio == nil {
                audio = HeadphoneMonitor { [weak self] in self?.handle?(.headphonesDisconnected) }
            }
        } else {
            audio = nil
        }
    }

    private func updateDisplay() {
        let enabled = defaults.object(forKey: "preventDisplaySleep") as? Bool ?? true
        if enabled && playing && !isLocked && !screensAsleep && !asleep {
            if displayActivity == nil {
                displayActivity = ProcessInfo.processInfo.beginActivity(
                    options: .idleDisplaySleepDisabled, reason: "Playing Netflix video")
            }
        } else if let displayActivity {
            ProcessInfo.processInfo.endActivity(displayActivity)
            self.displayActivity = nil
        }
    }

    func stop() {
        handle = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        network?.cancel()
        network = nil
        connected = nil
        setPlaying(false)
        asleep = false
        screensAsleep = false
        screenLocked = false
        sessionInactive = false
    }
}

/// Track the selected output and the jack on Macs that share one device
/// between internal speakers and wired headphones. No microphone is opened.
@MainActor
final class HeadphoneMonitor {
    private let disconnected: () -> Void
    private var listener: AudioObjectPropertyListenerBlock?
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var device: AudioDeviceID?
    private var headphones = false
    private var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private var source = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    init(disconnected: @escaping () -> Void) {
        self.disconnected = disconnected
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.outputChanged() }
        }
        listener = block
        AudioObjectAddPropertyListenerBlock(system, &output, .main, block)
        outputChanged()
    }

    isolated deinit {
        if let listener {
            AudioObjectRemovePropertyListenerBlock(system, &output, .main, listener)
            if let device { AudioObjectRemovePropertyListenerBlock(device, &source, .main, listener) }
        }
    }

    private func outputChanged() {
        guard let listener, let current = values(system, output.mSelector).first,
              current != kAudioObjectUnknown else { return }
        if device != current {
            if let device { AudioObjectRemovePropertyListenerBlock(device, &source, .main, listener) }
            device = current
            AudioObjectAddPropertyListenerBlock(current, &source, .main, listener)
        }
        let outputs = values(current, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        let terminals = outputs.flatMap { values($0, kAudioStreamPropertyTerminalType) }
        let sources = values(current, source.mSelector, scope: source.mScope)
        let transport = values(current, kAudioDevicePropertyTransportType).first
        let wasHeadphones = headphones
        headphones = Self.isHeadphoneOutput(terminals: terminals, sources: sources, transport: transport)
        if wasHeadphones && !headphones { disconnected() }
    }

    static func isHeadphoneOutput(terminals: [UInt32], sources: [UInt32], transport: UInt32?) -> Bool {
        // Older built-in devices expose the headphone jack as the 'hdpn' data source.
        if sources.contains(0x6864706E) || terminals.contains(kAudioStreamTerminalTypeHeadphones) { return true }
        // Some Bluetooth headsets expose a generic or unknown output terminal.
        let wireless = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        return wireless && !terminals.contains(kAudioStreamTerminalTypeSpeaker)
    }

    private func values(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [UInt32] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        let stride = UInt32(MemoryLayout<UInt32>.stride)
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &bytes) == noErr,
              bytes > 0, bytes.isMultiple(of: stride) else { return [] }
        var values = [UInt32](repeating: 0, count: Int(bytes / stride))
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &bytes, &values) == noErr else { return [] }
        return Array(values.prefix(Int(bytes / stride)))
    }
}
