import Playback
import Testing
import WebKit

@Suite(.serialized)
@MainActor
struct CatalogueChromeTests {
    private let retained = ["notifications", "account", "content", "otherSearch"]
    private var all: [String] { ["links", "search", "icon", "field", "submit"] + retained }

    private func fixture(_ address: String) async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        let url = try #require(URL(string: address))
        let navigation = """
            <nav data-uia="navigation">
                <div id="links" data-uia="navigation+group+items">Home</div>
                <div id="search" data-uia="tutorial+target-search">
                    <button id="icon" data-uia="navigation+actions+search+icon" style="visibility:visible">Search</button>
                </div>
                <div id="field" data-uia="navigation+actions+search+input+container"><input></div>
                <button id="submit" data-uia="navigation+actions+search+submit">Submit</button>
                <button id="notifications">Notifications</button>
                <button id="account">Account</button>
            </nav>
            """
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
            \(navigation)
            <template>\(navigation)</template>
            <main id="content" data-uia="navigation+group+items">My List</main>
            <button id="otherSearch" data-uia="tutorial+target-search">Search this list</button>
            """, baseURL: url)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!view.isLoading && view.url == url)
        return view
    }

    private func visible(_ view: WKWebView, after script: String = "") async throws -> [String] {
        if !script.isEmpty {
            _ = try await view.evaluateJavaScript(script + "\n;true", in: nil, contentWorld: .defaultClient)
        }
        let result = try await view.evaluateJavaScript("""
            [...document.querySelectorAll('[id]')].filter(el =>
                el.offsetWidth && el.offsetHeight && getComputedStyle(el).visibility === 'visible'
            ).map(el => el.id)
            """, in: nil, contentWorld: .defaultClient)
        return try #require(result as? [String])
    }

    @Test(.timeLimit(.minutes(1)), arguments: [
        "/browse", "/browse/genre/83", "/search?q=foo", "/latest", "/games", "/title/123"
    ])
    func togglesOnlyDuplicateControls(_ route: String) async throws {
        let view = try await fixture("https://www.netflix.com" + route)
        let hide = CatalogueChrome.script(sidebarVisible: true)
        let restore = CatalogueChrome.script(sidebarVisible: false)
        #expect(try await visible(view) == all)
        #expect(try await visible(view, after: hide) == retained)
        #expect(try await visible(view, after: hide) == retained)
        // Simulate a fresh navigation bar mounted after the initial page load.
        let replace = "document.querySelector('nav').replaceWith(document.querySelector('template').content.cloneNode(true))"
        #expect(try await visible(view, after: replace) == retained)
        #expect(try await visible(view, after: restore) == all)
        #expect(try await visible(view, after: restore) == all)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [
        "https://www.netflix.com/watch/123", "https://www.netflix.com/login",
        "https://help.netflix.com/browse", "https://example.org/browse"
    ])
    func leavesOtherPagesUntouched(_ address: String) async throws {
        let view = try await fixture(address)
        #expect(try await visible(view, after: CatalogueChrome.script(sidebarVisible: true)) == all)
    }
}
