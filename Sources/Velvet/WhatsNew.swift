import SwiftUI

struct WhatsNew: View {
    // One introduction per feature release. Existing 1.0 users only have
    // the original welcome flag, and new users get a single welcome sheet.
    static let release = "1.1"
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
            feature("circle.lefthalf.filled", "Go completely black", "Choose OLED in Settings → General for true black backgrounds.")
            feature("sidebar.left", "Make the sidebar yours", "Hide items or reorder sections with Customize Sidebar. Use the magnifying glass beside Velvet for Universal Search (⌘K).")
            feature("magnifyingglass", "Search while you watch", "Press ⌘F to find and queue titles from the recommendations already on Home. Your video keeps playing in the corner.")
            feature("bookmark", "Undo a deletion", "Press ⌘Z in Bookmarks to bring back the last scene you deleted, including its notes.")
            feature("moon", "Stay up a little longer", "Add 15 minutes to a running countdown in Playback → Sleep Timer.")
            feature("arrow.down.circle", "Keep Velvet up to date", "Velvet checks for updates at launch. You can turn this off in Settings → General.")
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
