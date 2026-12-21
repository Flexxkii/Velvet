import CryptoKit
import Playback
import SwiftUI
import WebKit

/// Only a title with a separate episode label can create a series preference.
/// Use the same profile-scoped language namespace cleared on sign-out.
struct LanguageSeries: Equatable {
    let name: String
    private let key: String

    init?(title: String?, profileKey: String?) {
        guard let profileKey, !profileKey.isEmpty, let title else { return nil }
        let parts = title.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count > 1, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        name = parts[0]
        let digest = SHA256.hash(data: Data(name.lowercased().precomposedStringWithCanonicalMapping.utf8))
        key = LanguageChoice.audioKey("series.\(profileKey).\(Data(digest).base64EncodedString())")
    }

    func saved(in defaults: UserDefaults = .standard) -> [String: String]? {
        defaults.dictionary(forKey: key) as? [String: String]
    }

    func save(audio: String, subtitles: String, in defaults: UserDefaults = .standard) {
        if audio.isEmpty && subtitles.isEmpty { defaults.removeObject(forKey: key) }
        else { defaults.set(["audio": audio, "subtitles": subtitles], forKey: key) }
    }

    func replayInterval(in defaults: UserDefaults = .standard) -> Int? {
        let value = defaults.integer(forKey: key + ".replay")
        return SkipInterval.choices.contains(value) ? value : nil
    }

    func saveReplayInterval(_ seconds: Int?, in defaults: UserDefaults = .standard) {
        if let seconds, SkipInterval.choices.contains(seconds) { defaults.set(seconds, forKey: key + ".replay") }
        else { defaults.removeObject(forKey: key + ".replay") }
    }
}

struct LanguageChoice: Equatable {
    static func audioKey(_ profile: String) -> String { "audioLanguage.\(profile)" }
    static func subtitleKey(_ profile: String) -> String { "subtitleLanguage.\(profile)" }

    let audio: String
    let subtitles: String
    let original: Bool
    let fallbackAudio: String
    let fallbackSubtitles: String
    let seriesAudio: String
    let seriesSubtitles: String

    var isEmpty: Bool {
        !original && [audio, subtitles, fallbackAudio, fallbackSubtitles, seriesAudio, seriesSubtitles].allSatisfy(\.isEmpty)
    }

    var preferences: [String: Any] {
        ["original": original, "fallbackAudio": fallbackAudio, "fallbackSubtitles": fallbackSubtitles,
         "seriesAudio": seriesAudio, "seriesSubtitles": seriesSubtitles]
    }

    init(profileKey: String?, title: String? = nil, defaults: UserDefaults = .standard) {
        let profile = profileKey ?? ""
        func read(_ key: String) -> String {
            guard !profile.isEmpty, let value = defaults.string(forKey: key), value.count <= 120 else { return "" }
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        audio = read(Self.audioKey(profile))
        subtitles = read(Self.subtitleKey(profile))
        original = !profile.isEmpty && defaults.bool(forKey: Self.audioKey("original." + profile))
        fallbackAudio = read(Self.audioKey("fallback." + profile))
        fallbackSubtitles = read(Self.subtitleKey("fallback." + profile))
        let series = LanguageSeries(title: title, profileKey: profileKey)?.saved(in: defaults)
        seriesAudio = series?["audio"] ?? ""
        seriesSubtitles = series?["subtitles"] ?? ""
    }
}

struct LanguagePreferences: View {
    let profileKey: String?

    var body: some View {
        Section {
            if let profileKey, !profileKey.isEmpty {
                Fields(profile: profileKey).id(profileKey)
            } else {
                Text("Choose a profile in Netflix and visit Home to set your preferred languages.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Audio & Subtitles")
        } footer: {
            if profileKey != nil {
                Text("Use Netflix’s language names. Leave fields blank to keep Netflix’s choices. Saved series choices take priority, followed by original audio, preferred languages and fallbacks.")
            }
        }
    }

    private struct Fields: View {
        @AppStorage private var audio: String
        @AppStorage private var subtitles: String
        @AppStorage private var original: Bool
        @AppStorage private var fallbackAudio: String
        @AppStorage private var fallbackSubtitles: String

        init(profile: String) {
            _audio = AppStorage(wrappedValue: "", LanguageChoice.audioKey(profile))
            _subtitles = AppStorage(wrappedValue: "", LanguageChoice.subtitleKey(profile))
            _original = AppStorage(wrappedValue: false, LanguageChoice.audioKey("original." + profile))
            _fallbackAudio = AppStorage(wrappedValue: "", LanguageChoice.audioKey("fallback." + profile))
            _fallbackSubtitles = AppStorage(wrappedValue: "", LanguageChoice.subtitleKey("fallback." + profile))
        }

        var body: some View {
            Toggle("Prefer original audio", isOn: $original)
            TextField("Audio", text: $audio, prompt: Text("Netflix default"))
            TextField("Fallback audio", text: $fallbackAudio, prompt: Text("None"))
            TextField("Subtitles", text: $subtitles, prompt: Text("Netflix default"))
            TextField("Fallback subtitles", text: $fallbackSubtitles, prompt: Text("None"))
        }
    }
}

struct LanguageMenu {
    let audio: [String]
    let subtitles: [String]
    let currentAudio: String
    let currentSubtitles: String
    let verifiedAudio: String
    let verifiedSubtitles: String

    init?(_ result: Any?) {
        guard let values = result as? [String: Any],
              let audio = values["audio"] as? [String], let subtitles = values["subtitles"] as? [String],
              !audio.isEmpty || !subtitles.isEmpty else { return nil }
        self.audio = audio
        self.subtitles = subtitles
        let a = values["currentAudio"] as? String ?? ""
        let s = values["currentSubtitles"] as? String ?? ""
        currentAudio = audio.contains(a) ? a : ""
        currentSubtitles = subtitles.contains(s) ? s : ""
        verifiedAudio = values["verifiedAudio"] as? String == currentAudio ? currentAudio : ""
        verifiedSubtitles = values["verifiedSubtitles"] as? String == currentSubtitles ? currentSubtitles : ""
    }

    var confirmation: String? {
        var parts = [String]()
        if !verifiedAudio.isEmpty { parts.append("Audio set to \(verifiedAudio)") }
        if !verifiedSubtitles.isEmpty { parts.append("Subtitles set to \(verifiedSubtitles)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

@MainActor
final class LanguageController {
    private let captions = CaptionController()
    private var languageBusy = false
    var pickerVisible = false
    private var handledPath: String?
    private var waiting: (path: String, profile: String, deadline: ContinuousClock.Instant?)?
    private var request = 0
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func reset() {
        handledPath = nil
        waiting = nil
        languageBusy = false
        resetCaptions()
        request += 1
    }

    func resetCaptions() { captions.reset() }

    func observeCaptions(browser: Browser, profileKey: String?, title: String?, muted: Bool?,
                         blocked: Bool, replaying: Bool) {
        guard !blocked, !pickerVisible, !languageBusy else { return }
        if let deadline = waiting?.deadline, .now < deadline { return }
        captions.observe(browser: browser, profileKey: profileKey, title: title, muted: muted,
                         replaying: replaying, defaults: defaults)
    }

    // The episode label can arrive a few playback samples after a plain title.
    // Only try the profile fallback once. If it is empty, a later series label
    // can still resolve a preference without polling defaults every second.
    func firstChoice(path: String, profileKey: String?, title: String? = nil,
                     now: ContinuousClock.Instant = .now) -> LanguageChoice? {
        guard handledPath != path, let profileKey, !profileKey.isEmpty else { return nil }
        let episode = LanguageSeries(title: title, profileKey: profileKey) != nil
        if !episode {
            if waiting?.path != path || waiting?.profile != profileKey {
                waiting = (path, profileKey, now + .seconds(3))
            }
            guard let deadline = waiting?.deadline, now >= deadline else { return nil }
            waiting?.deadline = nil
        }
        let choice = LanguageChoice(profileKey: profileKey, title: title, defaults: defaults)
        if !episode && choice.isEmpty { return nil }
        handledPath = path
        waiting = nil
        return choice.isEmpty ? nil : choice
    }

    func restoreIfNeeded(browser: Browser, profileKey: String?, title: String?) {
        guard !captions.defersLanguageRestore, !pickerVisible, let path = activePath(browser),
              let choice = firstChoice(path: path, profileKey: profileKey, title: title) else { return }
        perform("restore", browser: browser, path: path, choice: choice)
    }

    func showMenu(browser: Browser) {
        guard let path = activePath(browser) else { return }
        perform("menu", browser: browser, path: path)
    }

    // A user-requested replay owns the subtitle choice for this viewing.
    // Prevent a pending automatic profile restore from racing it.
    func beginReplay(path: String, profileKey: String?, title: String?) -> LanguageChoice {
        handledPath = path
        waiting = nil
        languageBusy = false
        request += 1
        return LanguageChoice(profileKey: profileKey, title: title, defaults: defaults)
    }

    func toggleSubtitles(browser: Browser, profileKey: String?, title: String? = nil) {
        guard let path = activePath(browser) else { return }
        let choice = LanguageChoice(profileKey: profileKey, title: title, defaults: defaults)
        perform("toggle", browser: browser, path: path, choice: choice)
    }

    func tracks(browser: Browser, path: String, apply: Bool, audio: String, subtitles: String) async -> LanguageMenu? {
        guard browser.canShowInfo, !browser.loading, browser.url?.path == path,
              browser.webView.url == browser.url else { return nil }
        handledPath = path
        waiting = nil
        request += 1
        let token = request
        languageBusy = true
        defer { if token == request { languageBusy = false } }
        let document = browser.document
        let result = try? await browser.webView.callAsyncJavaScript(LanguageReadout.command, arguments: [
            "action": apply ? "apply" : "list", "expectedPath": path, "audio": audio, "subtitles": subtitles
        ], in: nil, contentWorld: .defaultClient)
        guard !Task.isCancelled, token == request, document == browser.document,
              browser.url?.path == path, browser.webView.url == browser.url else { return nil }
        return LanguageMenu(result)
    }

    private func activePath(_ browser: Browser) -> String? {
        guard browser.isPlayer, browser.failure == nil, !browser.loading, browser.sheet == nil,
              let url = browser.url, browser.webView.url == url else { return nil }
        return url.path
    }

    private func perform(_ action: String, browser: Browser, path: String, choice: LanguageChoice? = nil) {
        handledPath = path
        waiting = nil
        languageBusy = true
        request += 1
        let document = browser.document
        browser.webView.callAsyncJavaScript(LanguageReadout.command, arguments: [
            "action": action, "expectedPath": path, "audio": choice?.audio ?? "",
            "subtitles": choice?.subtitles ?? "", "preferences": choice?.preferences ?? [:]
        ], in: nil, in: .defaultClient) { [weak self, weak browser, request] result in
            guard let self, self.request == request else { return }
            languageBusy = false
            guard let browser, browser.document == document, browser.url?.path == path else { return }
            if case .success(let value) = result {
                if action == "menu", value as? Bool == true { return }
                if let message = LanguageMenu(value)?.confirmation {
                    browser.showNotice(message)
                    return
                }
            }
            if action == "restore" { return }
            browser.showNotice(action == "menu" ? "Move the pointer over the video and open Audio & Subtitles." :
                "Couldn’t confirm subtitles. Check Netflix’s Audio & Subtitles menu.")
        }
    }
}
