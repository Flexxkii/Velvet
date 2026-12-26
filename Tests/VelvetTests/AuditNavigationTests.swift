import Foundation
import Playback
import Testing
@testable import Velvet

@MainActor
struct AuditNavigationTests {
    @Test func validWatchRoutesRoundTripThroughEveryConsumer() throws {
        for id in ["7", "0007", "1234567890123456"] {
            let input = " https://NETFLIX.COM:443/nl-en/watch/\(id)?trackId=31#t=18 "
            let clean = try #require(NetflixURL.sharedLink(input))
            #expect(clean.absoluteString == "https://www.netflix.com/watch/\(id)")
            #expect(NetflixURL.sharedLink(clean.absoluteString) == clean)
            #expect(NetflixURL.isPlayer(clean))
            #expect(LoadMonitor.Route(url: clean, document: 1) == .player)
            #expect(FullScreenCatalogue.Route(clean) == .watch(clean))
            #expect(SavedTitle(path: clean.path, name: "Synthetic").valid)
            #expect(ResumePoint(path: clean.path, position: 2, duration: 60) != nil)
        }
    }

    @Test(arguments: ["+7", "12345678901234567", "18446744073709551615", "18446744073709551616",
                      "7x", "-7", "٧", "", "/7", "7/extra", "7%2F", "%37"])
    func invalidWatchIDsAreConsistentlyRejected(_ id: String) throws {
        let url = try #require(URL(string: "https://www.netflix.com/watch/\(id)"))
        #expect(NetflixURL.sharedLink(url.absoluteString) == nil)
        #expect(FullScreenCatalogue.Route(url) == .unavailable)
        let path = "/watch/\(id)"
        #expect(!SavedTitle(path: path, name: "Synthetic").valid)
        #expect(ResumePoint(path: path, position: 2, duration: 60) == nil)
        #expect(!NetflixURL.isPlayer(url))
        #expect(LoadMonitor.Route(url: url, document: 1) != .player)
    }

    @Test func listingLinksNeverBecomeWatchRequests() throws {
        for path in ["/fr/title/73?trackId=8", "/browse?jbv=73&autoplay=true", "/title/73#watch/81"] {
            let url = try #require(NetflixURL.sharedLink("https://netflix.com" + path))
            #expect(url.absoluteString == "https://www.netflix.com/title/73")
            #expect(!NetflixURL.isPlayer(url))
            #expect(FullScreenCatalogue.Route(url) == .browse)
            #expect(LoadMonitor.Route(url: url, document: 1) == .catalogue)
        }
    }

    @Test func searchAndCatalogueStayDistinctAcrossHistoryURLs() throws {
        let term = "λ + 雨 🍿 %2B &q=9#?"
        let search = try #require(Catalogue.search(term))
        let decorated = try #require(URL(string: search.absoluteString + "&jbv=53"))
        #expect(Catalogue.query(in: decorated) == term)
        #expect(Catalogue(url: decorated) == nil)
        #expect(FullScreenCatalogue.Route(decorated) == .browse)
        for page in Catalogue.allCases {
            let url = page.url.appending(queryItems: [URLQueryItem(name: "q", value: term)])
            #expect(Catalogue(url: url) == page)
            #expect(Catalogue.query(in: url) == nil)
            #expect(LoadMonitor.Route(url: url, document: 1) == .catalogue)
        }
    }
}
