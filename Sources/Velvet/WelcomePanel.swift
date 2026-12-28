import SwiftUI

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general = "General", playback = "Playback", watching = "Watching"
    case mini = "Mini Player", interface = "Interface", advanced = "Advanced"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .playback: "play.circle"
        case .watching: "captions.bubble"
        case .mini: "pip"
        case .interface: "sidebar.left"
        case .advanced: "slider.horizontal.3"
        }
    }

    // Keep compound labels searchable as phrases, even if a different category
    // happens to contain all of their words (e.g. "Automatic playback").
    enum Label {
        static let launchUpdates = "Check for updates at launch"
        static let displayAwake = "Keep the display awake"
        static let autoplay = "Automatic playback"
        static let snap = "Snap near screen corners"
        static let hideControls = "Hide controls after"
        static let searches = "Remember recent searches"
    }

    private var labels: [String] {
        switch self {
        case .general:
            ["Appearance", "Software Update", Label.launchUpdates, "Window", "Open on launch", "Browse Netflix",
             "Home", "Resume the last title on launch", "Pause when minimized", "Menu bar controller",
             "Show or hide menu bar controller", "Show in Now Playing", "Show artwork in Now Playing", "Media keys"]
                + Appearance.allCases.map(\.rawValue) + MenuBarVisibility.allCases.map(\.rawValue)
                + MediaKeyMode.allCases.map(\.rawValue)
        case .playback:
            ["Recovery", "Retry a frozen loading percentage once", "Automatically retry stalled pages and playback",
             "Retry limit per page or title", "Skip and replay intervals", "Skip back", "Skip forward", "Smart Replay",
             "While watching", "Pause when the Mac locks", "Pause when headphones disconnect",
             Label.displayAwake, "Quit when the sleep timer ends"]
        case .watching:
            ["Spoiler protection", "Hide episode descriptions and thumbnails", "Subtitles", "Show subtitles while muted",
             "Customize subtitle appearance", "Text size", "Text color", "Background", "Audio & Subtitles",
             "Prefer original audio", "Audio", "Fallback audio", "Fallback subtitles", Label.autoplay,
             "Autoplay Up Next", "Skip intros", "Skip recaps", "Start the next episode"]
                + CaptionStyle.Size.allCases.map(\.rawValue) + CaptionStyle.Ink.allCases.map(\.rawValue)
                + CaptionStyle.Backdrop.allCases.map(\.rawValue)
        case .mini:
            ["Floating window", "Size", "Corner", Label.snap, "Mini Player behavior", "Enter Mini Player when switching apps",
             "Controls", "Window opacity", "Snap distance", "Corner inset", "Control opacity", "Enter or exit Mini Player"]
                + MiniPlayerSize.allCases.map(\.rawValue) + MiniPlayerCorner.allCases.map(\.rawValue)
                + MiniPlayerControls.allCases.map(\.rawValue)
        case .interface:
            ["Cinema Mode", "Enter full screen when playback starts", "Preferred display", "Automatic",
             "Choose automatically", "If disconnected", "Exit full screen", "Keep the pointer visible in Cinema Mode",
             "Fade through black during Cinema transitions", "Silence Velvet notices and playback overlays",
             "Show playback information on pointer movement", "Show over video", "Settings for each Cinema Mode display",
             "Time and quality", "Title, progress and quality", "Title and progress", "Progress and quality", "Progress only",
             "Display", "HDR headroom", "Playback preset", "Use Cinema Mode default", "Use window default", "Other displays",
             "Dim by", "Keep this display visible when watching on another", "Navigation", "Hide the sidebar when a title starts",
             "Show video quality in the toolbar", "Window controls", "Show estimated finish time", "Show volume and seek feedback",
             "Immersive playback", Label.hideControls, "Keyboard shortcuts", "Restore Default Shortcuts", "Show keyboard shortcuts"]
                + CinemaExit.allCases.map(\.rawValue) + CinemaFallback.allCases.map(\.rawValue)
                + CinemaSurround.allCases.map(\.rawValue) + CinemaPreset.allCases.map(\.rawValue)
                // An action can also have its own setting. Give the setting
                // the plain name and let “Private Viewing shortcut” find the key.
                + PlaybackShortcuts.Action.allCases.map { $0.name + " shortcut" }
        case .advanced:
            ["On this Mac", "Switch Profile in Netflix", "App Lock", "Require authentication to open Velvet",
             "Lock after inactivity", "Current Netflix profile", "Start in Private Viewing", "Conceal the window when inactive",
             "Save searches for this profile", "Continue Watching", "Remember local watch history", "Clear Local History",
             "Privacy", "Private Viewing", "Turn on Private Viewing when the Mac locks", Label.searches,
             "Clear Recent Searches for All Profiles", "Library & privacy", "Export Library", "Import", "Restore Backup",
             "Some local data couldn’t be read", "Retry", "Reset Damaged Data",
             "Keep a local backup before library changes", "Erase All Local Viewer Data", "Quality Monitor",
             "Show quality over the video", "Notify me when resolution drops", "Diagnostics", "Playback Information",
             "Netflix diagnostics", "Reload Netflix"]
        }
    }

    private var keywords: String {
        switch self {
        case .general: "appearance system light dark oled black update updates startup automatic launch open home resume pause minimized window menu bar now playing media keys artwork"
        case .playback: "automatic recovery retry retrying frozen loading network sleep timer quit replay skip forward backward headphones disconnect prevent sleep display pause lock"
        case .watching: "language captions audio original fallback subtitles mute styling spoiler protection descriptions thumbnails episodes queue autoplay up next skip intros recaps"
        case .mini: "corner window floating player size position controls compact expanded automatic switching snap opacity inset"
        case .interface: "cinema mode display full screen monitor dim secondary blackout exit fade cursor presets sidebar toolbar video quality clock finish volume immersive delay keyboard shortcuts"
        case .advanced: "app lock authentication private viewing profile privacy history clear searches backups restore library erase export import quality alert 4K HDR Dolby Vision monitor diagnostics recover recovery retry damaged data"
        }
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static let index = allCases.map { category in
        (category, ([category.rawValue] + category.labels).map { words($0).joined(separator: " ") })
    }

    static func matches(_ text: String) -> [Self] {
        let terms = words(text)
        guard !terms.isEmpty else { return allCases }
        let phrase = terms.joined(separator: " ")
        let exact = index.compactMap { category, labels in
            labels.contains { $0.localizedCaseInsensitiveCompare(phrase) == .orderedSame } ? category : nil
        }
        if !exact.isEmpty && terms.count > 1 { return exact }
        let aliases = allCases.filter { category in
            let index = category.rawValue + " " + category.keywords
            return terms.allSatisfy { index.localizedStandardContains($0) }
        }
        // A single word can also be a topic. Keep Playback available when
        // searching for the storage recovery button named “Retry”.
        if !exact.isEmpty || !aliases.isEmpty {
            return exact + aliases.filter { !exact.contains($0) }
        }
        return index.compactMap { category, labels in
            labels.contains { label in terms.allSatisfy { label.localizedStandardContains($0) } } ? category : nil
        }
    }
}

struct WelcomePanel: View {
    let welcome: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage("welcomed1") private var welcomed = false
    @AppStorage(WhatsNew.seenKey) private var seenRelease = ""

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.2.1"
        let build = info?["CFBundleVersion"] as? String ?? "14"
        return "Version \(version) (\(build))"
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 92, height: 92)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(welcome ? "Welcome to Velvet" : "Velvet")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                if !welcome { Text(version).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            if welcome {
                VStack(alignment: .leading, spacing: 18) {
                    tip("house", "Start at Home", "Choose a Netflix profile to see your recommendations and continue watching.", "⌘0")
                    tip("magnifyingglass", "Search your library", "Search locally first. Choose Search Netflix to send a query to Netflix.", "⌘F")
                    tip("pip", "Browse while watching", "Open Home during playback. Your video stays in the corner until you return.", "")
                }.padding(.vertical, 6)
            }
            Text("An independent macOS app. Netflix provides sign-in, the catalogue and playback. Local viewing history and saved titles stay on this Mac.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(welcome ? "Get Started" : "Done") {
                if welcome { welcomed = true; seenRelease = WhatsNew.release }
                dismiss()
            }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        }.padding(28).frame(width: 464)
    }

    private func tip(_ icon: String, _ name: String, _ detail: String, _ shortcut: String) -> some View {
        HStack(alignment: .top, spacing: 15) {
            Image(systemName: icon).font(.title2).foregroundStyle(.tint).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(name).font(.headline)
                    Spacer()
                    Text(shortcut).foregroundStyle(.secondary)
                }
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
