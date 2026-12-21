import Foundation
import Playback
import Testing

struct CatalogueTests {
    @Test(arguments: Catalogue.allCases)
    func navigation(_ destination: Catalogue) {
        #expect(NetflixURL.allows(destination.url))
        #expect(!NetflixURL.isPlayer(destination.url))
        #expect(Catalogue(url: destination.url.appending(queryItems: [.init(name: "trackId", value: "123")])) == destination)
    }

    @Test(arguments: ["Our Planet II", "K-POP + C++", "été & 雨?#", "a%20b=q"])
    func search(_ term: String) throws {
        let url = try #require(Catalogue.search("  " + term + "\n"))
        #expect(url.host == "www.netflix.com")
        #expect(url.path == "/search")
        #expect(!url.absoluteString.contains("+"))
        #expect(Catalogue.query(in: url) == term)
        #expect(Catalogue(url: url) == nil)
    }

    @Test func ignoresOtherRoutes() {
        #expect(Catalogue.search("   ") == nil)
        #expect(Catalogue(url: URL(string: "https://other.example/browse")) == nil)
        #expect(Catalogue.query(in: URL(string: "https://www.netflix.com/login?q=private")) == nil)
        #expect(Catalogue.query(in: URL(string: "https://www.netflix.com/search?q=our+planet")) == "our planet")
    }
}
