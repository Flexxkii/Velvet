import SwiftUI

enum Appearance: String, CaseIterable {
    case system = "System"
    case dark = "Dark"
    case oled = "OLED"
    case light = "Light"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark, .oled: .dark
        case .light: .light
        }
    }
}

// Keep the system's control, selection and contrast colors. Only replace
// the surfaces behind them, without rebuilding the player when themes change.
private struct VelvetBackground: ViewModifier {
    @AppStorage("appearance") private var appearance = Appearance.dark
    let transparent: Bool

    func body(content: Content) -> some View {
        let oled = appearance == .oled
        content
            .scrollContentBackground(oled ? .hidden : .automatic)
            .background {
                if oled { Color.black.ignoresSafeArea() }
                else if !transparent { Rectangle().fill(.background).ignoresSafeArea() }
            }
    }
}

extension View {
    func velvetBackground(transparent: Bool = false) -> some View {
        modifier(VelvetBackground(transparent: transparent))
    }
}
