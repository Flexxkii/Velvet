import Playback
import Testing
import WebKit
@testable import iNetflix

@MainActor
struct SmartReplayTests {
    private let arguments: [String: String] = [
        "expectedPath": "/watch/1", "replayToken": "request", "subtitles": "Dutch"
    ]

    private func fixture() async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com/watch/1"))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <video></video><button id="control" aria-label="Audio &amp; Subtitles">Tracks</button>
            <div id="options" hidden>
              <button data-uia="subtitle-item-0" aria-checked="true">Off</button>
              <button data-uia="subtitle-item-1">English</button>
              <button data-uia="subtitle-item-2">Dutch</button>
            </div>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        _ = try await view.evaluateJavaScript("""
            const v = document.querySelector('video');
            Object.defineProperties(v, {
                videoWidth:{value:3840}, videoHeight:{value:2160},
                paused:{value:true,writable:true}, currentTime:{value:42,writable:true},
                duration:{value:300}, buffered:{value:{length:1,start:()=>0,end:()=>180}}
            });
            v.play = () => { v.paused = false; };
            window.clicks = [];
            control.addEventListener('mouseover', () => { options.hidden = false; });
            control.addEventListener('mouseout', () => { options.hidden = true; });
            options.addEventListener('click', e => {
                clicks.push(e.target.textContent);
                options.querySelector('[aria-checked=true]')?.removeAttribute('aria-checked');
                e.target.setAttribute('aria-checked','true');
            });
            void 0
            """, in: nil, contentWorld: .defaultClient)
        return view
    }

    private func command(_ script: String, on view: WKWebView) async throws -> Any? {
        try await view.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .defaultClient)
    }

    private func evaluate(_ script: String, on view: WKWebView) async throws -> String {
        let value = try await view.evaluateJavaScript("String(" + script + ")", in: nil, contentWorld: .defaultClient)
        return try #require(value as? String)
    }

    @Test(.timeLimit(.minutes(1))) func nativeInterruptionPreventsReplayFromResumingAfterASeek() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            v.addEventListener('keydown', event => {
                if (event.key === 'Tab') v.iNetflixReplay.interrupted = true;
            });
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await command(SmartReplayReadout.start, on: view) as? Bool == false)
        #expect(try await evaluate("[v.currentTime,v.paused,clicks.length]", on: view) == "42,true,0")
    }

    @Test(.timeLimit(.minutes(1))) func replayRequestsAnEvictedSegmentAndSeeksToOneAbsoluteTarget() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            v.buffered.start = () => v.currentTime;
            document.body.insertAdjacentHTML('beforeend', '<button data-uia="control-back10">Back</button>');
            let presses = 0;
            document.querySelector('[data-uia="control-back10"]').onclick = () => {
                presses += 1;
                v.currentTime -= 10;
            };
            true
            """, in: nil, contentWorld: .defaultClient)
        let result = try await command(SmartReplayReadout.start, on: view) as? [String: Any]
        #expect(result?["captions"] as? String == "temporary")
        #expect(try await evaluate("[v.currentTime,v.paused,presses]", on: view) == "27,false,2")
    }

    @Test(.timeLimit(.minutes(1))) func replayUsesTheTimelineWithAnInactiveSkipButton() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            v.buffered.length = 0;
            v.paused = false;
            options.children[1].click();
            document.body.insertAdjacentHTML('beforeend',
                '<button data-uia="control-back10" hidden disabled>Back</button>' +
                '<div hidden role="slider" aria-label="Seek time scrubber">Timeline</div>');
            const bar = document.querySelector('[role=slider]');
            document.addEventListener('keydown', e => {
                if (e.key === 'Tab') setTimeout(() => { bar.hidden = false; }, 40);
            });
            bar.addEventListener('mouseup', e => {
                const b = bar.getBoundingClientRect();
                v.currentTime = (e.clientX - b.left) / b.width * v.duration;
            });
            true
            """, in: nil, contentWorld: .defaultClient)
        var production: [String: Any] = arguments
        production["preferences"] = LanguageChoice(profileKey: nil).preferences
        let result = try await view.callAsyncJavaScript(SmartReplayReadout.start, arguments: production,
                                                       in: nil, contentWorld: .defaultClient) as? [String: Any]
        #expect(result?["captions"] as? String == "on")
        #expect(result?["start"] as? Double == 27 && result?["end"] as? Double == 42)
        #expect(try await evaluate("Math.round(v.currentTime)", on: view) == "27")
    }

    @Test(.timeLimit(.minutes(1))) func replayWaitsForMediaTimeAndRestoresVerifiedOff() async throws {
        let view = try await fixture()
        let started = try await command(SmartReplayReadout.start, on: view) as? [String: Any]
        #expect(started?["captions"] as? String == "temporary")
        #expect(try await evaluate("[v.currentTime,v.paused,clicks]", on: view) == "27,false,Dutch")
        _ = try await evaluate("v.paused = true", on: view)
        _ = try await command(SmartReplayReadout.interrupt, on: view)
        #expect(try await command(SmartReplayReadout.finish, on: view) as? String == "waiting")
        #expect(try await evaluate("clicks", on: view) == "Dutch")
        _ = try await evaluate("v.currentTime = 42", on: view)
        #expect(try await command(SmartReplayReadout.finish, on: view) as? Bool == true)
        #expect(try await evaluate("clicks", on: view) == "Dutch,Off")
        #expect(try await command(SmartReplayReadout.finish, on: view) as? String == "changed")
    }

    @Test(.timeLimit(.minutes(1))) func replayKeepsEnabledOrUnknownSubtitlesAlone() async throws {
        let view = try await fixture()
        _ = try await evaluate("options.children[1].click()", on: view)
        _ = try await evaluate("v.currentTime = 8", on: view)
        let started = try await command(SmartReplayReadout.start, on: view) as? [String: Any]
        #expect(started?["captions"] as? String == "on")
        #expect(try await evaluate("[v.currentTime,clicks]", on: view) == "0,English")
        _ = try await evaluate("options.children[1].removeAttribute('aria-checked')", on: view)
        _ = try await evaluate("v.currentTime = 100", on: view)
        let unknown = try await command(SmartReplayReadout.start, on: view) as? [String: Any]
        #expect(unknown?["captions"] as? String == "unavailable")
        #expect(try await evaluate("clicks", on: view) == "English")
    }

    @Test(.timeLimit(.minutes(1))) func replayDoesNotOverwriteManualOrCancelledChoices() async throws {
        let view = try await fixture()
        _ = try await command(SmartReplayReadout.start, on: view)
        _ = try await evaluate("options.children[1].click()", on: view)
        _ = try await evaluate("v.currentTime = 43", on: view)
        #expect(try await command(SmartReplayReadout.finish, on: view) as? String == "changed")
        #expect(try await evaluate("clicks", on: view) == "Dutch,English")

        _ = try await evaluate("options.children[0].click()", on: view)
        _ = try await command(SmartReplayReadout.start, on: view)
        _ = try await command(SmartReplayReadout.cancel, on: view)
        _ = try await evaluate("v.currentTime = 44", on: view)
        #expect(try await command(SmartReplayReadout.finish, on: view) as? String == "changed")
        #expect(try await evaluate("clicks", on: view) == "Dutch,English,Off,Dutch")
    }

    @Test(.timeLimit(.minutes(1))) func authAndProfileScreensBlockReplayAndSeeks() async throws {
        let view = try await fixture()
        _ = try await evaluate("document.body.insertAdjacentHTML('beforeend','<section></section>')", on: view)
        for markup in ["<input type=email>", "<input type=password>",
                       "<div class=profiles-gate-container>Profiles</div>", "<div data-uia=profiles-gate>Profiles</div>"] {
            _ = try await evaluate("document.querySelector('section').innerHTML = '\(markup)'", on: view)
            #expect(try await command(SmartReplayReadout.start, on: view) as? Bool == false)
            let skipped = try await view.callAsyncJavaScript(PlayerReadout.transport, arguments: [
                "expectedPath": "/watch/1", "action": "forward", "interval": 15
            ], in: nil, contentWorld: .defaultClient)
            #expect(skipped as? Bool == false)
            #expect(try await evaluate("[v.currentTime,v.paused,clicks.length]", on: view) == "42,true,0")
        }
    }

    @Test(.timeLimit(.minutes(1))) func profileGateAppearingDuringTimelineWakeCancelsTheSeek() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            v.buffered.length = 0;
            v.addEventListener('keydown', event => {
                if (event.key !== 'Tab') return;
                v.buffered.length = 1;
                document.body.insertAdjacentHTML('beforeend', '<div data-uia="profiles-gate">Profiles</div>');
            });
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await command(SmartReplayReadout.start, on: view) as? Bool == false)
        #expect(try await evaluate("[v.currentTime,v.paused,clicks.length]", on: view) == "42,true,0")
    }

    @Test(.timeLimit(.minutes(1))) func explicitChoiceOfSameTrackAndStaleCallbacksCannotRestoreOff() async throws {
        let view = try await fixture()
        _ = try await command(SmartReplayReadout.start, on: view)
        _ = try await evaluate("v.currentTime = 43", on: view)
        var stale = arguments
        stale["replayToken"] = "old request"
        let result = try await view.callAsyncJavaScript(SmartReplayReadout.finish, arguments: stale,
                                                       in: nil, contentWorld: .defaultClient)
        #expect(result as? String == "changed")
        #expect(try await evaluate("clicks", on: view) == "Dutch")
        _ = try await view.callAsyncJavaScript(LanguageReadout.command, arguments: [
            "expectedPath": "/watch/1", "action": "apply", "subtitles": "Dutch", "audio": ""
        ], in: nil, contentWorld: .defaultClient)
        #expect(try await command(SmartReplayReadout.finish, on: view) as? String == "changed")
        #expect(try await evaluate("clicks", on: view) == "Dutch")
    }

    @Test(.timeLimit(.minutes(1))) func unverifiedSubtitleClickDoesNotClaimOrRestoreIt() async throws {
        let view = try await fixture()
        _ = try await evaluate("options.addEventListener('click', e => e.stopImmediatePropagation(), true)", on: view)
        let result = try await command(SmartReplayReadout.start, on: view) as? [String: Any]
        #expect(result?["captions"] as? String == "unavailable")
        _ = try await evaluate("v.currentTime = 43", on: view)
        #expect(try await command(SmartReplayReadout.finish, on: view) as? String == "changed")
        #expect(try await evaluate("clicks.length", on: view) == "0")
    }

    @Test(.timeLimit(.minutes(1))) func skipIntervalsUseEachDirectionAndClampAtStart() async throws {
        let suite = "ReplayTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(SkipInterval.seconds(for: .forward, defaults: defaults) == 10)
        defaults.set(5, forKey: "skipBackward")
        defaults.set(30, forKey: "skipForward")
        #expect(SkipInterval.seconds(for: .backward, defaults: defaults) == 5)
        #expect(SkipInterval.seconds(for: .forward, defaults: defaults) == 30)
        #expect(SkipInterval.valid(-1) == 10)
        let view = try await fixture()
        for (command, interval, expected) in [("forward", 30, "72"), ("backward", 15, "57"),
                                              ("forward", 5, "62"), ("backward", 30, "32"),
                                              ("backward", 30, "2"), ("backward", 5, "0")] {
            _ = try await view.callAsyncJavaScript(PlayerReadout.transport, arguments: [
                "expectedPath": "/watch/1", "action": command, "interval": interval
            ], in: nil, contentWorld: .defaultClient)
            #expect(try await evaluate("v.currentTime", on: view) == expected)
        }
    }
}
