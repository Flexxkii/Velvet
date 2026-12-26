import Playback
import Testing
import WebKit

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct EpisodeControlsTests {
    private func run(_ rows: String, _ body: String) async throws -> [Int] {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com/watch/989807110"))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <video></video><button aria-label="Episodes" aria-controls="listing">Episodes</button>
            <section id="listing" role="listbox" aria-label="Season 1">\(rows)</section>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(8)
        while view.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!view.isLoading && view.url == base)
        let result = try await view.callAsyncJavaScript("""
            Object.defineProperties(document.querySelector('video'), {videoWidth:{value:1920},videoHeight:{value:1080}});
            const panel = document.querySelector('section');
            const clicks = [];
            document.addEventListener('click', event => { event.preventDefault(); clicks.push(event.target.id); }, true);
            const send = async (action, selection = '', season = 'Season 2') => {
                \(EpisodeReadout.script)
            };
            \(body)
            """, arguments: ["token":"episode-controls", "expectedPath":base.path, "strictCurrent":true],
            in: nil, contentWorld: .defaultClient)
        return try #require(result as? [Int])
    }

    @Test(arguments: [true, false])
    func nestedButtonsUseOnlyTheEpisodeAction(trailerFirst: Bool) async throws {
        let trailer = "<button id='trailer'>Play Trailer</button>"
        let episode = "<button id='episode'>Play Episode</button>"
        let observed = try await run("""
            <div role="option" aria-selected="true">Morning</div>
            <div role="option"><span data-uia="episode-title">Sunset</span>
                \(trailerFirst ? trailer + episode : episode + trailer)
            </div>
            <div role="option">Evening<button>Play Trailer</button></div>
            <div role="option">Night<button>Play</button><button>Resume</button></div>
            <div role="option">Late<span aria-disabled="true"><button>Play Episode</button></span></div>
            <div role="option" aria-label="Play Trailer">Twilight</div>
            """, """
            const menu = JSON.parse(await send('open'));
            const selected = await send('play', menu.episodes[1].id);
            for (const row of menu.episodes.slice(2)) await send('play', row.id);
            return [...menu.episodes.slice(1).map(row => Number(row.enabled)),
                    Number(selected === 'selected'), Number(clicks.join() === 'episode')];
            """)
        #expect(observed == [1,0,0,0,0,1,1])
    }

    @Test func aReassignedButtonCannotFinishTheGesture() async throws {
        let observed = try await run("""
            <div role="option" aria-selected="true">Morning</div>
            <div role="option"><span data-uia="episode-title">Sunset</span>
                <button id="real">Play Episode</button><button id="trailer">Play Trailer</button>
            </div>
            """, """
            const menu = JSON.parse(await send('open'));
            const real = document.getElementById('real');
            real.onmousedown = () => {
                real.textContent = 'Play Trailer';
                document.getElementById('trailer').textContent = 'Play Episode';
            };
            const selected = await send('play', menu.episodes[1].id);
            return [Number(real.textContent === 'Play Trailer'), Number(!selected), clicks.length];
            """)
        #expect(observed == [1,1,0])
    }

    @Test func changingOnlyTheFirstRowDoesNotConfirmTheSeason() async throws {
        let observed = try await run("""
            <select><option>Season 1</option><option>Season 2</option></select>
            <div role="option">Morning</div>
            <div role="option" aria-selected="true">Noon</div>
            <div role="option">Evening</div>
            <div role="option" aria-disabled="true">Night</div>
            """, """
            panel.querySelector('select').onchange = () => {
                panel.querySelector('[role=option]').innerText = 'Dawn';
                panel.querySelector('[aria-selected]').removeAttribute('aria-selected');
            };
            const first = JSON.parse(await send('open'));
            const second = await send('season');
            const stale = await send('play', first.episodes[2].id);
            return [Number(!second), Number(!stale), clicks.length];
            """)
        #expect(observed == [1,1,0])
    }

    @Test func sharedTitlesRequireEveryWatchPathToRefresh() async throws {
        let observed = try await run("""
            <select><option>Season 1</option><option>Season 2</option></select>
            <div role="option"><a href="/watch/989807110">Pilot</a></div>
            <div role="option"><a href="/watch/989807111">Finale</a></div>
            """, """
            const links = panel.querySelectorAll('a');
            panel.querySelector('select').onchange = () => {
                links[0].href = '/watch/989807120';
                links[1].textContent = 'New Finale';
                setTimeout(() => { links[1].href = '/watch/989807121'; links[1].textContent = 'Finale'; }, 200);
            };
            await send('open');
            const result = JSON.parse(await send('season'));
            return result.episodes.map(row => Number(row.watchPath.split('/').pop()));
            """)
        #expect(observed == [989807120,989807121])
    }
}
