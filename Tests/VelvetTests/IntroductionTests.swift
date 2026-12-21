import SwiftUI
import Testing
@testable import Velvet

@MainActor
struct IntroductionTests {
    @Test func introductionAppearsOncePerFeatureRelease() {
        #expect(WhatsNew.introduction(welcomed: false, seen: "") == .welcome)
        #expect(WhatsNew.introduction(welcomed: true, seen: "") == .whatsNew)
        #expect(WhatsNew.introduction(welcomed: true, seen: "1.0") == .whatsNew)
        #expect(WhatsNew.introduction(welcomed: true, seen: "1.1") == .whatsNew)
        #expect(WhatsNew.introduction(welcomed: true, seen: WhatsNew.release) == nil)
    }

    @Test func oledPreservesDarkControlsAndExistingPreferences() {
        #expect(Appearance(rawValue: "OLED")?.colorScheme == .dark)
        #expect(Appearance(rawValue: "Dark") == .dark)
        #expect(Appearance.light.colorScheme == .light)
        #expect(Appearance.system.colorScheme == nil)
        #expect(SettingsCategory.matches("OLED") == [.general])
        #expect(SettingsCategory.matches("update startup") == [.general])
    }
}
