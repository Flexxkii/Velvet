import SwiftUI

struct WhatsNew: View {
    // One introduction per feature release. Existing 1.0 users only have
    // the original welcome flag, and new users get a single welcome sheet.
    static let release = "1.2"
    static let seenKey = "lastIntroducedRelease"

    static func introduction(welcomed: Bool, seen: String) -> AppSheet? {
        if !welcomed { return .welcome }
        return seen == release ? nil : .whatsNew
    }

    @Environment(\.dismiss) private var dismiss
    @AppStorage(WhatsNew.seenKey) private var seen = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60)
                    .accessibilityHidden(true)
                Text("What’s New in Velvet \(Self.release)")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            feature("pause.circle", "Pause in full screen", "Fixed a problem that could leave the player blank when you paused a video.")
            feature("rectangle.on.rectangle", "Browse while you watch", "With Netflix’s player in full screen, press ⌘0 to browse in the original window. Previews stay silent.")
            feature("rectangle.stack", "Find an episode", "Press ⌘E to see the current series. If the list is read-only, choose Show in Netflix to pick an episode.")
            feature("play.rectangle", "Return to your video", "Return to Player takes you back to full screen. Exit Full Screen brings the video into this window.")
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 494)
        .onAppear { seen = Self.release }
    }

    private func feature(_ symbol: String, _ title: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint)
                .frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(description).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .combine)
    }
}
