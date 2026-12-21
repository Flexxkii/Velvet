import Playback
import SwiftUI
import WebKit

enum LibrarySection: String, CaseIterable {
    case watching = "Continue Watching"
    case bookmarks = "Bookmarks"
    case recent = "Recently Watched"

    var icon: String {
        switch self {
        case .watching: "play.circle"
        case .bookmarks: "bookmark"
        case .recent: "clock.arrow.circlepath"
        }
    }

    var sheet: AppSheet {
        switch self {
        case .watching: .library
        case .bookmarks: .bookmarks
        case .recent: .recent
        }
    }
}

struct Library: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    @State var section: LibrarySection
    @State private var editing: SceneBookmark?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("rememberTitles") private var remember = true

    private var titles: [RecentTitle] { section == .recent ? history.titles : history.unfinished }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Library").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.bottom, 14)
            Picker("Library", selection: $section) {
                ForEach(LibrarySection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .padding(.bottom, 14)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
        .frame(width: 566, height: 414)
        .sheet(item: $editing) { scene in
            SceneEditor(history: history, scene: scene, editing: true)
        }
        .onChange(of: history.profileKey) { editing = nil }
    }

    @ViewBuilder private var content: some View {
        if !history.recognized && browser.loading {
            ProgressView("Loading Netflix…")
        } else if !history.recognized {
            placeholder("Choose your profile", "Visit Netflix Home so iNetflix can identify the current profile.")
        } else if section == .bookmarks {
            if history.bookmarks.isEmpty {
                placeholder("No bookmarks yet", "Press ⌘B while watching to save a scene on this Mac.")
            } else {
                List(history.bookmarks) { scene in
                    row(item: scene.item, scene: scene)
                }.listStyle(.plain)
            }
        } else if !remember {
            placeholder("History is off", "Turn on local watch history in Settings → Advanced.")
        } else if titles.isEmpty {
            placeholder("Nothing here yet", "Titles you play on this Mac appear here.")
        } else {
            List(titles) { item in row(item: item) }.listStyle(.plain)
        }
    }

    private func placeholder(_ title: String, _ detail: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: section.icon)
        } description: { Text(detail) }
    }

    private func row(item: RecentTitle, scene: SceneBookmark? = nil) -> some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
                if let scene { browser.open(scene: scene) } else { browser.resume(item) }
            } label: {
                HStack(spacing: 14) {
                    let artwork = item.artwork ?? history.titles.first(where: { $0.id == item.id })?.artwork
                    AsyncImage(url: RecentTitle.imageURL(artwork?.absoluteString)) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        ZStack {
                            Rectangle().fill(.quaternary)
                            Image(systemName: scene == nil ? "play.circle.fill" : "bookmark.fill")
                                .font(.title).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 92, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(scene?.name ?? item.name).font(.headline).lineLimit(1)
                        if let scene {
                            Text("\(item.point.timestamp) · \(scene.item.name)")
                                .foregroundStyle(.secondary).lineLimit(2)
                        } else {
                            ProgressView(value: item.completed == true ? item.point.duration : item.point.position,
                                         total: item.point.duration)
                                .controlSize(.small)
                            Text(item.remaining).foregroundStyle(.secondary).font(.callout)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(scene == nil ? "Open \(item.name)" : "Go to \(item.point.timestamp)")
            Menu {
                if let scene {
                    Button("Rename…", systemImage: "pencil") { editing = scene }
                    Button("Delete Bookmark", systemImage: "trash", role: .destructive) {
                        history.updateBookmark(scene, remove: true)
                    }
                } else {
                    Button("Remove from Local History", systemImage: "minus.circle", role: .destructive) {
                        history.remove(item, watching: browser.requestedPath)
                    }
                }
            } label: {
                Label("More options for \(scene?.name ?? item.name)", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.vertical, 7)
    }
}

/// Capture once as the sheet opens. Playback can continue while the viewer
/// gives this scene a name, without moving the saved time.
struct AddBookmark: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    let session: PlaybackSession
    @State private var scene: SceneBookmark?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let scene {
                SceneEditor(history: history, scene: scene, editing: false)
            } else if failed || !history.recognized {
                VStack(spacing: 14) {
                    Text("Can’t save this scene").font(.headline)
                    Text(history.recognized ? "Wait for playback to begin and try again." :
                        "Visit Netflix Home to confirm your profile before saving scenes.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }.padding(24).frame(width: 360)
            } else { ProgressView().frame(width: 360, height: 150) }
        }
        .onChange(of: history.profileKey) { dismiss() }
        .task {
            let path = browser.requestedPath
            let document = browser.document
            guard history.recognized, browser.canShowInfo, !browser.loading, let path,
                  let data = try? await browser.webView.evaluateJavaScript(
                    PlayerReadout.script(includeDiagnostics: false, includeSession: true),
                    in: nil, contentWorld: .defaultClient) as? [String: String],
                  browser.document == document, browser.requestedPath == path, !Task.isCancelled
            else { failed = true; return }
            let sample = Reading(data)
            guard sample.playingVideo || sample.state == "Paused",
                  let point = ResumePoint(path: path, position: sample.position, duration: sample.duration),
                  let name = session.title ?? sample.title ?? history.titles.first(where: { $0.id == path })?.name
            else { failed = true; return }
            scene = SceneBookmark(item: RecentTitle(name: name, point: point,
                                  artwork: RecentTitle.imageURL(data["artwork"])), name: "")
        }
    }
}

private struct SceneEditor: View {
    @ObservedObject var history: WatchHistory
    @State var scene: SceneBookmark
    let editing: Bool
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(editing ? "Rename Bookmark" : "Add Bookmark", systemImage: "bookmark.fill")
                .font(.title2.bold())
            Text("\(scene.item.point.timestamp) · \(scene.item.name)")
                .foregroundStyle(.secondary).lineLimit(2)
            TextField("Scene at \(scene.item.point.timestamp)", text: $scene.name)
                .textFieldStyle(.roundedBorder).focused($focused)
                .accessibilityLabel("Bookmark name")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let name = scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    scene.name = name.isEmpty ? "Scene at \(scene.item.point.timestamp)" : String(name.prefix(120))
                    history.updateBookmark(scene)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!history.recognized)
            }
        }.padding(22).frame(width: 422)
        .onAppear { focused = true }
    }
}
