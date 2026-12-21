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

    private var keywords: String {
        switch self {
        case .general: "appearance system light dark oled black update updates startup automatic launch open home resume pause minimized window menu bar now playing media keys artwork"
        case .playback: "automatic recovery retry retrying frozen loading network sleep timer quit replay skip forward backward headphones disconnect prevent sleep display pause lock"
        case .watching: "language captions audio original fallback subtitles mute styling spoiler protection descriptions thumbnails episodes queue autoplay up next skip intros recaps"
        case .mini: "corner window floating player size position controls compact expanded automatic switching snap opacity inset"
        case .interface: "cinema mode display full screen monitor dim secondary blackout exit fade cursor presets sidebar toolbar video quality clock finish volume immersive delay keyboard shortcuts"
        case .advanced: "app lock authentication private viewing profile privacy history clear searches backups restore library erase export import quality alert 4K HDR Dolby Vision monitor diagnostics"
        }
    }

    static func matches(_ text: String) -> [Self] {
        let terms = text.split(whereSeparator: \.isWhitespace)
        return allCases.filter { category in
            let index = category.rawValue + " " + category.keywords
            return terms.allSatisfy { index.localizedStandardContains(String($0)) }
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
        let version = info?["CFBundleShortVersionString"] as? String ?? WhatsNew.release
        let build = info?["CFBundleVersion"] as? String ?? "11"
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
