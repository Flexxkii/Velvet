import Playback
import Testing
import WebKit

@MainActor
struct PlayerReadoutTests {
    // An in-memory page with no network resources or persistent data.
    private func fixture(_ markup: String, on route: String) async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com" + route))
        let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'nonce-fixture'">"#
        view.loadHTMLString(policy + markup, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!view.isLoading && view.url == base)
        return view
    }

    private func read(_ markup: String, on route: String = "/watch/81236554",
                      details: Bool = true, session: Bool = false) async throws -> [String: String] {
        let view = try await fixture(markup, on: route)
        // Supply media properties on local fixtures in the same isolated world as the readout.
        let script = """
            for (const video of document.querySelectorAll('video[data-state]')) {
                const state = video.dataset.state;
                Object.defineProperties(video, {
                    videoWidth: {value: 3840},
                    videoHeight: {value: 2160},
                    ended: {value: state === 'Ended'},
                    paused: {value: state === 'Paused' || state === 'Ended'},
                    readyState: {value: state === 'Playing' ? 3 : 2}
                });
            }
            \(PlayerReadout.script(includeDiagnostics: details, includeSession: session))
            """
        let value = try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
        return try #require(value as? [String: String])
    }

    @Test(.timeLimit(.minutes(1))) func loadingPercentageRequiresVisiblePlayerIndicatorWithoutPrompts() async throws {
        let view = try await fixture("<div>60%</div><section></section>", on: "/watch/1")
        _ = try await view.evaluateJavaScript("Object.defineProperty(document,'hidden',{value:false}); true",
                                               in: nil, contentWorld: .defaultClient)
        func percent(_ markup: String) async throws -> String? {
            let script = "document.querySelector('section').innerHTML = '\(markup)';" +
                PlayerReadout.script(includeDiagnostics: false, includeSession: true)
            let data = try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient) as? [String: String]
            return data?["loadingPercent"]
        }
        let spinner = "<div class=watch-video--loading-view>30%</div>"
        #expect(try await percent(spinner) == "30")
        #expect(try await percent("") == nil)
        for obstruction in ["<input type=password>", "<div role=dialog>Allow</div>",
                            "<button>New UI</button>", "<div class=profiles-gate-container>Select</div>"] {
            #expect(try await percent(spinner + obstruction) == nil)
        }
        #expect(try await percent("<div class=loading-view hidden>30%</div>") == nil)
        #expect(try await percent("<div class=loading-view>100%</div>") == nil)
    }

    @Test(.timeLimit(.minutes(1))) func networkErrorRequiresUnobstructedPlayer() async throws {
        let view = try await fixture("<video></video>", on: "/watch/1")
        let script = PlayerReadout.script(includeDiagnostics: false, includeSession: true)
        func sample(_ setup: String) async throws -> String? {
            let data = try await view.evaluateJavaScript(setup + ";" + script, in: nil, contentWorld: .defaultClient) as? [String: String]
            return data?["networkError"]
        }
        let setup = """
            Object.defineProperty(document,'hidden',{value:false});
            const v = document.querySelector('video');
            Object.defineProperties(v, {videoWidth:{value:1920}, videoHeight:{value:1080},
                error:{value:{code:2}}})
            """
        #expect(try await sample(setup) == "1")
        #expect(try await sample("v.error.code = 3") == nil)
        #expect(try await sample("v.error.code = 2; document.body.insertAdjacentHTML('beforeend','<input type=password>')") == nil)
    }

    @Test(.timeLimit(.minutes(1))) func postplayMetadataAndCreditsButtonAreRevalidated() async throws {
        let view = try await fixture("""
            <video></video><button>Watch Credits</button>
            <div data-uia="postplay"><h2>Chapter Two</h2><button>Next Episode</button>
            <button id="credits">Watch Credits</button></div>
            """, on: "/watch/1")
        let setup = """
            Object.defineProperty(document,'hidden',{value:false});
            Object.defineProperties(document.querySelector('video'), {videoWidth:{value:3840}, videoHeight:{value:2160},
                paused:{value:false}, readyState:{value:3}});
            let clicks = 0;
            credits.onclick = () => clicks++;
            """
        let data = try await view.evaluateJavaScript(setup + PlayerReadout.script(includeDiagnostics: false, includeSession: true),
                                                     in: nil, contentWorld: .defaultClient) as? [String: String]
        #expect(data?["nextTitle"] == "Chapter Two" && data?["watchCredits"] == "1")
        func confirm(_ path: String) async throws -> Bool {
            try await view.callAsyncJavaScript(PlayerCue.watchCredits, arguments: ["expectedPath": path],
                                               in: nil, contentWorld: .defaultClient) as? Bool == true
        }
        #expect(try await !confirm("/watch/2"))
        #expect(try await confirm("/watch/1"))
        _ = try await view.evaluateJavaScript("credits.disabled=true", in: nil, contentWorld: .defaultClient)
        #expect(try await !confirm("/watch/1"))
        #expect(try await view.evaluateJavaScript("clicks", in: nil, contentWorld: .defaultClient) as? Int == 1)
    }

    @Test(.timeLimit(.minutes(1))) func countsInterPollSeeksOnceAndReportsMuteSeparately() async throws {
        let view = try await fixture("<video></video>", on: "/watch/1")
        let script = PlayerReadout.script(includeDiagnostics: false, includeSession: true)
        func sample(_ setup: String) async throws -> [String: String] {
            let result = try await view.evaluateJavaScript(setup + ";\n" + script, in: nil, contentWorld: .defaultClient)
            return try #require(result as? [String: String])
        }
        let initial = try await sample("""
            window.v = document.querySelector('video');
            Object.defineProperties(v, {videoWidth:{value:1920},videoHeight:{value:1080}});
            v.volume = 0.001
            """)
        #expect(initial["muted"] == "0" && initial["volume"] == "0")
        #expect(initial["seekSequence"] == "0")
        let muted = try await sample("v.muted = true")
        #expect(muted["muted"] == "1")
        let moved = try await sample("v.dispatchEvent(new Event('seeking')); v.muted = false; v.volume = 0")
        #expect(moved["muted"] == "1" && moved["seekSequence"] == "1")
    }

    @Test(.timeLimit(.minutes(1))) func unfamiliarControlsDoNotOverrideRecognizedPlayerOrDialogs() async throws {
        let unfamiliar = "<button>Private label</button>"
        let data = try await read(unfamiliar, session: true)
        #expect(data["unknownLayout"] == "1" && !data.values.contains("Private label"))
        for markup in ["<button hidden>Skip</button>", "<div role='dialog'>\(unfamiliar)</div>",
                       "<video data-state='Playing'></video>\(unfamiliar)", "<button data-uia='control-play'>Play</button>"] {
            let sample = try await read(markup, session: true)
            #expect(sample["unknownLayout"] == nil)
        }
    }

    @Test(.timeLimit(.minutes(1))) func immersionNeedsOnlyVisibleVideoState() async throws {
        let report = "<textarea>Playing bitrate (a/v): 192 / 2114 (1920x1080)</textarea>"
        let playing = try await read("<video data-state='Playing'></video>" + report, details: false)
        #expect(playing == ["state": "Playing"])
        let hidden = try await read("<video hidden data-state='Playing'></video>" + report, details: false)
        #expect(hidden.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func onlyReportsVisiblePlaybackRows() async throws {
        let sample = """
            <textarea hidden>Playing bitrate (a/v): 192 / 2114 (1920x1080)</textarea>
            <textarea>Unrelated text</textarea>
            <textarea>Version: test
            Rendering state: Playing
            Playing bitrate (a/v): 128 / 11388 (3840x2160)
            Buffering bitrate (a/v): 128 / 17680
            Video Track: Codec: video/mp4;codecs=dvhe.05.01 (hevc, dv, prk)
            HDR support: true (media-capabilities)
            Framerate: 23.976
            Total Frames: 1462
            Total Dropped Frames: 0
            Total Corrupted Frames: 0
            Total Frames: 42 Unrelated text
            Unrelated text</textarea>
            """
        let data = try await read(sample)
        let report = try #require(data["report"])
        #expect(data.count == 1)
        #expect(report.split(separator: "\n").count == 7)
        #expect(!report.contains("Unrelated"))
        let stats = try #require(PlaybackStats(report))
        #expect(stats.isPlaying == true && stats.is4K && stats.isDolbyVision)
        #expect(stats.videoKbps == 11388)
        #expect(stats.frameRate == 23.976)
        #expect(stats.totalFrames == 1462)
        #expect(stats.droppedFrames == 0)
        let signIn = try await read(sample, on: "/login")
        #expect(signIn.isEmpty)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["Playing", "Paused", "Ended", "Buffering"])
    func videoMeasurements(_ state: String) async throws {
        let data = try await read("<video data-state='\(state)'></video>")
        #expect(data == ["dimensions": "3840 × 2160", "width": "3840", "height": "2160", "state": state])
    }

    @Test(.timeLimit(.minutes(1))) func ignoresUnrelatedOrHiddenMedia() async throws {
        let data = try await read("""
            <style nonce="fixture">
                .invisible { visibility: hidden }
                .transparent { opacity: 0 }
                .offscreen { position: absolute; left: -1000px }
            </style>
            <video hidden data-state="Playing"></video>
            <video class="invisible" data-state="Playing"></video>
            <div class="transparent"><video data-state="Playing"></video></div>
            <video class="offscreen" data-state="Playing"></video>
            <video></video>
            <textarea>Framerate: 24</textarea>
            """)
        #expect(data.isEmpty)
        let browse = try await read("<video data-state='Playing'></video>", on: "/browse")
        #expect(browse.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func codecWithoutDimensions() async throws {
        let data = try await read("<textarea>Video Track: Codec: video/mp4;codecs=dvh1.05.06</textarea>")
        let report = try #require(data["report"])
        let stats = try #require(PlaybackStats(report))
        #expect(stats.isDolbyVision && !stats.is4K)
    }


    @Test(.timeLimit(.minutes(1))) func titleAndProgressOnWatchOnly() async throws {
        let markup = """
        <div data-uia="video-title"><h4>Our Planet</h4><span>Chapter 1</span></div>
        <button data-uia="control-play-pause-play">Play</button>
        <video data-state="Paused"></video>
        """
        let data = try await read(markup, details: false, session: true)
        #expect(data["title"] == "Our Planet · Chapter 1")
        #expect(data["position"] == "0" && data["rate"] == "1")
        #expect(data["duration"] == nil && data["startupPending"] == nil)
        #expect(try await read(markup, on: "/login", session: true).isEmpty)
        let startup = try await read("<video data-state='Paused'></video>", session: true)
        #expect(startup["startupPending"] == "1")
        let blocked = try await read("<div role='dialog'>Wait</div>", session: true)
        #expect(blocked["blocked"] == "1" && blocked["startupPending"] == nil)
    }

    @Test(.timeLimit(.minutes(1))) func filtersAudioTrackMetadata() async throws {
        let sample = """
        <textarea>Playing bitrate (a/v): 192 / 2114 (1920x1080)
        Audio Track: Language: private Codec: audio/mp4;codecs=ec-3 Channels: 5.1 ID: private
        Video Track: Codec: video/mp4;codecs=dvhe.05.01 (private)</textarea>
        """
        let data = try await read(sample)
        let report = try #require(data["report"])
        #expect(!report.contains("private"))
        let stats = try #require(PlaybackStats(report))
        #expect(stats.audioCodec == "ec-3" && stats.audioChannels == "5.1" && stats.isDolbyVision)
    }

    @Test(.timeLimit(.minutes(1))) func transportOnlyAffectsCurrentVisibleVideo() async throws {
        let view = try await fixture("<video hidden></video><video></video>", on: "/watch/123")
        _ = try await view.evaluateJavaScript("""
            for (const v of document.querySelectorAll('video')) {
                v.running = false;
                Object.defineProperties(v, {
                    videoWidth: {value: 1920}, videoHeight: {value: 1080},
                    paused: {get: () => !v.running}
                });
                v.play = () => { v.running = true };
                v.pause = () => { v.running = false };
            }
            true;
            """, in: nil, contentWorld: .defaultClient)
        func send(_ action: String, _ route: String = "/watch/123") async throws -> [Bool] {
            _ = try await view.callAsyncJavaScript(PlayerReadout.transport,
                arguments: ["action": action, "expectedPath": route], in: nil, contentWorld: .defaultClient)
            let states = try await view.evaluateJavaScript(
                "Array.from(document.querySelectorAll('video'), v => v.running)", in: nil, contentWorld: .defaultClient)
            return try #require(states as? [Bool])
        }
        #expect(try await send("play", "/watch/456") == [false, false])
        #expect(try await send("play") == [false, true])
        #expect(try await send("play") == [false, true])
        #expect(try await send("toggle") == [false, false])
        #expect(try await send("toggle") == [false, true])
        _ = try await view.evaluateJavaScript("""
            document.body.insertAdjacentHTML('beforeend', '<div role="dialog">Continue?</div>')
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await send("pause") == [false, false])
        #expect(try await send("play") == [false, false])
        _ = try await view.evaluateJavaScript("""
            document.querySelector('[role="dialog"]').outerHTML = '<button disabled data-uia="control-play-pause-play">Play</button>'
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await send("toggle") == [false, false])
    }
}

extension PlayerReadoutTests {
    @Test(.timeLimit(.minutes(1))) func userShortcutsAndNetflixSeekButtons() async throws {
        let view = try await fixture("""
            <video></video><input><button aria-label="Seek back">Back</button>
            <button data-uia="control-forward10">Next</button>
            """, on: "/watch/123")
        let script = """
            const v = document.querySelector('video');
            Object.defineProperties(v, {videoWidth:{value:1920},videoHeight:{value:1080},duration:{value:60}});
            v.muted = false;
            const clicks = [];
            for (const button of document.querySelectorAll('button'))
                button.addEventListener('click', () => clicks.push(button.textContent));
            \(PlayerReadout.shortcuts);
            function key(k, options = {}, target = v) {
                target.dispatchEvent(new KeyboardEvent('keydown', {key:k, bubbles:true, cancelable:true, ...options}));
            }
            key('m', {}, document.querySelector('input'));
            key('m', {metaKey:true});
            key('m', {repeat:true});
            clicks.push(String(v.muted));
            key('m');
            clicks.push(String(v.muted));
            key('ArrowLeft');
            key('ArrowRight');
            clicks
            """
        let data = try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
        #expect(data as? [String] == ["false", "true", "Back", "Next"])
        _ = try await view.callAsyncJavaScript(PlayerReadout.transport, arguments: [
            "action": "forward", "expectedPath": "/watch/456"
        ], in: nil, contentWorld: .defaultClient)
        let count = try await view.evaluateJavaScript("clicks.length", in: nil, contentWorld: .defaultClient)
        #expect(count as? Int == 4)
    }

    @Test(.timeLimit(.minutes(1))) func resumeSeeksOnlyWithinBufferedMatchingMovie() async throws {
        let view = try await fixture("<video></video>", on: "/watch/123")
        _ = try await view.evaluateJavaScript("""
            const v = document.querySelector('video');
            Object.defineProperties(v, {
                videoWidth:{value:1920}, videoHeight:{value:1080}, duration:{value:500},
                currentTime:{value:10, writable:true}, buffered:{value:{length:1,start:()=>0,end:()=>100}}
            });
            true
            """, in: nil, contentWorld: .defaultClient)
        func restore(_ position: Int, _ length: Int = 500, startOnly: Bool = false) async throws -> Bool {
            let result = try await view.callAsyncJavaScript(PlayerReadout.restore, arguments: [
                "expectedPath": "/watch/123", "seconds": position, "length": length, "onlyAtStart": startOnly
            ], in: nil, contentWorld: .defaultClient)
            return result as? Bool == true
        }
        #expect(try await !restore(30, 600))
        #expect(try await !restore(30, startOnly: true))
        #expect(try await !restore(120))
        #expect(try await restore(30))
        #expect(try await !restore(30))
    }
}

extension PlayerReadoutTests {
    @Test(.timeLimit(.minutes(1))) func miniPlayerUsesPlayerShortcutWhenControlsFade() async throws {
        let view = try await fixture("""
            <video></video><button hidden aria-label="Seek back">Back</button>
            """, on: "/watch/123")
        let script = """
            const v = document.querySelector('video');
            Object.defineProperties(v, {videoWidth:{value:1920},videoHeight:{value:1080},duration:{value:300}});
            const keys = [];
            \(PlayerReadout.shortcuts);
            document.addEventListener('keydown', e => keys.push(e.key));
            document.addEventListener('keyup', e => keys.push(e.key));
            true
            """
        _ = try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
        for action in ["backward", "forward"] {
            _ = try await view.callAsyncJavaScript(PlayerReadout.transport, arguments: [
                "action": action, "expectedPath": "/watch/123"
            ], in: nil, contentWorld: .defaultClient)
        }
        let keys = try await view.evaluateJavaScript("keys", in: nil, contentWorld: .defaultClient)
        #expect(keys as? [String] == ["ArrowLeft", "ArrowLeft", "ArrowRight", "ArrowRight"])
    }
}

extension PlayerReadoutTests {
    @Test(.timeLimit(.minutes(1))) func tenSecondSkipsRequireContinuousPlayableMedia() async throws {
        let view = try await fixture("""
            <video></video><button data-uia="control-back10">Back</button>
            <button data-uia="control-forward10">Next</button>
            """, on: "/watch/123")
        func run(_ code: String) async throws -> [Int]? {
            try await view.evaluateJavaScript(code + "; [v.currentTime, clicks]", in: nil,
                                              contentWorld: .defaultClient) as? [Int]
        }
        func skip() async throws {
            _ = try await view.callAsyncJavaScript(PlayerReadout.transport, arguments: [
                "action": "forward", "interval": 10, "expectedPath": "/watch/123"
            ], in: nil, contentWorld: .defaultClient)
        }
        _ = try await run("""
            const v = document.querySelector('video');
            let clicks = 0, end = 60;
            const next = document.querySelector('button:last-child');
            next.onclick = () => clicks++;
            Object.defineProperties(v, {
                videoWidth:{value:1920}, videoHeight:{value:1080}, duration:{value:120},
                currentTime:{value:20,writable:true}, readyState:{value:4},
                buffered:{value:{length:2,start:i=>i ? 29 : 0,end:i=>i ? 65 : end}},
                seekable:{value:{length:1,start:()=>0,end:()=>120}}
            });
            \(PlayerReadout.shortcuts)
            """)
        try await skip()
        #expect(try await run("") == [30, 0])
        #expect(try await run("v.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowLeft',bubbles:true}))") == [20, 0])
        _ = try await run("end = 24")
        try await skip()
        #expect(try await run("end = 60; next.disabled = true") == [20, 1])
        try await skip()
        #expect(try await run("next.disabled = false; next.setAttribute('role','dialog')") == [20, 1])
        try await skip()
        #expect(try await run("") == [20, 1])
    }

    @Test(.timeLimit(.minutes(1))) func sceneSeeksVerifyThePlayerAndBuffer() async throws {
        let view = try await fixture("<video></video>", on: "/watch/123")
        _ = try await view.evaluateJavaScript("""
            const v = document.querySelector('video');
            Object.defineProperties(v, {
                videoWidth:{value:1920}, videoHeight:{value:1080}, duration:{value:500},
                currentTime:{value:10, writable:true}, buffered:{value:{length:1,start:()=>0,end:()=>100}}
            });
            true
            """, in: nil, contentWorld: .defaultClient)
        func jump(_ seconds: Int, path: String = "/watch/123", duration: Int = 500) async throws -> Bool {
            let result = try await view.callAsyncJavaScript(PlayerReadout.sceneSeek,
                arguments: ["seconds": seconds, "length": duration, "expectedPath": path],
                in: nil, contentWorld: .defaultClient)
            return result as? Bool == true
        }
        #expect(try await !jump(15, path: "/watch/124"))
        #expect(try await !jump(20, duration: 200))
        #expect(try await !jump(110))
        _ = try await view.evaluateJavaScript("""
            let reveals = 0;
            v.addEventListener('keydown', () => reveals++);
            true
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await jump(2))
        let reveals = try await view.evaluateJavaScript("reveals", in: nil, contentWorld: .defaultClient)
        #expect(reveals as? Int == 0)
        let position = try await view.evaluateJavaScript("v.currentTime", in: nil, contentWorld: .defaultClient)
        #expect(position as? Int == 2)
    }

    @Test(.timeLimit(.minutes(1)), arguments: PlayerCue.allCases)
    func cuesRevalidateVisibilityAndIgnoreOrdinaryNext(_ cue: PlayerCue) async throws {
        let id = switch cue {
        case .intro: "player-skip-intro"
        case .recap: "player-skip-recap"
        case .next: "next-episode-seamless-button"
        }
        let view = try await fixture("""
            <video></video>
            <button data-uia="control-next">Next Episode</button>
            <button id="special" data-uia="\(id)">Action</button>
            """, on: "/watch/123")
        func evaluate(_ script: String) async throws -> Any? {
            try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
        }
        _ = try await evaluate("""
            const v = document.querySelector('video');
            Object.defineProperties(v, {videoWidth:{value:3840}, videoHeight:{value:2160},
                paused:{value:false}, readyState:{value:3}});
            Object.defineProperty(document,'hidden',{value:false});
            const special = document.querySelector('#special');
            let clicks = 0;
            special.onclick = () => clicks++;
            true
            """)
        func confirm(_ path: String) async throws -> Bool {
            let result = try await view.callAsyncJavaScript(PlayerCue.confirm, arguments: [
                "kind": cue.rawValue, "expectedPath": path
            ], in: nil, contentWorld: .defaultClient)
            return result as? Bool == true
        }
        let read = PlayerReadout.script(includeDiagnostics: false, includeSession: true)
        let result = try await evaluate(read) as? [String: String]
        #expect(result?["cue"] == cue.rawValue)
        #expect(result?["width"] == "3840" && result?["report"] == nil)
        #expect(try await !confirm("/watch/456"))
        #expect(try await confirm("/watch/123"))
        _ = try await evaluate("special.disabled = true")
        #expect(try await !confirm("/watch/123"))
        let hidden = try await evaluate("special.disabled = false; special.hidden = true; " + read) as? [String: String]
        #expect(hidden?["cue"] == nil)
        #expect(try await !confirm("/watch/123"))
        #expect(try await evaluate("clicks") as? Int == 1)
    }
}

extension PlayerReadoutTests {
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func newScrubSupersedesPendingTimelineReveal(returnToCurrent: Bool) async throws {
        let view = try await fixture("""
            <style nonce="fixture">div { height: 20px; width: 650px }</style>
            <video></video><div role="slider" aria-label="Seek time scrubber" hidden></div>
            """, on: "/watch/123")
        let result = try await view.callAsyncJavaScript("""
            const v = document.querySelector('video');
            Object.defineProperties(v, {
                videoWidth:{value:1920}, videoHeight:{value:1080}, duration:{value:500},
                currentTime:{value:10,writable:true}, buffered:{value:{length:1,start:()=>0,end:()=>100}}
            });
            const timeline = document.querySelector('[role=slider]');
            let clicks = 0;
            timeline.addEventListener('click', () => clicks++);
            const seek = async seconds => {
                \(PlayerReadout.sceneSeek)
            };
            const first = seek(300);
            const cancel = async () => {
                \(PlayerReadout.cancelSceneSeek)
            };
            const latest = returnToCurrent ? (await cancel(), true) : await seek(40);
            timeline.hidden = false;
            return [await first, String(latest), String(v.currentTime), String(clicks)];
            """, arguments: ["length": 500, "expectedPath": "/watch/123", "returnToCurrent": returnToCurrent],
            in: nil, contentWorld: .defaultClient)
        #expect(result as? [String] == ["interrupted", "true", returnToCurrent ? "10" : "40", "0"])
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func pausedShortRewindAvoidsLandingOnTheTimelineThumb(hidden: Bool) async throws {
        let view = try await fixture("""
            <style nonce="fixture">div { height: 20px; width: 650px }</style>
            <video></video><button data-uia="control-back10">Back</button>
            <div role="slider" aria-label="Seek time scrubber"></div>
            """, on: "/watch/123")
        let result = try await view.callAsyncJavaScript("""
            const v = document.querySelector('video');
            let steps = 0;
            Object.defineProperties(v, {
                videoWidth:{value:1920}, videoHeight:{value:1080}, duration:{value:3000},
                currentTime:{value:100,writable:true},
                buffered:{value:{length:1,start:()=>v.currentTime,end:()=>160}}
            });
            \(PlayerReadout.shortcuts);
            const back = document.querySelector('button');
            back.hidden = hidden;
            const move = () => { steps++; v.currentTime -= 10 };
            back.onclick = move;
            document.addEventListener('keydown', e => { if (hidden && e.key === 'ArrowLeft') move() });
            const run = async () => {
                \(PlayerReadout.sceneSeek)
            };
            await run();
            return [steps, v.currentTime];
            """, arguments: ["seconds": 81, "length": 3000, "expectedPath": "/watch/123", "scrub": true, "hidden": hidden],
            in: nil, contentWorld: .defaultClient)
        #expect(result as? [Int] == [2, 81])
    }

    @Test(.timeLimit(.minutes(1))) func sceneRevealsTimelineForUnbufferedJump() async throws {
        let view = try await fixture("""
            <style nonce="fixture">div { height: 20px; width: 650px }</style>
            <video></video><div role="slider" aria-label="Seek time scrubber" hidden></div>
            """, on: "/watch/123")
        _ = try await view.evaluateJavaScript("""
            const v = document.querySelector('video');
            Object.defineProperties(v, {videoWidth:{value:1920},videoHeight:{value:1080},duration:{value:500}});
            const timeline = document.querySelector('[role=slider]');
            document.addEventListener('keydown', e => {
                if (e.key === 'Tab') setTimeout(() => {timeline.hidden=false},40);
            });
            let selected;
            timeline.addEventListener('mouseup', e => {
                const b = timeline.getBoundingClientRect();
                selected = (e.clientX - b.left) / b.width * 500;
            });
            true
            """, in: nil, contentWorld: .defaultClient)
        let result = try await view.callAsyncJavaScript(PlayerReadout.sceneSeek,
            arguments: ["seconds": 300, "length": 500, "expectedPath": "/watch/123"],
            in: nil, contentWorld: .defaultClient)
        #expect(result as? Bool == true)
        let target = try await view.evaluateJavaScript("selected", in: nil, contentWorld: .defaultClient)
        #expect(target as? Int == 300)
    }
}
