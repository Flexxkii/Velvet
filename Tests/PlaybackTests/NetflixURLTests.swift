import Foundation
import Playback
import Testing

struct NetflixURLTests {
    @Test(arguments: [
        "https://netflix.com", "https://www.netflix.com:443/nl-en/login",
        "https://help.netflix.com/en/node/55764"
    ])
    func acceptsNetflix(_ address: String) throws {
        let url = try #require(URL(string: address))
        #expect(NetflixURL.allows(url))
        #expect(!NetflixURL.isPlayer(url))
    }

    @Test(arguments: [
        "http://www.netflix.com/", "https://notnetflix.com/", "https://netflix.com.example.org/",
        "https://www.netflix.com@other.example/", "https://someone@www.netflix.com/",
        "https://www.netflix.com:8443/", "file:///tmp/watch/123", "about:blank"
    ])
    func rejectsUntrustedNavigation(_ address: String) throws {
        let url = try #require(URL(string: address))
        #expect(!NetflixURL.allows(url))
        #expect(!NetflixURL.isPlayer(url))
    }

    @Test func limitsStatsToPlayback() {
        #expect(NetflixURL.isPlayer(URL(string: "https://www.netflix.com/watch/81236554?trackId=123")))
        #expect(!NetflixURL.isPlayer(nil))
        for suffix in ["/login?nextpage=/watch/123", "/watch/", "/watch/browse", "/watch/123/extra", "/browse"] {
            #expect(!NetflixURL.isPlayer(URL(string: "https://www.netflix.com" + suffix)))
        }
        #expect(!NetflixURL.isPlayer(URL(string: "https://help.netflix.com/watch/123")))
    }
}

struct SharedLinkTests {
    @Test func rebuildsTitleAndEpisodeLinks() {
        #expect(NetflixURL.sharedLink(" https://netflix.com/nl-en/title/123?tracking=foo ")?.absoluteString ==
                "https://www.netflix.com/title/123")
        #expect(NetflixURL.sharedLink("https://www.netflix.com/watch/456#t=7")?.absoluteString ==
                "https://www.netflix.com/watch/456")
        #expect(NetflixURL.sharedLink("https://www.netflix.com/browse?jbv=789")?.absoluteString ==
                "https://www.netflix.com/title/789")
    }

    @Test func rejectsOtherActionsAndOrigins() {
        for url in ["https://www.netflix.com/logout", "https://help.netflix.com/watch/123",
                    "https://www.netflix.com/watch/123/logout", "https://foo@netflix.com/watch/123",
                    "https://netflix.com/browse?jbv=123%2Fedit", "file:///watch/1",
                    "https://netflix.com.example.org/watch/123", "http://www.netflix.com/title/123"] {
            #expect(NetflixURL.sharedLink(url) == nil)
        }
    }
}
