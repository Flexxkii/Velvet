import Foundation
import Playback
import Testing
@testable import Velvet

@MainActor
struct AuditFullscreenTests {
    @Test func replacementKeepsOnlyCanonicalWatchDestination() throws {
        let root = "https://www.netflix.com"
        let syntheticID = "9012345678901234"
        let target = try #require(URL(string: root + "/watch/" + syntheticID))
        let attributed = try #require(URL(string: target.absoluteString + "?t=30&trackId=9988#synthetic"))
        #expect(FullScreenCatalogue.Route(attributed) == .watch(target))
        #expect(FullScreenCatalogue.Route(URL(string: root + "/browse?jbv=" + syntheticID)) == .browse)
        #expect(FullScreenCatalogue.Route(URL(string: root + "/title/" + syntheticID)) == .browse)
        #expect(FullScreenCatalogue.Route(URL(string: target.absoluteString + "0")) == .unavailable)
        #expect(FullScreenCatalogue.Route(nil) == .unavailable)
    }

    @Test func stopDropsUnconfirmedReplacementAndDoesNotStartHiddenCatalogue() throws {
        let catalogue = FullScreenCatalogue()
        catalogue.selection = URL(string: "https://www.netflix.com/watch/9000012233")
        catalogue.stop()
        catalogue.startIfVisible(in: nil)
        catalogue.open(.films)
        catalogue.reload()
        #expect(catalogue.selection == nil)
        #expect(catalogue.webView == nil)
    }

    @Test func cancellationSurvivesOrdinaryDepartureWhileEntering() {
        var mode = PlaybackFullScreen.cancelledEntry
        let transitions = [mode.leave(exit: .leavingPlayer), mode.entered(), mode.entered()]
        #expect(transitions == [false, true, false])
        #expect(mode == .ready)
    }

    @Test func manualDepartureRespectsExplicitCancellationExactlyOnce() {
        var mode = PlaybackFullScreen.cancelledEntry
        let transitions = [mode.leave(exit: .manual), mode.entered(), mode.entered()]
        #expect(transitions == [false, true, false])
        #expect(mode == .ready)

        var retained = PlaybackFullScreen.entering
        let ordinary = [retained.leave(exit: .manual), retained.entered(), retained.entered()]
        #expect(ordinary == [false, false, false])
        #expect(retained == .ready)
    }
}
