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

    @Test func hiddenOriginalWindowDefersRequestedSectionUntilVisible() async throws {
        _ = NSApplication.shared
        let window = CatalogueWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                                     styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let catalogue = FullScreenCatalogue()
        defer { catalogue.stop() }
        catalogue.startIfVisible(in: window)
        catalogue.open(.series)
        catalogue.requestBrowse(in: window)
        #expect(catalogue.webView == nil)
        #expect(catalogue.selection == nil)
        window.exposed = true
        var loads: [URL] = []
        catalogue.startIfVisible(in: window) { _, url in loads.append(url) }
        catalogue.startIfVisible(in: window) { _, url in loads.append(url) }
        let deadline = ContinuousClock.now + .seconds(3)
        while loads.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(loads == [Catalogue.series.url])
    }

    private func catalogueFixture(_ html: String, catalogue: FullScreenCatalogue? = nil,
                                  expectedURL: URL = Catalogue.home.url) async throws -> WKWebView {
        _ = NSApplication.shared
        let configuration = FullScreenCatalogue.configuration()
        configuration.websiteDataStore = .nonPersistent()
        #expect(!configuration.preferences.isElementFullscreenEnabled)
        #expect(configuration.mediaTypesRequiringUserActionForPlayback == .all)
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), configuration: configuration)
        let load: @MainActor (WKWebView, URL) -> Void = { view, url in
            // A simulated response creates a real Back/Forward entry without
            // networking. loadHTMLString leaves history.state nil after pushState.
            view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
                <meta http-equiv="Content-Security-Policy"
                      content="default-src 'none'; form-action 'none'; frame-src about:; media-src data:">
                \(html)
                """)
        }
        if let catalogue { catalogue.start(view, load: load) }
        else { load(view, Catalogue.home.url) }
        let deadline = ContinuousClock.now + .seconds(5)
        while (view.isLoading || view.url == nil) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!view.isLoading && view.url == expectedURL)
        return view
    }

    private final class CatalogueWindow: NSWindow {
        var ownsKeyboard = false
        var exposed = false
        override var isKeyWindow: Bool { ownsKeyboard }
        override var occlusionState: NSWindow.OcclusionState { exposed ? .visible : [] }
    }

    @Test func onlyExplicitBrowsingLoadsAndHiddenTimeoutRequiresFreshIntent() async throws {
        _ = NSApplication.shared
        let window = CatalogueWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                                     styleMask: [.titled], backing: .buffered, defer: false)
        let catalogue = FullScreenCatalogue()
        defer { catalogue.stop() }
        window.exposed = true
        catalogue.startIfVisible(in: window)
        #expect(catalogue.webView == nil)
        #expect(!catalogue.loading)

        let view = try await catalogueFixture("<p>Catalogue</p>", catalogue: catalogue)
        window.contentView?.addSubview(view)
        catalogue.releaseIfHidden()
        #expect(catalogue.webView === view)
        window.exposed = false
        catalogue.startIfVisible(in: window, hiddenDelay: .zero)
        window.exposed = true
        catalogue.startIfVisible(in: window)
        try await Task.sleep(for: .milliseconds(20))
        #expect(catalogue.webView === view)

        window.exposed = false
        catalogue.startIfVisible(in: window, hiddenDelay: .zero)
        let deadline = ContinuousClock.now + .seconds(2)
        while catalogue.webView != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(catalogue.webView == nil)
        #expect(view.navigationDelegate == nil)
        #expect(view.superview == nil)
        window.exposed = true
        catalogue.startIfVisible(in: window)
        #expect(catalogue.webView == nil)
    }

    @Test func pressurePreservesPendingChoiceThenRestoresOnlyLastBrowseURL() async throws {
        let catalogue = FullScreenCatalogue()
        defer { catalogue.stop() }
        let oldView = try await catalogueFixture("<p>Catalogue</p>", catalogue: catalogue)
        let search = try #require(Catalogue.search("sea+sky"))
        _ = try await oldView.evaluateJavaScript("history.pushState({}, '', '/search?q=sea%2Bsky')")
        let deadline = ContinuousClock.now + .seconds(2)
        while oldView.url != search && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(oldView.url == search)
        let watch = try #require(URL(string: "https://www.netflix.com/watch/9000012233"))
        catalogue.selection = watch
        catalogue.releaseIfHidden()
        catalogue.open(.films)
        #expect(catalogue.webView === oldView)
        #expect(catalogue.selection == watch)
        catalogue.resolve(watch, confirmed: false)
        catalogue.releaseIfHidden()
        try #require(catalogue.webView == nil)
        #expect(!catalogue.canGoBack && !catalogue.canGoForward && !catalogue.loading)

        // Simulate delayed callbacks from the released document after reopening.
        let restored = try await catalogueFixture("<p>Search</p>", catalogue: catalogue, expectedURL: search)
        catalogue.webViewWebContentProcessDidTerminate(oldView)
        catalogue.webView(oldView, didFailProvisionalNavigation: nil, withError: URLError(.timedOut))
        #expect(catalogue.failure == nil)
        #expect(catalogue.webView === restored)
        catalogue.stop()
        #expect(catalogue.webView == nil)
        #expect(restored.navigationDelegate == nil)
    }

    @Test func navigationRequiresKeyCatalogueWithoutSheetOrReplacementAlert() async throws {
        let catalogue = FullScreenCatalogue()
        let view = try await catalogueFixture("<p>Catalogue</p>", catalogue: catalogue)
        #expect(!catalogue.acceptsNavigation(hasSheet: false))
        let window = CatalogueWindow(contentRect: view.frame, styleMask: [.titled],
                                     backing: .buffered, defer: false)
        window.contentView = view
        #expect(!catalogue.acceptsNavigation(hasSheet: false))
        window.ownsKeyboard = true
        #expect(catalogue.acceptsNavigation(hasSheet: false))
        #expect(!catalogue.acceptsNavigation(hasSheet: true))
        catalogue.selection = URL(string: "https://www.netflix.com/watch/9000012234")
        #expect(!catalogue.acceptsNavigation(hasSheet: false))
        catalogue.selection = nil
        #expect(catalogue.acceptsNavigation(hasSheet: false))
        window.ownsKeyboard = false
        #expect(!catalogue.acceptsNavigation(hasSheet: false))
        window.ownsKeyboard = true
        catalogue.stop()
        #expect(!catalogue.acceptsNavigation(hasSheet: false))
    }

    @Test func keepWatchingPreservesSearchAndOnlyConfirmedReplacementNavigates() async throws {
        let catalogue = FullScreenCatalogue()
        defer { catalogue.stop() }
        let view = try await catalogueFixture(String(repeating: "<p>Results</p>", count: 100), catalogue: catalogue)
        let destination = try #require(URL(string: "https://www.netflix.com/watch/9000012233"))
        var plays: [URL] = []
        func waitForSelection() async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while catalogue.selection == nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(catalogue.selection == destination)
        }
        let retained = try await view.evaluateJavaScript("""
            (() => {
                history.pushState({row: 7}, '', '/browse/genre/4521');
                history.pushState({row: 8}, '', '/search?q=sea%2Bsky');
                scrollTo(0, 110);
                const count = history.length;
                history.pushState({}, '', '/watch/9000012233?trackId=98');
                return history.length === count && history.state?.row === 8 &&
                       location.pathname === '/search' && location.search === '?q=sea%2Bsky' && scrollY === 110;
            })()
            """, in: nil, contentWorld: .page)
        #expect(retained as? Bool == true)
        try await waitForSelection()
        catalogue.resolve(destination, confirmed: false) { plays.append($0) }
        #expect(plays.isEmpty && catalogue.selection == nil)
        let cancelled = try await view.evaluateJavaScript("""
            history.state?.row === 8 && location.pathname === '/search' &&
                location.search === '?q=sea%2Bsky' && scrollY === 110
            """, in: nil, contentWorld: .page)
        #expect(cancelled as? Bool == true)
        let back = try await view.callAsyncJavaScript("""
            return await new Promise(resolve => {
                window.addEventListener('popstate', () => resolve(location.pathname), {once:true});
                setTimeout(() => resolve('timeout'), 1500);
                history.back();
            });
            """, arguments: [:], in: nil, contentWorld: .page)
        #expect(back as? String == "/browse/genre/4521")
        #expect(catalogue.selection == nil)
        let genre = try await view.evaluateJavaScript("""
            history.replaceState({}, '', '/watch/9000012233');
            location.pathname;
            """, in: nil, contentWorld: .page)
        #expect(genre as? String == "/browse/genre/4521")
        try await waitForSelection()
        for _ in 0..<2 { catalogue.resolve(destination, confirmed: true) { plays.append($0) } }
        #expect(plays == [destination])
        #expect(catalogue.selection == nil)
    }

    @Test func suspendedCatalogueKeepsPreviewAndSubframePaused() async throws {
        let catalogue = FullScreenCatalogue()
        defer { catalogue.stop() }
        let view = try await catalogueFixture("<audio></audio><iframe></iframe>", catalogue: catalogue)
        let result = try await view.callAsyncJavaScript("""
            const audio = document.querySelector('audio');
            const child = document.querySelector('iframe').contentDocument;
            const embedded = child.body.appendChild(child.createElement('audio'));
            // A quarter second of unsigned 8-bit PCM silence, entirely local.
            const pcm = 'RIFF' + String.fromCharCode(244,7,0,0) + 'WAVEfmt ' +
                String.fromCharCode(16,0,0,0,1,0,1,0,64,31,0,0,64,31,0,0,1,0,8,0) +
                'data' + String.fromCharCode(208,7,0,0) + String.fromCharCode(128).repeat(2000);
            let playing = 0, rejected = 0;
            for (const media of [audio, embedded]) {
                media.addEventListener('playing', () => playing++);
                media.autoplay = true;
                media.src = 'data:audio/wav;base64,' + btoa(pcm);
                media.play().catch(() => rejected++);
            }
            await new Promise(resolve => setTimeout(resolve, 120));
            return playing === 0 && rejected === 0 && [audio, embedded].every(m => m.paused && m.currentTime === 0);
            """, arguments: [:], in: nil, contentWorld: .page)
        #expect(result as? Bool == true)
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
