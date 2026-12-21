import Playback
import Testing
@testable import Velvet

struct SidebarSettingsTests {
    @Test func orderIgnoresUnknownAndRepeatedSectionsAndRestoresMissingOnes() {
        #expect(SidebarSection.ordered("") == [.discover, .library, .collections, .resume])
        let sections = SidebarSection.ordered("resume,library,library,unknown")
        #expect(sections == [.resume, .library, .discover, .collections])
        #expect(SidebarSection.ordered(sections.map(\.id).joined(separator: ",")) == sections)
    }

    @Test func staticDestinationsHaveDistinctKeysAndKeepGoMenuShortcuts() {
        let items = SidebarSection.allCases.flatMap(\.destinations)
        let expected = Catalogue.allCases.map(SidebarDestination.web)
            + ([LibrarySection.home, .search] + LibrarySection.allCases).map(SidebarDestination.local)
        #expect(Set(items) == Set(expected))
        #expect(Set(items.map(\.setting)).count == expected.count)
        let hidden = Set([SidebarDestination.web(.games).setting, SidebarDestination.web(.languages).setting])
        let visible = SidebarSection.ordered("library,discover").flatMap(\.destinations)
            .filter { !hidden.contains($0.setting) }
        #expect(visible.compactMap(\.shortcut) == ["⌘7", "⌘0", "⌘F", "⌘1", "⌘2", "⌘3", "⌘4"])
        #expect(SidebarDestination.web(.games).shortcut == "⌘5")
        #expect(SidebarDestination.web(.languages).shortcut == "⌘6")
    }
}
