import Playback
import SwiftUI
import WebKit

enum SkipInterval {
    static let choices = [5, 10, 15, 30]
    static func valid(_ value: Int) -> Int { choices.contains(value) ? value : 10 }

    static func seconds(for command: TransportCommand, defaults: UserDefaults = .standard) -> Int {
        switch command {
        case .backward: valid(defaults.integer(forKey: "skipBackward"))
        case .forward: valid(defaults.integer(forKey: "skipForward"))
        default: 10
        }
    }
}

struct SkipIntervalPreferences: View {
    @AppStorage("skipBackward") private var backward = 10
    @AppStorage("skipForward") private var forward = 10
    @AppStorage("replayInterval") private var replay = 15

    var body: some View {
        Section("Skip and replay intervals") {
            interval("Skip back", value: $backward)
            interval("Skip forward", value: $forward)
            interval("Smart Replay", value: $replay, fallback: 15)
            Text("Press Smart Replay again during a replay to repeat the same segment.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func interval(_ label: String, value: Binding<Int>, fallback: Int = 10) -> some View {
        Picker(label, selection: Binding(get: { SkipInterval.choices.contains(value.wrappedValue) ? value.wrappedValue : fallback },
                                         set: { value.wrappedValue = $0 })) {
            ForEach(SkipInterval.choices, id: \.self) { Text("\($0) seconds").tag($0) }
        }
    }
}

@MainActor
final class SmartReplay {
    static func interval(_ value: Int, title: String? = nil, profileKey: String? = nil,
                         defaults: UserDefaults = .standard) -> Int {
        if let custom = LanguageSeries(title: title, profileKey: profileKey)?.replayInterval(in: defaults) {
            return custom
        }
        return SkipInterval.choices.contains(value) ? value : 15
    }

    private struct Request {
        let path: String
        let document: Int
        let token = UUID().uuidString
        var segment: ClosedRange<Double>?
        var finishing = false
        var repeating = false

        var arguments: [String: String] { ["expectedPath": path, "replayToken": token] }

        @MainActor
        func matches(_ browser: Browser) -> Bool {
            browser.isPlayer && !browser.loading && browser.failure == nil && browser.document == document &&
                browser.url?.path == path && browser.webView.url == browser.url
        }
    }

    private weak var browser: Browser?
    private var active: Request?
    var isActive: Bool { active != nil }
    var isSeeking: Bool { active.map { $0.segment == nil || $0.repeating } ?? false }

    func start(browser: Browser, session: PlaybackSession, profileKey: String?) {
        guard let path = browser.requestedPath, browser.canShowInfo, browser.sheet == nil,
              !session.offline, !session.system.isLocked, !session.playerBlocked else { return }
        if var request = active {
            guard request.matches(browser), request.segment != nil, !request.finishing, !request.repeating else { return }
            request.repeating = true
            active = request
            var arguments: [String: Any] = request.arguments
            arguments["repeatSegment"] = true
            browser.webView.callAsyncJavaScript(SmartReplayReadout.start, arguments: arguments,
                                                in: nil, in: .defaultClient) { [weak self, weak browser, request] result in
                guard let self, active?.token == request.token else { return }
                active?.repeating = false
                guard let browser, request.matches(browser) else { cancel(); return }
                if case .success(let value) = result, let data = value as? [String: Any],
                   data["captions"] as? String == "repeat" {
                    browser.showNotice("Smart Replay · Repeating the same segment")
                } else {
                    browser.showNotice("Couldn’t repeat this segment. Check the player controls.")
                }
            }
            return
        }
        let request = Request(path: path, document: browser.document)
        guard request.matches(browser) else { return }
        self.browser = browser
        active = request
        let choice = session.languages.beginReplay(path: path, profileKey: profileKey, title: session.title)
        var arguments: [String: Any] = request.arguments
        arguments["replayInterval"] = Self.interval(UserDefaults.standard.integer(forKey: "replayInterval"),
                                                    title: session.title, profileKey: profileKey)
        arguments["subtitles"] = choice.subtitles
        arguments["preferences"] = choice.preferences
        browser.webView.callAsyncJavaScript(SmartReplayReadout.start, arguments: arguments,
                                            in: nil, in: .defaultClient) { [weak self, weak browser] result in
            guard let self, active?.token == request.token else { return }
            guard let browser, request.matches(browser) else { cancel(); return }
            guard case .success(let value) = result, let data = value as? [String: Any],
                  let from = data["start"] as? Double, let end = data["end"] as? Double,
                  from.isFinite, end.isFinite, from >= 0, end > from else {
                cancel()
                let message: String
                switch result {
                case .failure:
                    message = "WebKit couldn’t run Smart Replay. Try reopening the title."
                case .success(let value):
                    switch value as? String {
                    case "timeline": message = "Netflix’s timeline is unavailable. Show the controls and try again."
                    case "position": message = "The player didn’t reach the replay position. Try the timeline."
                    case "paused": message = "Playback paused during replay. Press Play to continue."
                    default: message = "Replay interrupted. Close any player menus and try again."
                    }
                }
                browser.showNotice(message)
                return
            }
            active?.segment = from...end
            switch data["captions"] as? String {
            case "temporary", "shared":
                browser.showNotice("Smart Replay · Subtitles on for this segment")
            case "on":
                browser.showNotice("Smart Replay · Subtitles already on")
            default:
                browser.showNotice("Replaying · Couldn’t confirm subtitles")
            }
        }
    }

    // Follow media time, so pauses and buffering don't cut the replay short.
    func observe(browser: Browser, sample: Reading, blocked: Bool) {
        guard var request = active else { return }
        guard request.matches(browser) else { cancel(); return }
        guard !blocked, !request.finishing, !request.repeating, let segment = request.segment, let position = sample.position,
              position >= segment.upperBound || position < segment.lowerBound - 2 || sample.state == "Ended" else { return }
        request.finishing = true
        active = request
        browser.webView.callAsyncJavaScript(SmartReplayReadout.finish, arguments: request.arguments,
                                            in: nil, in: .defaultClient) { [weak self, weak browser, request] result in
            guard let self, active?.token == request.token else { return }
            guard let browser, request.matches(browser) else { cancel(); return }
            if case .success(let value) = result {
                if value as? String == "waiting" { active?.finishing = false; return }
                active = nil
                if value as? String == "changed" { return }
                if value as? Bool == true {
                    browser.showNotice("Smart Replay · Previous subtitles restored")
                    return
                }
            }
            cancel()
            browser.showNotice("Couldn’t confirm the previous subtitle setting. Check Audio & Subtitles.")
        }
    }

    func interruptStart() {
        guard let request = active, request.segment == nil || request.repeating, let browser, request.matches(browser) else { return }
        browser.webView.callAsyncJavaScript(SmartReplayReadout.interrupt, arguments: request.arguments,
                                            in: nil, in: .defaultClient, completionHandler: nil)
    }

    func cancel() {
        guard let request = active else { return }
        active = nil
        // A provisional navigation can leave the old document alive briefly.
        // Only invalidate the matching in-flight token there. Never play or
        // change tracks as part of cancellation.
        guard let browser, browser.document == request.document else { return }
        browser.webView.callAsyncJavaScript(SmartReplayReadout.cancel, arguments: request.arguments,
                                            in: nil, in: .defaultClient, completionHandler: nil)
    }
}
