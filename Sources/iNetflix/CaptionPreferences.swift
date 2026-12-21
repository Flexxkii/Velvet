import Playback
import SwiftUI
import WebKit

struct CaptionStyle: Equatable {
    enum Size: String, CaseIterable {
        case small = "Small", medium = "Medium", large = "Large", extraLarge = "Extra Large"

        var size: Int {
            switch self {
            case .small: 14
            case .medium: 18
            case .large: 22
            case .extraLarge: 26
            }
        }
    }

    enum Ink: String, CaseIterable {
        case white = "White", yellow = "Yellow", cyan = "Cyan"

        var color: Color {
            switch self {
            case .white: .white
            case .yellow: .yellow
            case .cyan: .cyan
            }
        }
    }

    enum Backdrop: String, CaseIterable {
        case clear = "None", translucent = "Translucent", solid = "Solid"

        var opacity: Double {
            switch self {
            case .clear: 0
            case .translucent: 0.65
            case .solid: 1
            }
        }
    }

    let size: Size
    let ink: Ink
    let backdrop: Backdrop

    init?(_ defaults: UserDefaults) {
        guard defaults.bool(forKey: "customCaptionStyle") else { return nil }
        size = defaults.string(forKey: "captionSize").flatMap(Size.init) ?? .medium
        ink = defaults.string(forKey: "captionColor").flatMap(Ink.init) ?? .white
        backdrop = defaults.string(forKey: "captionBackdrop").flatMap(Backdrop.init) ?? .translucent
    }

    // Only constants from the enums above enter the stylesheet.
    var rules: String {
        """
        font-size: clamp(\(size.size)px, \(Double(size.size) / 5)vmin, \(size.size * 5)px) !important;
        line-height: 1.18 !important;
        color: \(ink.rawValue.lowercased()) !important;
        background-color: rgba(0,0,0,\(backdrop.opacity)) !important;
        text-shadow: 0 1px 3px black, 0 0 2px black !important;
        """
    }
}

struct CaptionPreferences: View {
    @AppStorage("subtitlesWhenMuted") private var onMute = false
    @AppStorage("customCaptionStyle") private var customize = false
    @AppStorage("captionSize") private var size = CaptionStyle.Size.medium
    @AppStorage("captionColor") private var color = CaptionStyle.Ink.white
    @AppStorage("captionBackdrop") private var backdrop = CaptionStyle.Backdrop.translucent

    var body: some View {
        Section {
            Toggle("Show subtitles while muted", isOn: $onMute)
            Toggle("Customize subtitle appearance", isOn: $customize)
            if customize {
                Picker("Text size", selection: $size) {
                    ForEach(CaptionStyle.Size.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Text color", selection: $color) {
                    ForEach(CaptionStyle.Ink.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Background", selection: $backdrop) {
                    ForEach(CaptionStyle.Backdrop.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Text("The sun is rising.")
                    .font(.system(size: CGFloat(size.size), weight: .medium))
                    .foregroundStyle(color.color)
                    .shadow(color: .black, radius: 2, y: 1)
                    .padding(.horizontal, 4)
                    .background(.black.opacity(backdrop.opacity))
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background(Color(red: 0.23, green: 0.32, blue: 0.42), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Subtitle preview, \(size.rawValue), \(color.rawValue), \(backdrop.rawValue) background")
            }
        } header: {
            Text("Subtitles")
        } footer: {
            Text("Unmuting restores your previous selection unless you changed it. Appearance applies only to supported text subtitles.")
        }
    }
}

/// One automatic selection per mute. Only a verified temporary selection
/// authorizes restoration, and replay can extend its lifetime.
struct MutedCaptions {
    enum Action: String { case enable = "muteStart", restore = "muteEnd" }
    private var attempted = false
    private var temporary = false
    private var pending: Action?

    var defersLanguageRestore: Bool { pending != nil || temporary }

    mutating func next(enabled: Bool, muted: Bool?, replaying: Bool) -> Action? {
        guard pending == nil, !enabled || muted != nil else { return nil }
        if enabled && muted == true {
            guard !attempted && !temporary else { return nil }
            attempted = true
            pending = .enable
        } else {
            attempted = false
            guard temporary && !replaying else { return nil }
            pending = .restore
        }
        return pending
    }

    mutating func finish(_ result: String?) {
        guard let pending else { return }
        self.pending = nil
        if result == "busy" {
            if pending == .enable { attempted = false }
            return
        }
        temporary = pending == .enable && result == "temporary"
    }
}

@MainActor
final class CaptionController {
    private var token = UUID().uuidString
    private weak var view: WKWebView?
    private var style: CaptionStyle?
    private var updatingStyle = false
    private var mute = MutedCaptions()

    var defersLanguageRestore: Bool { mute.defersLanguageRestore }

    func reset() {
        view?.callAsyncJavaScript(CaptionReadout.clear, arguments: ["captionToken": token],
                                  in: nil, in: .defaultClient, completionHandler: nil)
        view = nil
        token = UUID().uuidString
        style = nil
        updatingStyle = false
        mute = MutedCaptions()
    }

    func observe(browser: Browser, profileKey: String?, title: String?, muted: Bool?,
                 replaying: Bool, defaults: UserDefaults) {
        guard browser.isPlayer, browser.failure == nil, !browser.loading, let url = browser.url,
              browser.webView.url == url else { return }
        let next = CaptionStyle(defaults)
        if style != next, !updatingStyle, muted != nil {
            view = browser.webView
            updatingStyle = true
            browser.webView.callAsyncJavaScript(CaptionReadout.appearance, arguments: [
                "expectedPath": url.path, "captionToken": token, "rules": next?.rules ?? ""
            ], in: nil, in: .defaultClient) { [weak self, token] result in
                guard let self, self.token == token else { return }
                updatingStyle = false
                if case .success(let value) = result, value as? Bool == true { style = next }
            }
        }

        let enabled = defaults.bool(forKey: "subtitlesWhenMuted")
        guard let action = mute.next(enabled: enabled, muted: muted, replaying: replaying) else { return }
        view = browser.webView
        let choice = LanguageChoice(profileKey: profileKey, title: title, defaults: defaults)
        let document = browser.document
        browser.webView.callAsyncJavaScript(LanguageReadout.command, arguments: [
            "action": action.rawValue, "captionToken": token, "expectedPath": url.path,
            "releaseWhileMuted": !enabled, "preferences": choice.preferences, "subtitles": choice.subtitles
        ], in: nil, in: .defaultClient) { [weak self, weak browser, token] result in
            guard let self, self.token == token, let browser, browser.document == document,
                  browser.url?.path == url.path else { return }
            if case .success(let value) = result {
                mute.finish(value as? String)
                if value as? String == "temporary" { browser.showNotice("Subtitles on while muted") }
                if value as? Bool == true { browser.showNotice("Previous subtitles restored") }
            } else {
                mute.finish(nil)
            }
        }
    }
}
