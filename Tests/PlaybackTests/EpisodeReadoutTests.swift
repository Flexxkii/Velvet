import Playback
import Testing
import WebKit

@MainActor
struct EpisodeReadoutTests {
    private func fixture(_ route: String = "/watch/123") async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com" + route))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <video></video><button hidden aria-label="Episodes">Episodes</button>
            <div role="listbox"><div role="option">English</div></div>
            <section hidden role="listbox" aria-label="Season 1">
                <select><option>Season 1</option><option>Season 2</option></select>
                <div role="option">Morning</div>
                <div role="option" aria-selected="true">Noon<p>The sun rises high.</p></div>
                <div role="option" hidden>Preload</div>
                <div role="option">Evening</div>
                <div role="option" aria-disabled="true">Night</div>
            </section>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        _ = try await view.evaluateJavaScript("""
            const media = document.querySelector('video');
            Object.defineProperties(media, {videoWidth:{value:3840},videoHeight:{value:2160}});
            const control = document.querySelector('button'), panel = document.querySelector('section');
            document.addEventListener('keydown', e => {
                if (e.key === 'Tab') control.hidden = false;
                if (e.key === 'Escape') panel.hidden = true;
            });
            control.onclick = () => panel.hidden = !panel.hidden;
            const clicks = [];
            document.querySelectorAll('[role="option"]').forEach(el => el.onclick = () => clicks.push(el.innerText));
            document.querySelector('select').onchange = () => {
                panel.querySelector('[role="option"]').innerText = 'Dawn';
                panel.querySelector('[aria-selected]').removeAttribute('aria-selected');
            };
            true
            """, in: nil, contentWorld: .defaultClient)
        return view
    }

    private func send(_ view: WKWebView, action: String = "open", token: String = "A",
                      path: String = "/watch/123", selection: String = "", season: String = "Season 2") async throws -> String? {
        try await view.callAsyncJavaScript(action == "close" ? EpisodeReadout.close : EpisodeReadout.script,
            arguments: ["token": token, "expectedPath": path, "action": action,
                        "selection": selection, "season": season],
            in: nil, contentWorld: .defaultClient) as? String
    }

    private func menu(_ view: WKWebView, action: String = "open", season: String = "Season 2") async throws -> EpisodeReadout {
        let response = try #require(try await send(view, action: action, season: season))
        return try JSONDecoder().decode(EpisodeReadout.self, from: Data(response.utf8))
    }

    @Test(.timeLimit(.minutes(1))) func readsOnlyTheOpenedEpisodeListAndGuardsSelection() async throws {
        let view = try await fixture()
        let first = try await menu(view)
        #expect(first.seasons == ["Season 1", "Season 2"])
        #expect(first.episodes.map(\.title) == ["Morning", "Noon", "Evening", "Night"])
        #expect(first.episodes[1].current && first.episodes[1].summary == "The sun rises high.")
        #expect(first.previous && first.next && first.available)
        #expect(try await send(view, action: "play", selection: first.episodes[1].id) == nil)
        #expect(try await send(view, action: "play", selection: first.episodes[3].id) == nil)
        #expect(try await send(view, action: "previous") == "selected")
        #expect(try await send(view, action: "next") == "selected")
        let second = try await menu(view, action: "season")
        #expect(second.season == "Season 2" && !second.previous && !second.next)
        #expect(try await send(view, action: "play", selection: first.episodes[0].id) == nil)
        #expect(try await send(view, action: "play", selection: second.episodes[0].id) == "selected")
        let clicks = try await view.evaluateJavaScript("clicks", in: nil, contentWorld: .defaultClient)
        #expect(clicks as? [String] == ["Morning", "Evening", "Dawn"])
    }

    @Test(.timeLimit(.minutes(1))) func cancellationAndExplicitNetflixHandoff() async throws {
        let view = try await fixture()
        func closed() async throws -> Bool {
            try await view.evaluateJavaScript("panel.hidden", in: nil, contentWorld: .defaultClient) as? Bool == true
        }
        _ = try await menu(view)
        _ = try await send(view, action: "close", token: "B")
        #expect(try await !closed())
        _ = try await send(view, action: "close")
        #expect(try await closed())
        _ = try await menu(view)
        #expect(try await send(view, action: "netflix") == "selected")
        _ = try await send(view, action: "close")
        #expect(try await !closed())
    }

    @Test(.timeLimit(.minutes(1))) func rejectsWrongPlayerAndStaleActions() async throws {
        let browse = try await fixture("/browse")
        #expect(try await send(browse, path: "/browse") == nil)
        let view = try await fixture()
        #expect(try await send(view, path: "/watch/456") == nil)
        _ = try await menu(view)
        #expect(try await send(view, action: "next", token: "B") == nil)
        _ = try await view.evaluateJavaScript("""
            const replacement = media.cloneNode();
            Object.defineProperties(replacement, {videoWidth:{value:1920},videoHeight:{value:1080}});
            media.replaceWith(replacement);
            true
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await send(view, action: "next") == nil)
    }

    @Test(.timeLimit(.minutes(1))) func leavesUnidentifiedEpisodeSelectionToNetflix() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            panel.querySelector('[aria-selected]').removeAttribute('aria-selected');
            true
            """, in: nil, contentWorld: .defaultClient)
        let result = try await menu(view)
        #expect(result.available && !result.previous && !result.next)
        #expect(result.episodes.allSatisfy { !$0.enabled })
        #expect(try await send(view, action: "play", selection: result.episodes[0].id) == nil)
        #expect(try await send(view, action: "netflix") == "selected")
    }

    @Test(.timeLimit(.minutes(1))) func leavesAlreadyOpenMenuAlone() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            control.hidden = panel.hidden = false;
            panel.id = 'episode-list';
            control.setAttribute('aria-controls', panel.id);
            control.setAttribute('aria-expanded', 'true');
            true
            """, in: nil, contentWorld: .defaultClient)
        let result = try await menu(view)
        #expect(result.episodes.map(\.title) == ["Morning", "Noon", "Evening", "Night"])
        _ = try await send(view, action: "close")
        let hidden = try await view.evaluateJavaScript("panel.hidden", in: nil, contentWorld: .defaultClient)
        #expect(hidden as? Bool == false)
    }

    @Test(.timeLimit(.minutes(1))) func seasonHeadingIsNotAPreviousEpisode() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            panel.setAttribute('aria-label', 'Our Planet II');
            panel.innerHTML = '<div role="option">Season 2</div>' +
                '<div role="option" aria-selected="true">Chapter 1: World on the Move</div>' +
                '<div role="option">Chapter 2: Following the Sun</div>';
            true
            """, in: nil, contentWorld: .defaultClient)
        let result = try await menu(view)
        #expect(result.season == "Season 2")
        #expect(result.episodes.count == 2 && result.episodes.first?.current == true)
        #expect(!result.previous && result.next)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["button", "div"])
    func readsPlainSiblingsInOpenEpisodeList(_ tag: String) async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            control.hidden = panel.hidden = false;
            panel.setAttribute('aria-label', 'Our Planet II');
            panel.innerHTML = '<div>Season 2</div><div>' +
                '<\(tag) aria-selected="true">Chapter 1: World on the Move</\(tag)>' +
                '<\(tag)>Chapter 2: Following the Sun</\(tag)>' +
                '<\(tag)>Chapter 3: The Next Generation</\(tag)></div>';
            panel.querySelectorAll('button').forEach(button => {
                button.setAttribute('aria-label', button.innerText);
                button.innerText = '';
            });
            panel.onclick = e => clicks.push(e.target.innerText || e.target.getAttribute('aria-label'));
            true
            """, in: nil, contentWorld: .defaultClient)
        let result = try await menu(view)
        #expect(result.episodes.count == 3 && result.episodes.first?.current == true)
        #expect(!result.previous && result.next)
        #expect(try await send(view, action: "next") == "selected")
        let clicks = try await view.evaluateJavaScript("clicks", in: nil, contentWorld: .defaultClient)
        #expect(clicks as? [String] == ["Chapter 2: Following the Sun"])
    }

    @Test(.timeLimit(.minutes(1))) func waitsForSeasonRowsAfterPickerChange() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            const picker = document.querySelector('select'), update = picker.onchange;
            picker.onchange = () => setTimeout(update, 110);
            true
            """, in: nil, contentWorld: .defaultClient)
        _ = try await menu(view)
        let second = try await menu(view, action: "season")
        #expect(second.season == "Season 2" && second.episodes.first?.title == "Dawn")
    }

    @Test(.timeLimit(.minutes(1))) func rejectsSeasonLabelWithoutRefreshedRows() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("document.querySelector('select').onchange = null; true",
                                               in: nil, contentWorld: .defaultClient)
        let first = try await menu(view)
        #expect(try await send(view, action: "season") == nil)
        #expect(try await send(view, action: "play", selection: first.episodes[0].id) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func twoLevelSeasonNavigation(_ alreadyOpen: Bool) async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            control.hidden = panel.hidden = !\(alreadyOpen);
            function showEpisodes(season) {
                const title = season === 2 ? 'Our Planet II' : 'Our Planet';
                panel.setAttribute('aria-label', title);
                panel.innerHTML = '<div role="option" aria-label="Season ' + season + '">' + title + '</div>' +
                    (season === 2 ? '<div role="option" aria-selected="true">World on the Move<p>Now Playing Be it buffalo…</p></div>'
                                  : '<div role="option">One Planet</div>') +
                    '<div role="option">The Next Generation</div>';
                panel.firstElementChild.onclick = showSeasons;
                panel.lastElementChild.onclick = () => clicks.push('play');
            }
            function showSeasons() {
                clicks.push('up');
                panel.setAttribute('aria-label', 'Our Planet');
                panel.innerHTML = '<div role="option" aria-label="Season 1">Our Planet</div>' +
                    '<div role="option" aria-selected="true" aria-label="Season 2">Our Planet II</div>';
                panel.firstElementChild.onclick = () => showEpisodes(1);
                panel.lastElementChild.onclick = () => showEpisodes(2);
            }
            showEpisodes(2);
            true
            """, in: nil, contentWorld: .defaultClient)
        let second = try await menu(view)
        #expect(second.hasSeasonList && !second.choosingSeason && second.season == "Season 2")
        #expect(second.episodes.first?.summary == "Be it buffalo…")
        #expect(second.episodes.first?.current == true && !second.previous)
        let seasons = try await menu(view, action: "seasons")
        #expect(seasons.choosingSeason && seasons.seasons == ["Season 1", "Season 2"])
        #expect(seasons.season == "Season 2")
        let first = try await menu(view, action: "season", season: "Season 1")
        #expect(first.episodes.first?.title == "One Planet" && first.episodes.first?.enabled == true)
        #expect(try await send(view, action: "play", selection: second.episodes.last?.id ?? "") == nil)
        _ = try await menu(view, action: "seasons")
        let again = try await menu(view, action: "season")
        #expect(again.episodes == second.episodes)
        _ = try await send(view, action: "close")
        let clicks = try await view.evaluateJavaScript("clicks", in: nil, contentWorld: .defaultClient)
        #expect(clicks as? [String] == ["up", "up"])
        let hidden = try await view.evaluateJavaScript("panel.hidden", in: nil, contentWorld: .defaultClient)
        #expect(hidden as? Bool == !alreadyOpen)
    }
}

extension EpisodeReadoutTests {
    @Test(.timeLimit(.minutes(1))) func followsListboxFocusBeforeEnter() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            panel.hidden = control.hidden = false;
            panel.innerHTML = '<div role="option" aria-label="Season 2" id="back">Our Planet II</div>' +
                '<div role="option" id="current" aria-selected="true">Chapter 1: Summer</div>' +
                '<div role="option" id="other">Chapter 2: Winter</div>';
            panel.setAttribute('aria-activedescendant', 'current');
            panel.onkeydown = e => {
                if (e.key === 'ArrowUp') panel.setAttribute('aria-activedescendant','back');
                if (e.key === 'Enter' && panel.getAttribute('aria-activedescendant') === e.target.id) {
                    clicks.push(e.target.id);
                    panel.innerHTML = '<div role="option">Season 1</div>' +
                        '<div role="option" aria-selected="true">Season 2</div>';
                }
            };
            true
            """, in: nil, contentWorld: .defaultClient)
        let result = try await menu(view)
        #expect(result.hasSeasonList)
        let seasons = try await menu(view, action: "seasons")
        #expect(seasons.choosingSeason && seasons.seasons == ["Season 1", "Season 2"])
        let clicks = try await view.evaluateJavaScript("clicks", in: nil, contentWorld: .defaultClient)
        #expect(clicks as? [String] == ["back"])
    }
}
