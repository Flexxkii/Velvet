import SwiftUI

/// Resizes the existing WebKit surface in place. The library never creates
/// a second player, a frame snapshot, or an alternate video presentation.
struct LibraryPlayer: ViewModifier {
    @ObservedObject var browser: Browser
    let playing: Bool
    let title: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var docked: Bool { browser.embeddedPlayer }
    private var width: CGFloat { browser.dockCollapsed ? 176 : 320 }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
                .allowsHitTesting(browser.library == nil)
                .accessibilityHidden(browser.library != nil)
                .frame(width: docked ? width : nil, height: docked ? width * 9 / 16 : nil)
                .overlay {
                    if docked {
                        Button(action: browser.closeLibrary) { Color.clear.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Return to player")
                    }
                }
            if docked {
                HStack(spacing: 12) {
                    Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
                        browser.transport(.toggle)
                    }
                    if !browser.dockCollapsed {
                        Text(title ?? "Now Playing").lineLimit(1).font(.callout.weight(.medium))
                    }
                    Spacer(minLength: 0)
                    Button(browser.dockCollapsed ? "Expand video" : "Collapse video",
                           systemImage: browser.dockCollapsed ? "chevron.up" : "chevron.down") {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { browser.dockCollapsed.toggle() }
                    }
                    Button("Return to player", systemImage: "arrow.up.left.and.arrow.down.right", action: browser.closeLibrary)
                        .help("Return to player (⌘[)")
                }
                .buttonStyle(.borderless).labelStyle(.iconOnly)
                .padding(.horizontal, 14).frame(width: width, height: 38)
                .background(.regularMaterial)
            }
        }
        .background(.black)
        .overlay {
            if docked { Rectangle().strokeBorder(.white.opacity(0.23), lineWidth: 1) }
        }
        .shadow(color: .black.opacity(docked ? 0.4 : 0), radius: docked ? 14 : 0, y: 4)
        .padding(docked ? 16 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .opacity(browser.library == nil || docked ? 1 : 0)
    }
}
