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
            switch updates.state {
            case .idle:
                Text("Check for updates").font(.title2.bold())
            case .checking:
                Text("Checking for updates…").font(.title2.bold())
                ProgressView().controlSize(.small)
            case .failed(let failure):
                Text("Couldn’t check for updates").font(.title2.bold())
                Text(failure).foregroundStyle(.secondary)
            case .available where instructions != nil:
                Text("Download verified").font(.title2.bold())
                if let instructions { Text(instructions).foregroundStyle(.secondary) }
            case .available(let item):
                Text("Velvet \(item.version) is available").font(.title2.bold())
                Text("You have Velvet \(updates.version). The Apple silicon download is ad hoc signed and unnotarized. macOS may block it.")
                    .foregroundStyle(.secondary)
                if downloading {
                    ProgressView("Downloading and verifying…").controlSize(.small)
                } else if let downloadError {
                    Text(downloadError).foregroundStyle(.secondary)
                }
            case .current:
                Text("You’re up to date").font(.title2.bold())
                Text("Velvet \(updates.version) is installed.").foregroundStyle(.secondary)
            }
            HStack {
                Button(downloading || updates.checking ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if case .idle = updates.state {
                    Button("Check Now") { retry += 1 }.keyboardShortcut(.defaultAction)
                } else if updates.failure != nil {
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
            let opened = try await Self.saveAndOpen(data, to: url, release: item)
            instructions = (opened ? "" : "Open the selected disk image in Finder. ") +
                "Quit Velvet, then drag Velvet into Applications and choose Replace."
        } catch {
            if !Task.isCancelled { downloadError = error.localizedDescription }
        }
    }

    static func saveAndOpen(_ data: Data, to export: URL, release: UpdateFeed,
                            open: (URL) -> Bool = { NSWorkspace.shared.open($0) },
                            reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }) async throws -> Bool {
        let installer = try await stage(data, exportingTo: export, release: release)
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: installer.deletingLastPathComponent())
            throw CancellationError()
        }
        // Finder may still need the image after the sheet closes or Velvet quits.
        // Leave successful handoffs in temporary storage for macOS to reclaim.
        if open(installer) { return true }
        reveal(installer)
        return false
    }

    @concurrent private static func stage(_ data: Data, exportingTo export: URL, release: UpdateFeed) async throws -> URL {
        try Task.checkCancellation()
        // Other writers may control the chosen folder. Never read or launch its copy.
        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(component: "Velvet-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let installer = directory.appending(component: release.filename)
            try data.write(to: installer, options: .withoutOverwriting)
            try release.verify(Data(contentsOf: installer))
            try Task.checkCancellation()
            try data.write(to: export, options: .atomic)
            return installer
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }
}
