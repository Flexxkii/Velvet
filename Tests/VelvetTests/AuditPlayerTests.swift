import Testing
import WebKit
@testable import Velvet
import Playback

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AuditPlayerTests {
    private func run(_ markup: String, _ body: String, ready: Int = 4) async throws -> [Int] {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com/watch/989807001"))
        web.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'nonce-audit'">
            <style nonce="audit">[role=slider] {height:28px;width:620px}</style>
            <video></video>\(markup)
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(8)
        while web.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!web.isLoading && web.url == base)
        let response = try await web.callAsyncJavaScript("""
            const v = document.querySelector('video');
            Object.defineProperties(v, {
                videoWidth:{value:1920}, videoHeight:{value:1080}, duration:{value:800},
                currentTime:{value:100,writable:true}, paused:{value:false,writable:true}, readyState:{value:\(ready)},
                buffered:{value:{length:1,start:()=>70,end:()=>115}},
                seekable:{value:{length:1,start:()=>0,end:()=>800}}
            });
            Object.defineProperty(document,'hidden',{value:false});
            const seek = async (seconds, length = 800) => {
                \(PlayerReadout.sceneSeek)
            };
            const transport = async (action, interval) => {
                \(PlayerReadout.transport)
            };
            \(body)
            """, arguments: ["expectedPath":base.path], in: nil, contentWorld: .defaultClient)
        return try #require(response as? [Int])
    }

    @Test func unbufferedJumpMustIgnoreWideVolumeSlider() async throws {
        let observed = try await run("""
            <div role="slider" aria-label="Volume" aria-valuemax="100"></div>
            <div role="slider" aria-label="Seek time"></div>
            """, """
            let volume = 0, timeline = 0;
            document.querySelector('[aria-label="Volume"]').onclick = () => volume++;
            document.querySelector('[aria-label="Seek time"]').onclick = () => timeline++;
            return [Number(await seek(370)),volume,timeline];
            """)
        #expect(observed == [1,0,1])
    }

    @Test(arguments: [
        #"<div role="slider" aria-label="Volume" aria-valuemax="100"></div>"#,
        #"<div role="slider" aria-valuemax="800"></div>"#,
        #"<div role="slider" aria-label="Seek time"></div><div role="slider" aria-label="Timeline"></div>"#
    ])
    func uncertainTimelinesReceiveNoPointerEvents(markup: String) async throws {
        let observed = try await run(markup, """
            let events = 0;
            for (const kind of ['pointermove','mousedown','mouseup','click'])
                document.addEventListener(kind, () => events++);
            return [Number(await seek(370)), events, v.currentTime];
            """)
        #expect(observed == [0,0,100])
    }

    @Test(arguments: [
        #"<section aria-disabled="true"><div role="slider" aria-label="Seek time"></div></section>"#,
        #"<div role="slider" aria-label="Timeline"></div><div role="slider" aria-label="Seek time"></div>"#
    ], [true, false])
    func replayDoesNotBypassARejectedTimeline(markup: String, buffered: Bool) async throws {
        let observed = try await run(markup + "<button data-uia='control-back10'>Back</button>", """
            let clicks = 0, plays = 0;
            v.paused = true;
            v.play = () => { plays++; v.paused = false; };
            if (!\(buffered)) v.buffered.length = 0;
            document.addEventListener('click', () => { clicks++; });
            const start = async replayToken => {
                \(SmartReplayReadout.start)
            };
            const result = await start('denied');
            return [Number(result === 'timeline'), clicks, plays, v.currentTime,
                    Number(!!v.velvetReplay), Number(!!document.velvetSceneSeek)];
            """)
        #expect(observed == [1, 0, 0, 100, 0, 0])
    }

    @Test(arguments: [true, false])
    func replayRevalidatesEachFallbackStep(superseded: Bool) async throws {
        let observed = try await run("<button data-uia='control-back10'>Back</button>", """
            let clicks = 0;
            v.buffered.start = () => 100;
            document.querySelector('button').onclick = () => {
                clicks++;
                v.currentTime -= 10;
                if (\(superseded)) seek(110);
                else document.body.insertAdjacentHTML('beforeend',
                    '<div role="slider" aria-label="Timeline" aria-disabled="true"></div>');
            };
            const start = async replayToken => {
                \(SmartReplayReadout.start)
            };
            await start('interrupted');
            return [clicks, v.currentTime, Number(!!document.velvetSceneSeek)];
            """)
        #expect(observed == [1, superseded ? 110 : 90, 0])
    }

    @Test(arguments: [2, 4])
    func bufferingDoesNotBypassDisabledTransportGroup(ready: Int) async throws {
        let observed = try await run("""
            <div aria-disabled="true"><button data-uia="control-forward10">Forward</button></div>
            """, """
            let clicks = 0;
            document.querySelector('button').onclick = () => clicks++;
            return [Number(await transport('forward',10)), Number(await transport('forward',5)), clicks, v.currentTime];
            """, ready: ready)
        #expect(observed == [0,0,0,100])
    }

    @Test func dialogBlocksVolumeAndBothSeekPaths() async throws {
        let observed = try await run("<div role='dialog'>Confirm</div>", """
            v.volume = 0.6;
            v.muted = false;
            const results = [];
            for (const action of ['mute','volumeDown','forward'])
                results.push(Number(await transport(action,10)));
            return [...results, Number(await seek(107)), Number(v.muted), Math.round(v.volume*100), v.currentTime];
            """)
        #expect(observed == [0,0,0,0,0,60,100])
    }

    @Test(arguments: ["bar.parentElement.inert = true", "v.remove()", "bar.remove()",
                      "history.replaceState(null, '', '/watch/989807002')"])
    func changedContextStopsPointerSequence(mutation: String) async throws {
        let observed = try await run("<section><div role='slider' aria-label='Seek time'></div></section>", """
            let down = 0, later = 0;
            const bar = document.querySelector('[role=slider]');
            bar.addEventListener('pointerdown', () => { down++; \(mutation); });
            for (const kind of ['mousedown','mouseup','click']) bar.addEventListener(kind, () => later++);
            return [Number(await seek(370)), down, later];
            """)
        #expect(observed == [0,1,0])
    }

    @Test func newSkipInterruptsTimelineGestureBeforeClick() async throws {
        let observed = try await run("<div role='slider' aria-label='Seek time'></div>", """
            let clicks = 0, next;
            const bar = document.querySelector('[role=slider]');
            bar.addEventListener('pointerdown', () => { next = transport('backward',10); });
            bar.onclick = () => clicks++;
            const first = await seek(370);
            return [Number(first === 'interrupted'), Number(await next), clicks, v.currentTime];
            """)
        #expect(observed == [1,1,0,90])
    }

    @Test func videoGenerationChangesOnlyWithTheElement() async throws {
        let observed = try await run("", """
            const read = () => \(PlayerReadout.script(includeDiagnostics: false, includeSession: true));
            const first = read().videoGeneration;
            v.dispatchEvent(new Event('seeking'));
            const afterSeek = read().videoGeneration;
            const next = document.createElement('video');
            Object.defineProperties(next, {videoWidth:{value:1920},videoHeight:{value:1080}});
            v.replaceWith(next);
            const replacement = read().videoGeneration;
            const limited = \(PlayerReadout.script(includeDiagnostics: true));
            return [Number(first), Number(afterSeek), Number(replacement), Number('videoGeneration' in limited)];
            """)
        #expect(observed == [1,1,2,0])
    }

    @Test func newerNativeSeekSupersedesAnUnbufferedRelativeSkip() async throws {
        let observed = try await run("""
            <button data-uia="control-forward10">Forward</button>
            """, """
            let clicks = 0, latest;
            document.querySelector('button').onclick = () => {
                if (++clicks === 1) latest = seek(110);
                else v.currentTime += 10;
            };
            await transport('forward',30);
            return [Number(await latest),clicks,v.currentTime];
            """)
        #expect(observed == [1,1,110])
    }

    @Test func disablingTheGroupMidSkipStopsLaterSteps() async throws {
        let observed = try await run("""
            <section><button data-uia="control-forward10">Forward</button></section>
            """, """
            let clicks = 0;
            const button = document.querySelector('button');
            button.onclick = () => {
                clicks++;
                v.currentTime += 10;
                button.parentElement.setAttribute('aria-disabled','true');
            };
            const reached = await transport('forward',30);
            return [Number(reached), clicks, v.currentTime];
            """)
        #expect(observed == [0,1,110])
    }

    @Test func fadedControlsReceiveBothEventsWhenReplacingAPendingScrub() async throws {
        let observed = try await run("", """
            const keys = [];
            for (const kind of ['keydown','keyup'])
                document.addEventListener(kind, e => { if (e.key === 'ArrowRight') keys.push(kind); });
            const first = seek(370);
            v.buffered.length = 0;
            const sent = await transport('forward',10);
            return [Number(await first === 'interrupted'), Number(sent), Number(keys.join() === 'keydown,keyup')];
            """)
        #expect(observed == [1,1,1])
    }

    @Test func cueMustRemainUncoveredAndPlayableAtCommit() async throws {
        let observed = try await run("""
            <button data-uia="player-skip-recap">Recap</button>
            """, """
            const confirm = async kind => {
                \(PlayerCue.confirm)
            };
            let clicks = 0;
            const button = document.querySelector('button');
            button.onclick = () => clicks++;
            const read = \(PlayerReadout.script(includeDiagnostics: false, includeSession: true));
            button.parentElement.setAttribute('inert','');
            const first = await confirm('recap');
            button.parentElement.removeAttribute('inert');
            return [Number(read.cue === 'recap'), Number(first), Number(await confirm('recap')), clicks];
            """)
        #expect(observed == [1,0,1,1])
    }
}
