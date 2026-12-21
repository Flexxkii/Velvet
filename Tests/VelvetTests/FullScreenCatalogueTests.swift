import AppKit
import Playback
import Testing
import WebKit
@testable import Velvet

@MainActor
struct FullScreenCatalogueTests {
    @Test func catalogueRoutesStaySeparateFromPlayback() {
        for page in Catalogue.allCases {
            #expect(FullScreenCatalogue.Route(page.url) == .browse)
        }
        for path in ["/browse?jbv=123", "/browse/genre/456", "/search?q=Drama", "/title/789", "/latest"] {
            #expect(FullScreenCatalogue.Route(URL(string: "https://www.netflix.com" + path)) == .browse)
        }
        let watch = URL(string: "https://www.netflix.com/watch/123?trackId=99")
        #expect(FullScreenCatalogue.Route(watch) == .watch(URL(string: "https://www.netflix.com/watch/123")!))
    }

    @Test(arguments: [
        "https://www.netflix.com/ManageProfiles", "https://www.netflix.com/logout",
        "https://www.netflix.com/login", "https://www.netflix.com/watch/123/extra",
        "https://www.netflix.com/watch/abc", "https://example.com/browse",
        "https://www.netflix.com.example.com/search", "http://www.netflix.com/browse",
        "https://www.netflix.com:8080/browse", "https://help.netflix.com/browse"
    ])
    func rejectsNonCatalogueDestinations(_ address: String) {
        #expect(FullScreenCatalogue.Route(URL(string: address)) == .unavailable)
    }

    @Test func hiddenOriginalWindowDoesNotLoadAnotherPage() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let catalogue = FullScreenCatalogue()
        catalogue.startIfVisible(in: window)
        catalogue.open(.series)
        #expect(catalogue.webView == nil)
        #expect(catalogue.selection == nil)
    }

    private func catalogueFixture(_ html: String) async throws -> WKWebView {
        _ = NSApplication.shared
        let configuration = FullScreenCatalogue.configuration()
        configuration.websiteDataStore = .nonPersistent()
        #expect(!configuration.preferences.isElementFullscreenEnabled)
        #expect(configuration.mediaTypesRequiringUserActionForPlayback == .all)
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), configuration: configuration)
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'">
            \(html)
            """, baseURL: Catalogue.home.url)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == Catalogue.home.url)
        return view
    }

    @Test func previewsCannotTriggerAnImmediatePlaybackRetryLoop() async throws {
        let view = try await catalogueFixture("<video></video>")
        let result = try await view.callAsyncJavaScript("""
            const preview = document.querySelector('video');
            let attempts = 0;
            async function tryPreview() {
                try { attempts++; await preview.play(); }
                catch { if (attempts < 3) tryPreview(); }
            }
            tryPreview();
            await new Promise(resolve => setTimeout(resolve, 50));
            return preview.paused && attempts === 1;
            """, arguments: [:], in: nil, contentWorld: .page)
        #expect(result as? Bool == true)
    }

    @Test func sharedProfileControlsCannotBeActivatedInTheCatalogue() async throws {
        let view = try await catalogueFixture("""
            <button data-uia="profile-link">Switch</button>
            <header><button aria-haspopup="menu"><img alt="Profile"></button></header>
            <div class="sub-menu-item profile"><button>Switch</button></div>
            <div data-uia="profile-gate-container"><button>Choose</button></div>
            <div data-uia="profiles-gate"><button>Choose</button></div>
            <button data-uia="profile">Choose</button>
            <button id="browse">Browse</button>
            """)
        let result = try await view.evaluateJavaScript("""
            (() => {
                const events = [];
                for (const type of ['click', 'keydown']) {
                    document.addEventListener(type, event => events.push(event.target.id + ':' + type), true);
                }
                for (const button of document.querySelectorAll('button')) {
                    if (button.offsetWidth > 0) events.push(button.id + ':visible');
                    button.click();
                    button.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true}));
                }
                return events.join(',');
            })()
            """, in: nil, contentWorld: .page)
        #expect(result as? String == "browse:visible,browse:click,browse:keydown")
    }
}
