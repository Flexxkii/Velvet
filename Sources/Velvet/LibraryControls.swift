import Playback
import SwiftUI
import UniformTypeIdentifiers

struct CollectionEditor: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    var collection: TitleCollection?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        history.personal.collections.contains { $0.id != collection?.id && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(collection == nil ? "New Collection" : "Rename Collection").font(.title2.bold())
            TextField("Collection name", text: $name)
            if duplicate { Text("That name is already in use.").foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(collection == nil ? "Create" : "Save") {
                    let group = collection ?? TitleCollection(name: trimmed)
                    history.edit {
                        if let index = $0.collections.firstIndex(where: { $0.id == group.id }) {
                            $0.collections[index].name = trimmed
                        } else { $0.collections.append(group) }
                    }
                    dismiss()
                    browser.showLibrary(.collection(group.id))
                }.keyboardShortcut(.defaultAction)
                .disabled(trimmed.isEmpty || duplicate || trimmed.count > 80 || !history.recognized)
            }
        }.padding(22).frame(width: 380)
        .onAppear { name = collection?.name ?? "" }
        .onChange(of: history.profileKey) { dismiss() }
    }
}

struct QueueLink: View {
    @ObservedObject var history: WatchHistory
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var name = ""

    private var item: SavedTitle? {
        guard let url = NetflixURL.sharedLink(link), NetflixURL.isPlayer(url) else { return nil }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty, let known = history.titles.first(where: { $0.id == url.path }) { return SavedTitle(known) }
        return SavedTitle(path: url.path, name: title.isEmpty ? "Netflix · \(url.lastPathComponent)" : String(title.prefix(180)))
    }
    private var duplicate: Bool { history.personal.queue.contains { $0.id == item?.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add to Up Next").font(.title2.bold())
            TextField("https://www.netflix.com/watch/…", text: $link)
            TextField("Title (optional)", text: $name)
            Text(duplicate ? "This title is already in Up Next." : "Paste the watch link for a film or a specific episode.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    if let item, !duplicate { history.toggle(item, in: .queue) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(item == nil || duplicate || !history.recognized)
            }
        }.padding(22).frame(width: 430)
        .onChange(of: history.profileKey) { dismiss() }
    }
}

private struct StorageRecovery: View {
    @ObservedObject var history: WatchHistory
    let browser: Browser
    let issue: ViewerStorageIssue
    @State private var confirmReset = false
    @State private var retried = false

    private var resetMessage: String {
        let scope = issue.affectsAllProfiles
            ? "An unreadable file will be reset for all profiles on this Mac. Individual damaged records will be reset only for this profile."
            : "Only damaged records for this profile will be reset."
        let privacy = issue.damage.contains { $0.store == .privacy }
            ? " Privacy settings will return to defaults, including saving recent searches. Review them before continuing." : ""
        let retention = issue.affectsAllProfiles
            ? " Whole-file recovery copies stay on this Mac until you clear that data for all profiles or sign out."
            : " Velvet keeps a local recovery copy until you clear that data or sign out."
        return scope + retention + privacy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Some local data couldn’t be read", systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text(issue.stores.formatted(.list(type: .and)))
            Text(retried ? "The data is still unreadable. Private Viewing remains on." :
                 "Private Viewing is on and your library is hidden until this is resolved.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Retry") {
                    guard !browser.accessLocked, history.storageIssue == issue else { return }
                    retried = true
                    history.retryStorage()
                }
                Button("Reset Damaged Data…", role: .destructive) { confirmReset = true }
                    .confirmationDialog("Reset damaged local data?", isPresented: $confirmReset, presenting: issue) { original in
                        Button("Reset Damaged Data", role: .destructive) {
                            guard !browser.accessLocked, history.storageIssue == original else { return }
                            browser.resetBrowsing()
                            history.recoverStorage(original)
                        }
                    } message: { _ in Text(resetMessage) }
            }
        }
        .onChange(of: issue) { confirmReset = false }
    }
}

struct LibraryDataControls: View {
    let browser: Browser
    @ObservedObject var history: WatchHistory
    @AppStorage("libraryBackups") private var backups = false
    @State private var message: String?
    @State private var pending: (archive: LibraryArchive, key: String)?
    @State private var operation: Task<Void, Never>?
    @State private var confirm = false
    @State private var confirmClear = false
    @State private var confirmRestore = false
    @State private var confirmDisableBackups = false

    var body: some View {
        Section {
            if let issue = history.storageIssue {
                StorageRecovery(history: history, browser: browser, issue: issue)
                    .id(issue.profile)
            }
            HStack {
                Button("Export Library…") { choose(export: true) }
                Button("Import…") { choose(export: false) }
                Spacer()
                Button("Restore Backup…") { confirmRestore = true }
                    .disabled(!backups || !history.hasBackup)
                    .confirmationDialog("Restore the previous copy of this library?", isPresented: $confirmRestore,
                                        presenting: history.profileKey) { key in
                        Button("Restore", role: .destructive) {
                            perform("Restored this profile’s previous library.", for: key) { allowed in
                                try await history.restoreBackup(for: key, allowed: allowed)
                            }
                        }
                    } message: { _ in
                        Text("This replaces the active profile’s library. The current version becomes its next backup.")
                    }
            }.disabled(!history.recognized || operation != nil)
            Toggle("Keep a local backup before library changes", isOn: Binding(
                get: { backups },
                set: { enabled in
                    if enabled { backups = true; history.snapshot() }
                    else { confirmDisableBackups = true }
                }
            ))
            .disabled(operation != nil)
            .confirmationDialog("Turn off backups for all profiles?", isPresented: $confirmDisableBackups) {
                Button("Turn Off and Delete Backups", role: .destructive) {
                    guard !browser.accessLocked else { return }
                    backups = false
                    history.clearBackups()
                }
            } message: {
                Text("This deletes previous library copies for every profile on this Mac. Current libraries and exported files stay unchanged.")
            }
            Button("Erase All Local Viewer Data…", role: .destructive) { confirmClear = true }
                .confirmationDialog("Clear viewer data for all profiles on this Mac?", isPresented: $confirmClear) {
                    Button("Erase Viewer Data", role: .destructive) {
                        guard !browser.accessLocked else { return }
                        browser.resetBrowsing()
                        history.eraseViewerData(whileWatching: browser.requestedPath)
                    }
                } message: { Text("This clears local history, bookmarks, queues, collections, favourites, profile settings, language choices, backups and recovery copies. Exported files and your Netflix account stay unchanged.") }
            if let message { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
        } header: { Text("Library & privacy") } footer: {
            Text("Export saves this profile’s titles, bookmarks and notes in a readable JSON file. Import keeps local edits and up to 20 recent titles. One previous copy per profile stays on this Mac when backups are on. Disabling backups or clearing history deletes those copies.")
        }
        .confirmationDialog("Merge this library into the active profile?", isPresented: $confirm, presenting: pending) { item in
            Button("Merge") {
                perform("Merged the library into this profile.", for: item.key) { allowed in
                    try await history.importArchive(item.archive, for: item.key, allowed: allowed)
                }
                pending = nil
            }
        } message: { _ in Text("Local entries take priority. Watch history is imported only when enabled.") }
        .onChange(of: history.profileKey) {
            operation?.cancel()
            message = nil
            pending = nil
            confirm = false
            confirmRestore = false
            confirmDisableBackups = false
        }
        .onDisappear { operation?.cancel() }
    }

    private func perform(_ success: String?, for key: String, work: @escaping @MainActor (() -> Bool) async throws -> Void) {
        guard operation == nil, !browser.accessLocked, history.profileKey == key else { return }
        let revision = browser.browsingRevision
        message = nil
        operation = Task {
            defer { operation = nil }
            let allowed = {
                !Task.isCancelled && !browser.accessLocked && browser.browsingRevision == revision && history.profileKey == key
            }
            do {
                try await work(allowed)
                if allowed() { message = success }
            } catch {
                if allowed() { message = error.localizedDescription }
            }
        }
    }

    private func choose(export: Bool) {
        guard !browser.accessLocked, let key = history.profileKey else { return }
        let panel: NSSavePanel = export ? NSSavePanel() : NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if export {
            panel.nameFieldStringValue = "Velvet Library.json"
            do { try history.archive.checkImportLimits() }
            catch { panel.message = "This library is too large to reimport. You can still save a readable copy." }
        }
        // The app can lock while the system file panel is open.
        guard panel.runModal() == .OK, !browser.accessLocked, history.profileKey == key, let url = panel.url else { return }
        if export {
            do {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                try history.archive.exportData().write(to: url, options: .atomic)
                message = "Exported this profile’s library."
            } catch { message = error.localizedDescription }
        } else {
            perform(nil, for: key) { allowed in
                let archive = try await LibraryArchive.read(from: url)
                guard allowed() else { return }
                pending = (archive, key)
                confirm = true
            }
        }
    }
}
