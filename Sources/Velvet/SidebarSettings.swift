import Playback
import SwiftUI

enum SidebarDestination: Hashable {
    case web(Catalogue), local(LibrarySection)

    var name: String {
        switch self {
        case .web(let page): page.name
        case .local(let section): section.rawValue
        }
    }

    var symbol: String {
        switch self {
        case .web(let page): page.symbol
        case .local(let section): section.icon
        }
    }

    var shortcut: String? {
        switch self {
        case .web(let page): Catalogue.allCases.firstIndex(of: page).map { "⌘\($0 + 1)" }
        case .local(.home): "⌘0"
        case .local(.search): "⌘F"
        default: nil
        }
    }

    var setting: String {
        switch self {
        case .web(let page): page.rawValue
        case .local(let section): "local.\(section.rawValue)"
        }
    }
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case discover, library, collections, resume
    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    // Only fixed destinations have preferences. Collection names and IDs
    // belong to the current profile and never enter the sidebar settings.
    var destinations: [SidebarDestination] {
        switch self {
        case .discover:
            [.local(.home), .local(.search)] + Catalogue.allCases.filter { $0 != .library }.map(SidebarDestination.web)
        case .library:
            [.local(.watching), .local(.queue), .local(.favourites), .web(.library), .local(.bookmarks), .local(.recent)]
        case .collections, .resume:
            []
        }
    }

    static func ordered(_ setting: String) -> [Self] {
        var seen = Set<Self>()
        return (setting.split(separator: ",").compactMap { Self(rawValue: String($0)) } + allCases)
            .filter { seen.insert($0).inserted }
    }
}

struct SidebarSettings: View {
    @AppStorage("sidebarOrder") private var order = ""
    @AppStorage("sidebarHidden") private var hidden = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let sections = SidebarSection.ordered(order)
        VStack(alignment: .leading, spacing: 16) {
            Text("Customize Sidebar").font(.title2.bold())
            Text("Choose which sections to show. Drag or use the arrows to reorder them.")
                .foregroundStyle(.secondary)
            List {
                ForEach(sections) { section in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                        Toggle(section.name, isOn: visible(section.id))
                        Spacer()
                        Button("Move \(section.name) up", systemImage: "chevron.up") { move(section, by: -1) }
                            .disabled(section == sections.first)
                        Button("Move \(section.name) down", systemImage: "chevron.down") { move(section, by: 1) }
                            .disabled(section == sections.last)
                    }
                    .buttonStyle(.borderless).labelStyle(.iconOnly).padding(.vertical, 4)
                }
                .onMove { offsets, target in
                    var sorted = sections
                    sorted.move(fromOffsets: offsets, toOffset: target)
                    order = sorted.map(\.id).joined(separator: ",")
                }
            }.listStyle(.bordered).frame(height: 154)
            HStack(alignment: .top) {
                destinations(.discover)
                destinations(.library)
            }
            Text("Hidden destinations are still available in the Go menu and through keyboard shortcuts.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Restore Defaults") { order = ""; hidden = "" }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 472)
        .onExitCommand { dismiss() }
    }

    private func destinations(_ section: SidebarSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.name).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(section.destinations, id: \.self) { item in
                Toggle(item.name, isOn: visible(item.setting))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!visible(section.id).wrappedValue)
    }

    private func move(_ section: SidebarSection, by offset: Int) {
        var sections = SidebarSection.ordered(order)
        guard let index = sections.firstIndex(of: section), sections.indices.contains(index + offset) else { return }
        sections.swapAt(index, index + offset)
        order = sections.map(\.id).joined(separator: ",")
    }

    private func visible(_ key: String) -> Binding<Bool> {
        Binding(get: { !hidden.split(separator: ",").contains(Substring(key)) }, set: { show in
            var keys = Set(hidden.split(separator: ",").map(String.init))
            if show { keys.remove(key) } else { keys.insert(key) }
            hidden = keys.sorted().joined(separator: ",")
        })
    }
}
