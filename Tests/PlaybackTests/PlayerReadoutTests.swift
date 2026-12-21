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
