import SwiftUI

/// Keep the same web view mounted throughout AppKit's Space animation.
/// The curtain has no input surface and never changes the window's opacity.
struct CinemaTransitionCurtain: View {
    @ObservedObject var controls: WindowControls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cinemaFade") private var enabled = false

    var body: some View {
        if enabled && !reduceMotion {
            Color.black
                .ignoresSafeArea()
                .opacity(controls.cinemaBlack ? 1 : 0)
                .animation(.easeInOut(duration: controls.cinemaBlack ? 0.14 : 0.23), value: controls.cinemaBlack)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
