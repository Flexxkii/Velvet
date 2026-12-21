import Playback
import SwiftUI
import WebKit

struct LanguageChoice: Equatable {
    static func audioKey(_ profile: String) -> String { "audioLanguage.\(profile)" }
    static func subtitleKey(_ profile: String) -> String { "subtitleLanguage.\(profile)" }

    let audio: String
    let subtitles: String

    init(profileKey: String?, defaults: UserDefaults = .standard) {
        func read(_ key: (String) -> String) -> String {
            guard let profileKey, !profileKey.isEmpty,
                  let value = defaults.string(forKey: key(profileKey)), value.count <= 120 else { return "" }
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        audio = read(Self.audioKey)
        subtitles = read(Self.subtitleKey)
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
                Text("Enter names as shown in Netflix, such as English or Dutch. Leave a field blank to keep Netflix’s choice. Preferences apply when this profile starts a title with matching options.")
            }
        }
    }

    private struct Fields: View {
        @AppStorage private var audio: String
        @AppStorage private var subtitles: String

        init(profile: String) {
            _audio = AppStorage(wrappedValue: "", LanguageChoice.audioKey(profile))
            _subtitles = AppStorage(wrappedValue: "", LanguageChoice.subtitleKey(profile))
        }

        var body: some View {
            TextField("Audio", text: $audio, prompt: Text("Netflix default"))
            TextField("Subtitles", text: $subtitles, prompt: Text("Netflix default"))
        }
    }
}

@MainActor
final class LanguageController {
    private var handledPath: String?
    private var request = 0
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func reset() {
        handledPath = nil
        request += 1
    }

    // Called by the playback sampler. Even a failed match is final for this
    // viewing so a subsequent manual change always wins.
    func firstChoice(path: String, profileKey: String?) -> LanguageChoice? {
        guard handledPath != path, let profileKey, !profileKey.isEmpty else { return nil }
        handledPath = path
        let choice = LanguageChoice(profileKey: profileKey, defaults: defaults)
        return choice.audio.isEmpty && choice.subtitles.isEmpty ? nil : choice
    }

    func restoreIfNeeded(browser: Browser, profileKey: String?) {
        guard let path = activePath(browser),
              let choice = firstChoice(path: path, profileKey: profileKey) else { return }
        perform("restore", browser: browser, path: path, audio: choice.audio, subtitles: choice.subtitles)
    }

    func showMenu(browser: Browser) {
        guard let path = activePath(browser) else { return }
        perform("menu", browser: browser, path: path)
    }

    func toggleSubtitles(browser: Browser, profileKey: String?) {
        guard let path = activePath(browser) else { return }
        let choice = LanguageChoice(profileKey: profileKey, defaults: defaults)
        perform("toggle", browser: browser, path: path, subtitles: choice.subtitles)
    }

    private func activePath(_ browser: Browser) -> String? {
        guard browser.isPlayer, browser.failure == nil, !browser.loading, browser.sheet == nil,
              let url = browser.url, browser.webView.url == url else { return nil }
        return url.path
    }

    private func perform(_ action: String, browser: Browser, path: String, audio: String = "", subtitles: String = "") {
        handledPath = path
        request += 1
        let document = browser.document
        browser.webView.callAsyncJavaScript(LanguageReadout.command, arguments: [
            "action": action, "expectedPath": path, "audio": audio, "subtitles": subtitles
        ], in: nil, in: .defaultClient) { [weak self, weak browser, request] result in
            guard action != "restore", self?.request == request, let browser,
                  browser.document == document, browser.url?.path == path else { return }
            if case .success(let value) = result, value as? Bool == true { return }
            browser.showNotice(action == "menu" ? "Move the pointer over the video and open Audio & Subtitles." :
                "Couldn’t switch subtitles. Choose a track in Netflix’s Audio & Subtitles menu.")
        }
    }
}
