import Playback
import Testing
import WebKit
@testable import Velvet

@MainActor
struct AuditLanguagesTests {
    private let route = "/watch/638261"
    private func fixture() async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 820, height: 550), configuration: config)
        let base = try #require(URL(string: "https://www.netflix.com" + route))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <video></video><button id="switcher" data-uia="control-audio-subtitle">Language</button>
            <section id="rows" hidden>
              <div><button data-uia="audio-item-0" aria-checked="true">Tamil</button></div>
              <div id="captions">
                <button data-uia="subtitle-item-0" aria-checked="true">Off</button>
                <button data-uia="subtitle-item-1">Finnish</button>
                <button data-uia="subtitle-item-2">Icelandic</button>
              </div>
            </section>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        _ = try await js(view, """
            const media = document.querySelector('video');
            Object.defineProperties(media, {
                videoWidth:{value:1920}, videoHeight:{value:1080},
                paused:{value:false,writable:true}, currentTime:{value:79,writable:true},
                duration:{value:261}, buffered:{value:{length:1,start:()=>0,end:()=>260}}
            });
            const presses = [];
            switcher.onmouseover = () => { rows.hidden = false; };
            switcher.onmouseout = () => { rows.hidden = true; };
            rows.onclick = ({target}) => {
                presses.push(target.textContent);
                target.parentElement.querySelector('[aria-checked=true]')?.removeAttribute('aria-checked');
                target.setAttribute('aria-checked','true');
            };
            void 0
            """)
        return view
    }

    private func js(_ view: WKWebView, _ script: String) async throws -> Any? {
        try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
    }

    private func execute(_ view: WKWebView, _ script: String, _ extra: [String: Any] = [:]) async throws -> Any? {
        let args: [String: Any] = ["expectedPath": route, "replayToken": "umber", "captionToken": "jade",
            "releaseWhileMuted": false, "audio": "", "subtitles": "Icelandic", "replayInterval": 10]
        return try await view.callAsyncJavaScript(script, arguments: args.merging(extra) { _, rhs in rhs },
                                                  in: nil, contentWorld: .defaultClient)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func repeatSurvivesTransferToMutedCaptions(muteFirst: Bool) async throws {
        let view = try await fixture()
        func mute() async throws {
            _ = try await js(view, "media.muted = true")
            let muted = try await execute(view, LanguageReadout.command, ["action":"muteStart"])
            try #require(muted as? String == "temporary")
        }
        if muteFirst { try await mute() }
        let started = try await execute(view, SmartReplayReadout.start) as? [String: Any]
        try #require(started?["captions"] as? String == (muteFirst ? "shared" : "temporary"))
        if !muteFirst { try await mute() }
        _ = try await js(view, "media.currentTime = 75")
        let again = try await execute(view, SmartReplayReadout.start, ["repeatSegment":true]) as? [String: Any]
        #expect(again?["captions"] as? String == "repeat" && again?["start"] as? Int == 69)
        #expect(again?["end"] as? Int == 79)
        #expect(try await js(view, "media.currentTime") as? Int == 69)
        if muteFirst {
            _ = try await js(view, "media.muted = false")
            #expect(try await execute(view, LanguageReadout.command, ["action":"muteEnd"]) as? String == "busy")
        }
        _ = try await js(view, "media.currentTime = 80")
        #expect(try await execute(view, SmartReplayReadout.finish) as? String == "changed")
        #expect(try await js(view, "presses.join(',')") as? String == "Icelandic")
        _ = try await js(view, "media.muted = false")
        #expect(try await execute(view, LanguageReadout.command, ["action":"muteEnd"]) as? Bool == true)
        #expect(try await execute(view, LanguageReadout.command, ["action":"muteEnd"]) as? String == "changed")
        #expect(try await js(view, "presses.join(',')") as? String == "Icelandic,Off")
    }

    @Test(.timeLimit(.minutes(1))) func stalePickerRowDoesNotForfeitReplayRestoration() async throws {
        let view = try await fixture()
        let started = try await execute(view, SmartReplayReadout.start) as? [String: Any]
        try #require(started?["captions"] as? String == "temporary")
        _ = try await js(view, "captions.children[1].disabled = true")
        let applied = try await execute(view, LanguageReadout.command, ["action":"apply", "subtitles":"Finnish"])
        let menu = try #require(LanguageMenu(applied))
        #expect(menu.confirmation == nil && menu.currentSubtitles == "Icelandic")
        _ = try await js(view, "media.currentTime = 81")
        #expect(try await execute(view, SmartReplayReadout.finish) as? Bool == true)
        #expect(try await js(view, "presses.join(',')") as? String == "Icelandic,Off")
    }

    @Test(.timeLimit(.minutes(1))) func ignoredPickerClickPreservesMuteRestoration() async throws {
        let view = try await fixture()
        _ = try await js(view, "media.muted = true")
        try #require(try await execute(view, LanguageReadout.command, ["action":"muteStart"]) as? String == "temporary")
        _ = try await js(view, "captions.children[1].onclick = e => e.stopPropagation(); void 0")
        let applied = try await execute(view, LanguageReadout.command, ["action":"apply", "subtitles":"Finnish"])
        let menu = try #require(LanguageMenu(applied))
        #expect(menu.confirmation == nil && menu.currentSubtitles == "Icelandic")
        _ = try await js(view, "media.muted = false")
        #expect(try await execute(view, LanguageReadout.command, ["action":"muteEnd"]) as? Bool == true)
        #expect(try await js(view, "presses.join(',')") as? String == "Icelandic,Off")
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["Icelandic", "Finnish", "Off"])
    func explicitSelectionKeepsRepeatAndOverridesAutomaticRestoration(_ choice: String) async throws {
        let view = try await fixture()
        let started = try await execute(view, SmartReplayReadout.start) as? [String: Any]
        try #require(started?["captions"] as? String == "temporary")
        _ = try await js(view, "media.currentTime = 73; media.muted = true")
        try #require(try await execute(view, LanguageReadout.command, ["action":"muteStart"]) as? String == "temporary")
        let applied = try await execute(view, LanguageReadout.command, ["action":"apply", "subtitles":choice])
        try #require(LanguageMenu(applied)?.verifiedSubtitles == choice)
        let again = try await execute(view, SmartReplayReadout.start, ["repeatSegment":true]) as? [String: Any]
        #expect(again?["captions"] as? String == "repeat" && again?["start"] as? Int == 69)
        _ = try await js(view, "media.currentTime = 80; media.muted = false")
        #expect(try await execute(view, SmartReplayReadout.finish) as? String == "changed")
        #expect(try await execute(view, LanguageReadout.command, ["action":"muteEnd"]) as? String == "changed")
        let expected = choice == "Icelandic" ? "Icelandic" : "Icelandic," + choice
        #expect(try await js(view, "presses.join(',')") as? String == expected)
    }

    @Test(.timeLimit(.minutes(1))) func automaticRestoreWaitsForLateSubtitleColumn() async throws {
        let view = try await fixture()
        _ = try await js(view, """
            captions.hidden = true;
            switcher.addEventListener('mouseover', () => setTimeout(() => { captions.hidden = false; }, 120));
            """)
        let result = try await execute(view, LanguageReadout.command, ["action":"restore"])
        #expect(LanguageMenu(result)?.verifiedSubtitles == "Icelandic")
        #expect(try await js(view, "presses.join(',')") as? String == "Icelandic")
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["restore", "apply", "muteStart"])
    func preferredRowWinsWhenOffAndFallbackAppearEarlier(_ action: String) async throws {
        let view = try await fixture()
        _ = try await js(view, """
            media.muted = true;
            captions.children[1].hidden = captions.children[2].hidden = true;
            switcher.addEventListener('mouseover', () => {
                setTimeout(() => { captions.children[1].hidden = false; }, 45);
                setTimeout(() => { captions.children[2].hidden = false; }, 120);
            });
            """)
        let result = try await execute(view, LanguageReadout.command,
            ["action":action, "preferences":["fallbackSubtitles":"Finnish"]])
        if action == "muteStart" {
            #expect(result as? String == "temporary")
        } else {
            #expect(LanguageMenu(result)?.verifiedSubtitles == "Icelandic")
        }
        #expect(try await js(view, "presses.join(',')") as? String == "Icelandic")
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["padding", "ignored", "confirmed", "reselected"])
    func netflixMenuClickMustIdentifyASelectedRow(_ choice: String) async throws {
        let view = try await fixture()
        _ = try await js(view, "media.muted = true")
        let muted = try await execute(view, LanguageReadout.command, ["action":"muteStart"])
        try #require(muted as? String == "temporary")
        // Capture the installed listener in this isolated fixture. Scripted
        // DOM clicks are untrusted in WebKit, so supply its event directly.
        _ = try await js(view, """
            (() => {
                const add = window.addEventListener;
                window.addEventListener = (name, listener) => {
                    if (name === 'click') window.observeClick = listener;
                };
                try { \(LanguageReadout.manualChoices) }
                finally { window.addEventListener = add; }
            })();
            rows.hidden = false;
            rows.firstElementChild.insertAdjacentHTML('beforebegin','<h3>Audio</h3>');
            captions.insertAdjacentHTML('beforebegin','<h3>Subtitles</h3>');
            rows.querySelectorAll('button').forEach(button => button.removeAttribute('data-uia'));
            """)
        let result = try await execute(view, """
            const target = choice === 'padding' ? captions : captions.children[choice === 'reselected' ? 2 : 1];
            window.observeClick({target, isTrusted:true});
            const before = !!media.velvetMuteCaptions;
            if (choice === 'confirmed') setTimeout(() => target.click(), 35);
            await new Promise(resolve => setTimeout(resolve, 600));
            rows.hidden = true;
            media.muted = false;
            return before;
            """, ["choice":choice])
        #expect(result as? Bool == (choice != "reselected"))
        let stillOwned = try await js(view, "!!media.velvetMuteCaptions") as? Bool
        #expect(stillOwned == (choice == "padding" || choice == "ignored"))
        let restored = try await execute(view, LanguageReadout.command, ["action":"muteEnd"])
        if choice == "padding" || choice == "ignored" {
            #expect(restored as? Bool == true)
            #expect(try await js(view, "presses.join(',')") as? String == "Icelandic,Off")
        } else {
            #expect(restored as? String == "changed")
            let expected = choice == "confirmed" ? "Icelandic,Finnish" : "Icelandic"
            #expect(try await js(view, "presses.join(',')") as? String == expected)
        }
    }

    @Test(.timeLimit(.minutes(1))) func restoreWaitsForLateFallbackAudio() async throws {
        let view = try await fixture()
        _ = try await js(view, """
            const soundRows = rows.firstElementChild;
            soundRows.hidden = true;
            soundRows.insertAdjacentHTML('beforeend', '<button data-uia="audio-item-1">Estonian</button>');
            switcher.addEventListener('mouseover', () => setTimeout(() => { soundRows.hidden = false; }, 120));
            """)
        let result = try await execute(view, LanguageReadout.command,
            ["action":"restore", "subtitles":"", "preferences":["fallbackAudio":"Estonian"]])
        #expect(LanguageMenu(result)?.verifiedAudio == "Estonian")
        #expect(try await js(view, "presses.join(',')") as? String == "Estonian")
    }

    @Test(.timeLimit(.minutes(1))) func lateColumnCannotApplyAfterPlayerBecomesBlocked() async throws {
        let view = try await fixture()
        _ = try await js(view, """
            captions.hidden = true;
            switcher.addEventListener('mouseover', () => setTimeout(() => {
                document.body.insertAdjacentHTML('beforeend', '<div role="dialog">Resume?</div>');
                captions.hidden = false;
            }, 120));
            """)
        let result = try await execute(view, LanguageReadout.command, ["action":"restore"])
        #expect(result as? Bool == false)
        #expect(try await js(view, "presses.length") as? Int == 0)
    }

    @Test func captionStyleRejectsMalformedValuesAndSeriesKeysNormalizeUnicode() throws {
        let suite = "AuditLanguages-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "customCaptionStyle")
        defaults.set("red !important", forKey: "captionColor")
        defaults.set("Giant", forKey: "captionSize")
        defaults.set("Unknown", forKey: "captionBackdrop")
        let style = try #require(CaptionStyle(defaults))
        #expect(style.ink == .white && style.size == .medium && style.backdrop == .translucent)
        let series = try #require(LanguageSeries(title: "Café · North", profileKey: "ember"))
        series.saveReplayInterval(30, in: defaults)
        #expect(SmartReplay.interval(5, title: "CAFE\u{301} · South", profileKey: "ember", defaults: defaults) == 30)
        #expect(SmartReplay.interval(5, title: "Café · West", profileKey: "cedar", defaults: defaults) == 5)
    }
}
