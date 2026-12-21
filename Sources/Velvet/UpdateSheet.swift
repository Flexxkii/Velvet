import SwiftUI
import UniformTypeIdentifiers

struct UpdateSheet: View {
    let updates: SoftwareUpdate
    @Environment(\.dismiss) private var dismiss
    @State private var downloading = false
    @State private var downloadError: String?
    @State private var instructions: String?
    @State private var retry = 0

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                .accessibilityHidden(true)
            if updates.checking {
                Text("Checking for updates…").font(.title2.bold())
                ProgressView().controlSize(.small)
            } else if let failure = updates.failure {
                Text("Couldn’t check for updates").font(.title2.bold())
                Text(failure).foregroundStyle(.secondary)
            } else if let instructions {
                Text("Download verified").font(.title2.bold())
                Text(instructions).foregroundStyle(.secondary)
            } else if let item = updates.available {
                Text("Velvet \(item.version) is available").font(.title2.bold())
                Text("You have Velvet \(updates.version). The Apple silicon download is ad hoc signed and unnotarized. macOS may block it.")
                    .foregroundStyle(.secondary)
                if downloading {
                    ProgressView("Downloading and verifying…").controlSize(.small)
                } else if let downloadError {
                    Text(downloadError).foregroundStyle(.secondary)
                }
            } else {
                Text("You’re up to date").font(.title2.bold())
                Text("Velvet \(updates.version) is installed.").foregroundStyle(.secondary)
            }
            HStack {
                Button(downloading || updates.checking ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if updates.failure != nil {
                    Button("Try Again") { retry += 1 }.keyboardShortcut(.defaultAction)
                } else if let item = updates.available, instructions == nil && !downloading {
                    #if arch(arm64)
                    let size = ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file)
                    Button("Download \(size)…") { downloading = true }
                        .keyboardShortcut(.defaultAction)
                    #else
                    Text("This release requires Apple silicon.")
                    #endif
                }
            }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .padding(28).frame(width: 420)
        .task(id: retry) { await updates.show() }
        .task(id: downloading) {
            guard downloading, let item = updates.available else { return }
            await download(item)
        }
        .onDisappear { updates.dismiss() }
    }

    private func download(_ item: UpdateFeed) async {
        defer { downloading = false }
        downloadError = nil
        do {
            // Only offer to save bytes that match the signed release.
            let data = try await item.download()
            try Task.checkCancellation()
            let panel = NSSavePanel()
            panel.nameFieldStringValue = item.filename
            panel.allowedContentTypes = [.diskImage]
            panel.prompt = "Save and Open"
            guard panel.runModal() == .OK, let url = panel.url, !Task.isCancelled else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            try await Self.save(data, to: url, release: item)
            try Task.checkCancellation()
            let opened = NSWorkspace.shared.open(url)
            if !opened { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            instructions = (opened ? "" : "Open the selected disk image in Finder. ") +
                "Quit Velvet, then drag Velvet into Applications and choose Replace."
        } catch {
            if !Task.isCancelled { downloadError = error.localizedDescription }
        }
    }

    private nonisolated static func save(_ data: Data, to url: URL, release: UpdateFeed) async throws {
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
        try release.verify(Data(contentsOf: url))
    }
}
