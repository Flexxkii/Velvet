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

    private func follow(_ view: WKWebView, source: String = Catalogue.home.url.absoluteString,
                        destination: String = Catalogue.popular.url.absoluteString) async throws -> Bool {
        let value = try await view.callAsyncJavaScript(CatalogueChrome.followLink,
            arguments: ["source": source, "destination": destination], in: nil, contentWorld: .defaultClient)
        return try #require(value as? Bool)
    }

    private func catalogueWithPreview() async throws -> WKWebView {
        let view = try await fixture(Catalogue.home.url.absoluteString)
        _ = try await view.evaluateJavaScript("""
            window.initialLength = history.length;
            window.pushes = 0;
            const push = history.pushState.bind(history);
            history.pushState = (...args) => { ++window.pushes; return push(...args); };
            document.getElementById('links').innerHTML = '<a href="/latest">New</a>';
            document.querySelector('main').innerHTML = '<div class="billboard"><video></video><a href="/title/10">Details</a></div>';
            Object.defineProperties(document.querySelector('video'), {
                videoWidth: {value: 1920}, videoHeight: {value: 1080},
                paused: {value: false}, readyState: {value: 3}
            });
            true
            """, in: nil, contentWorld: .defaultClient)
        return view
    }

    private func openPlayer(_ view: WKWebView, source: String = Catalogue.home.url.absoluteString,
                            destination: String = "https://www.netflix.com/watch/42") async throws -> String {
        let value = try await view.callAsyncJavaScript(CatalogueChrome.openPlayer,
            arguments: ["source": source, "destination": destination], in: nil, contentWorld: .defaultClient)
        return try #require(value as? String)
    }

    @Test(.timeLimit(.minutes(1)))
    func playerHandoffAddsOneHistoryEntry() async throws {
        let view = try await catalogueWithPreview()
        _ = try await view.evaluateJavaScript("""
            window.addEventListener('popstate', () => {
                if (location.pathname === '/watch/42')
                    document.querySelector('main').innerHTML = '<div class="watch-video"><video></video></div>';
            });
            """, in: nil, contentWorld: .page)
        #expect(try await openPlayer(view) == "player")
        let moved = try await view.evaluateJavaScript("""
            location.href === 'https://www.netflix.com/watch/42' && window.pushes === 1
            """, in: nil, contentWorld: .defaultClient)
        #expect(moved as? Bool == true)

        // A history change alone cannot prove that Netflix left the player.
        _ = try await view.evaluateJavaScript("""
            history.replaceState(null, '', '/browse');
            window.dispatchEvent(new PopStateEvent('popstate'));
            """, in: nil, contentWorld: .defaultClient)
        func needsReload() async throws -> Bool {
            let value = try await view.callAsyncJavaScript(CatalogueChrome.playerStillVisible,
                arguments: ["source": "https://www.netflix.com/watch/42", "destination": Catalogue.home.url.absoluteString],
                in: nil, contentWorld: .defaultClient)
            return try #require(value as? Bool)
        }
        #expect(try await needsReload())
        _ = try await view.evaluateJavaScript("document.querySelector('main').setAttribute('role','dialog')")
        #expect(try await !needsReload())
        _ = try await view.evaluateJavaScript("document.querySelector('main').replaceChildren(); document.querySelector('main').removeAttribute('role')")
        #expect(try await !needsReload())
    }

    @Test(.timeLimit(.minutes(1)))
    func ignoredPlayerNavigationNeverReportsTheOutgoingPreview() async throws {
        let view = try await catalogueWithPreview()
        // Even a mounted player shell is insufficient while the old video remains visible.
        _ = try await view.evaluateJavaScript("document.querySelector('main').className = 'watch-video'",
                                               in: nil, contentWorld: .defaultClient)
        #expect(try await openPlayer(view) == "reload")
        let route = try await view.evaluateJavaScript("location.pathname", in: nil, contentWorld: .defaultClient)
        #expect(route as? String == "/watch/42")
        let data = try await view.evaluateJavaScript(PlayerReadout.script(includeDiagnostics: false, includeSession: true),
                                                     in: nil, contentWorld: .defaultClient)
        let sample = try #require(data as? [String: String])
        #expect(sample.isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func anExistingPlayerShellAndLatePreviewCannotConfirmPlayback() async throws {
        let view = try await catalogueWithPreview()
        _ = try await view.evaluateJavaScript("""
            const main = document.querySelector('main');
            main.className = 'watch-video';
            main.querySelector('video').remove();
            window.addEventListener('popstate', () => main.append(document.createElement('video')));
            true
            """, in: nil, contentWorld: .page)
        #expect(try await openPlayer(view) == "reload")
    }

    @Test(.timeLimit(.minutes(1)))
    func playerHandoffHonorsNavigationAwayAndNewPrompts() async throws {
        for gated in [true, false] {
            let view = try await catalogueWithPreview()
            let action = gated ? "document.querySelector('main').setAttribute('role','dialog')" :
                "history.replaceState(null, '', '/browse')"
            _ = try await view.evaluateJavaScript("window.addEventListener('popstate', () => { \(action) });",
                                                   in: nil, contentWorld: .page)
            let result = try await openPlayer(view)
            #expect(result == (gated ? "gated" : "departed"))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func playerHandoffRejectsStaleSourcesUnsafeDestinationsAndProfileGates() async throws {
        let view = try await catalogueWithPreview()
        #expect(try await openPlayer(view, source: Catalogue.films.url.absoluteString) == "unavailable")
        for url in ["https://other.example/watch/42", "https://www.netflix.com/title/42",
                    "https://www.netflix.com/watch/42?next=1", "https://www.netflix.com/watch/abc"] {
            #expect(try await openPlayer(view, destination: url) == "unavailable")
        }
        _ = try await view.evaluateJavaScript("document.querySelector('main').className = 'profiles-gate-container'",
                                               in: nil, contentWorld: .defaultClient)
        #expect(try await openPlayer(view) == "unavailable")
        let unchanged = try await view.evaluateJavaScript("""
            location.pathname === '/browse' && history.length === window.initialLength && window.pushes === 0
            """, in: nil, contentWorld: .defaultClient)
        #expect(unchanged as? Bool == true)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func followsNetflixNavigationAndRestoresChrome(legacy: Bool) async throws {
        let view = try await fixture(Catalogue.home.url.absoluteString)
        let setup = """
            const nav = document.querySelector('nav');
            const links = document.getElementById('links');
            if (\(legacy)) {
                nav.removeAttribute('data-uia');
                nav.className = 'main-header';
                links.className = 'navigation-tab';
            }
            links.innerHTML = '<a href="/latest"><span>New</span></a>';
            document.querySelector('main').innerHTML = '<a href="/latest">Unrelated</a>';
            document.addEventListener('click', event => {
                event.preventDefault();
                if (links.contains(event.target)) history.pushState({}, '', event.target.closest('a').href);
            });
            """
        let before = try await visible(view, after: setup + CatalogueChrome.script(sidebarVisible: true))
        #expect(before.contains("links") == legacy)
        #expect(try await follow(view))
        let location = try await view.evaluateJavaScript("location.href", in: nil, contentWorld: .defaultClient)
        #expect(location as? String == Catalogue.popular.url.absoluteString)
        #expect(try await visible(view) == before)
        #expect(try await follow(view, destination: Catalogue.series.url.absoluteString) == false)
    }

    @Test(.timeLimit(.minutes(1)))
    func rejectsMissingAmbiguousOrUnavailableLinks() async throws {
        let view = try await fixture(Catalogue.home.url.absoluteString)
        let setup = """
            window.clicks = 0;
            document.addEventListener('click', event => { event.preventDefault(); window.clicks++; });
            document.querySelector('main').innerHTML = '<a href="/latest">Unrelated</a>';
            """
        let hide = CatalogueChrome.script(sidebarVisible: true)
        _ = try await visible(view, after: setup + hide)
        let link = #"<a href="/latest">New</a>"#
        for html in [
            "", link + link, "<div inert>\(link)</div>", "<div aria-disabled=true>\(link)</div>",
            "<div style='visibility:hidden'>\(link)</div>", "<div style='opacity:0'>\(link)</div>",
            "<a href='/latest' target='_blank'>New</a>", "<a href='/latest' download>New</a>",
            "<a href='/latest' disabled>New</a>", "<a href='/latest' style='pointer-events:none'>New</a>",
            "<a href='https://other.example/latest'>New</a>", "<a href='/latest?jbv=1'>New</a>"
        ] {
            _ = try await view.callAsyncJavaScript("document.getElementById('links').innerHTML = html;",
                arguments: ["html": html], in: nil, contentWorld: .defaultClient)
            #expect(try await follow(view) == false, "Unexpected click for \(html)")
            #expect(try await visible(view) == retained)
        }
        let clicks = try await view.evaluateJavaScript("window.clicks", in: nil, contentWorld: .defaultClient)
        #expect(clicks as? Int == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func requiresCurrentCatalogueAndNoBlockingPrompt() async throws {
        let view = try await fixture(Catalogue.home.url.absoluteString)
        let setup = """
            document.addEventListener('click', event => event.preventDefault());
            document.getElementById('links').innerHTML = '<a href="/latest">New</a>';
            """
        _ = try await visible(view, after: setup)
        #expect(try await follow(view, source: Catalogue.films.url.absoluteString) == false)
        for route in ["/browse", "/watch/1", "/latest?jbv=12", "/logout", "/latest#other"] {
            let url = "https://www.netflix.com" + route
            _ = try await view.callAsyncJavaScript("document.querySelector('nav a').href = url;",
                arguments: ["url": url], in: nil, contentWorld: .defaultClient)
            #expect(try await follow(view, destination: url) == false)
        }
        _ = try await visible(view, after: "document.querySelector('nav a').href = '/latest'")
        #expect(try await follow(view))
        for prompt in ["<div role=dialog>Choose</div>", "<div class=profiles-gate-container>Profiles</div>",
                       "<input type=password>"] {
            _ = try await view.callAsyncJavaScript("document.querySelector('main').innerHTML = prompt;",
                arguments: ["prompt": prompt], in: nil, contentWorld: .defaultClient)
            #expect(try await follow(view) == false)
        }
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
