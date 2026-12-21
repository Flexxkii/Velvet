import Playback
import Testing
import WebKit
@testable import iNetflix

@MainActor
struct LanguagePreferencesTests {
    @Test func preferencesAreOptionalAndRestoredOnlyOncePerViewing() throws {
        let suite = "LanguageTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = LanguageController(defaults: defaults)
        #expect(controller.firstChoice(path: "/watch/1", profileKey: "a") == nil)
        defaults.set(" English ", forKey: LanguageChoice.audioKey("a"))
        defaults.set("Dutch", forKey: LanguageChoice.subtitleKey("a"))
        defaults.set("Japanese", forKey: LanguageChoice.audioKey("b"))
        #expect(controller.firstChoice(path: "/watch/1", profileKey: "a") == nil)
        #expect(controller.firstChoice(path: "/watch/2", profileKey: nil) == nil)
        let first = try #require(controller.firstChoice(path: "/watch/2", profileKey: "a", title: "Series · E1"))
        #expect(first.audio == "English" && first.subtitles == "Dutch")
        #expect(controller.firstChoice(path: "/watch/2", profileKey: "a") == nil)
        controller.reset()
        let other = try #require(controller.firstChoice(path: "/watch/2", profileKey: "b", title: "Series · E1"))
        #expect(other.audio == "Japanese" && other.subtitles.isEmpty)
    }

    @Test func lateEpisodeLabelWinsBeforeFallbackOrAfterEmptyProfileChoice() throws {
        let suite = "LanguageTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = LanguageController(defaults: defaults)
        let start = ContinuousClock.now
        func choice(_ title: String?, _ seconds: Int) -> LanguageChoice? {
            controller.firstChoice(path: "/watch/1", profileKey: "a", title: title, now: start + .seconds(seconds))
        }
        let series = try #require(LanguageSeries(title: "Planet · E1", profileKey: "a"))
        series.save(audio: "Japanese", subtitles: "", in: defaults)
        #expect(choice("Planet", 0) == nil)
        #expect(choice("Planet", 4) == nil)
        #expect(choice("Planet · E2", 6)?.seriesAudio == "Japanese")
        #expect(choice("Planet · E2", 7) == nil)

        controller.reset()
        defaults.set("English", forKey: LanguageChoice.audioKey("a"))
        #expect(choice(nil, 0) == nil)
        #expect(choice("Planet", 1) == nil)
        #expect(choice("Planet · E3", 2)?.seriesAudio == "Japanese")

        controller.reset()
        #expect(choice(nil, 0) == nil)
        #expect(choice(nil, 3)?.audio == "English")
        #expect(choice("Planet · E3", 4) == nil)
    }

    @Test func seriesChoicesFollowEpisodesAndAreClearedOnSignOut() throws {
        let suite = "LanguageTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let episode = "Planet · Chapter 1"
        #expect(LanguageSeries(title: episode, profileKey: nil) == nil)
        #expect(LanguageSeries(title: "Movie", profileKey: "a") == nil)
        let series = try #require(LanguageSeries(title: episode, profileKey: "a"))
        series.save(audio: "English", subtitles: "Off", in: defaults)
        defaults.set(true, forKey: LanguageChoice.audioKey("original.a"))
        defaults.set("Dutch", forKey: LanguageChoice.subtitleKey("fallback.a"))
        let later = LanguageChoice(profileKey: "a", title: "Planet · Chapter 2", defaults: defaults)
        #expect(later.seriesAudio == "English" && later.seriesSubtitles == "Off")
        #expect(later.original && later.fallbackSubtitles == "Dutch")
        #expect(LanguageChoice(profileKey: "a", title: "Ocean · Chapter 2", defaults: defaults).seriesAudio.isEmpty)
        #expect(LanguageChoice(profileKey: "b", title: episode, defaults: defaults).isEmpty)
        series.save(audio: "", subtitles: "", in: defaults)
        #expect(series.saved(in: defaults) == nil)
        series.save(audio: "Japanese", subtitles: "", in: defaults)
        WatchHistory(defaults: defaults).signedOut()
        #expect(LanguageChoice(profileKey: "a", title: episode, defaults: defaults).isEmpty)
    }

    private func fixture(url: String = "https://www.netflix.com/watch/1") async throws -> WKWebView {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        let base = try #require(URL(string: url))
        view.loadHTMLString("""
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <video></video><button id="control" aria-label="Audio &amp; Subtitles" hidden>Language</button>
            <div id="options" hidden>
              <h3>Audio</h3>
              <div><button>English - Audio Description</button><button>English [Original]</button></div>
              <h3>Subtitles</h3>
              <div><button aria-checked="true">Off</button><button>English (CC)</button>
                   <button hidden>French</button><button disabled>German</button><button>Dutch</button></div>
            </div>
            """, baseURL: base)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!view.isLoading && view.url == base)
        _ = try await view.evaluateJavaScript(PlayerReadout.shortcuts + LanguageReadout.manualChoices,
                                               in: nil, contentWorld: .defaultClient)
        _ = try await view.evaluateJavaScript("""
            const v = document.querySelector('video');
            Object.defineProperties(v, {videoWidth:{value:3840},videoHeight:{value:2160},paused:{value:false}});
            v.addEventListener('keydown', e => { if (e.key === 'Tab') control.hidden = false; });
            control.addEventListener('mouseover', () => { options.hidden = false; });
            control.addEventListener('mouseout', () => { options.hidden = true; });
            window.clicks = [];
            options.addEventListener('click', e => {
                const row = e.target;
                clicks.push(row.textContent);
                row.parentElement.querySelector('[aria-checked=true]')?.removeAttribute('aria-checked');
                row.setAttribute('aria-checked','true');
            });
            """, in: nil, contentWorld: .defaultClient)
        return view
    }

    private func run(_ view: WKWebView, action: String = "restore",
                     audio: String = "", subtitles: String = "", path: String = "/watch/1") async throws -> [String] {
        _ = try await view.callAsyncJavaScript(LanguageReadout.command, arguments: [
            "action": action, "audio": audio, "subtitles": subtitles, "expectedPath": path
        ], in: nil, contentWorld: .defaultClient)
        let result = try await view.evaluateJavaScript("clicks.splice(0)", in: nil, contentWorld: .defaultClient)
        return try #require(result as? [String])
    }

    private func tracks(_ view: WKWebView, action: String, audio: String = "", subtitles: String = "",
                        preferences: [String: Any] = [:]) async throws -> LanguageMenu {
        let value = try await view.callAsyncJavaScript(LanguageReadout.command, arguments: [
            "action": action, "audio": audio, "subtitles": subtitles, "expectedPath": "/watch/1",
            "preferences": preferences
        ], in: nil, contentWorld: .defaultClient)
        return try #require(LanguageMenu(value))
    }

    @Test(.timeLimit(.minutes(1))) func listsEnabledTracksAndConfirmsOnlyExactPlayerSelections() async throws {
        let view = try await fixture()
        let initial = try await tracks(view, action: "list")
        #expect(initial.audio == ["English - Audio Description", "English [Original]"])
        #expect(initial.subtitles == ["Off", "English (CC)", "Dutch"])
        #expect(initial.currentSubtitles == "Off" && initial.currentAudio.isEmpty && initial.confirmation == nil)
        let missing = try await tracks(view, action: "apply", audio: "English", subtitles: "German")
        #expect(missing.confirmation == nil)
        let clicks = try await view.evaluateJavaScript("clicks.length", in: nil, contentWorld: .defaultClient)
        #expect(clicks as? Int == 0)
        let applied = try await tracks(view, action: "apply", audio: "English [Original]", subtitles: "Dutch")
        #expect(applied.verifiedAudio == "English [Original]" && applied.verifiedSubtitles == "Dutch")
        #expect(applied.confirmation != nil)
        _ = try await view.evaluateJavaScript("""
            options.addEventListener('click', event => event.stopImmediatePropagation(), true);
            """, in: nil, contentWorld: .defaultClient)
        let ignored = try await tracks(view, action: "apply", subtitles: "Off")
        #expect(ignored.currentSubtitles == "Dutch" && ignored.confirmation == nil)
    }

    @Test(.timeLimit(.minutes(1))) func listWaitsForTrackSelectionDuringResize() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            const audioItem = options.querySelector('div').lastElementChild;
            const subtitleItem = options.querySelector('[aria-checked=true]');
            audioItem.hidden = true;
            subtitleItem.hidden = true;
            control.addEventListener('mouseover', () => setTimeout(() => {
                audioItem.hidden = subtitleItem.hidden = false;
                audioItem.setAttribute('aria-checked','true');
            }, 120));
            """, in: nil, contentWorld: .defaultClient)
        let menu = try await tracks(view, action: "list")
        #expect(menu.currentAudio == "English [Original]")
        #expect(menu.currentSubtitles == "Off")
        #expect(menu.confirmation == nil)
    }

    @Test(.timeLimit(.minutes(1))) func seriesThenOriginalThenProfileAndFallback() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            options.querySelector('div').insertAdjacentHTML('beforeend', '<button>Japanese</button>')
            """, in: nil, contentWorld: .defaultClient)
        let specific = try await tracks(view, action: "restore", audio: "English", subtitles: "English",
                                        preferences: ["seriesAudio": "Japanese", "seriesSubtitles": "Dutch",
                                                      "original": true])
        #expect(specific.verifiedAudio == "Japanese" && specific.verifiedSubtitles == "Dutch")
        let original = try await tracks(view, action: "restore", audio: "Japanese", subtitles: "English",
                                        preferences: ["original": true, "fallbackSubtitles": "Dutch"])
        #expect(original.verifiedAudio == "English [Original]" && original.verifiedSubtitles == "English (CC)")
        let fallback = try await tracks(view, action: "restore", audio: "Absent", subtitles: "German",
                                        preferences: ["fallbackAudio": "Japanese", "fallbackSubtitles": "Dutch"])
        #expect(fallback.verifiedAudio == "Japanese" && fallback.verifiedSubtitles == "Dutch")
    }

    @Test(.timeLimit(.minutes(1))) func restoreMatchesAvailableTracksAndRespectsManualMenu() async throws {
        let view = try await fixture()
        #expect(try await run(view, audio: "english", subtitles: "Dutch") == ["English [Original]", "Dutch"])
        #expect(try await run(view, audio: "English", subtitles: "Missing") == [])
        #expect(try await run(view, subtitles: "German") == [])
        #expect(try await run(view, subtitles: "French") == [])
        #expect(try await run(view, action: "menu") == [])
        let visible = try await view.evaluateJavaScript("!options.hidden", in: nil, contentWorld: .defaultClient)
        #expect(visible as? Bool == true)
        #expect(try await run(view, subtitles: "English") == [])
    }

    @Test(.timeLimit(.minutes(1))) func toggleUsesPreferenceThenRemembersLastChoice() async throws {
        let view = try await fixture()
        #expect(try await run(view, action: "toggle", subtitles: "Dutch") == ["Dutch"])
        #expect(try await run(view, action: "toggle") == ["Off"])
        #expect(try await run(view, action: "toggle", subtitles: "English") == ["Dutch"])
        _ = try await view.evaluateJavaScript("""
            options.querySelector('[aria-checked=true]').removeAttribute('aria-checked')
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await run(view, action: "toggle") == [])
    }

    @Test(.timeLimit(.minutes(1))) func requiresCurrentPlayerAndEnabledControl() async throws {
        let wrongOrigin = try await fixture(url: "https://example.org/watch/1")
        #expect(try await run(wrongOrigin, subtitles: "Dutch") == [])
        let wrongPage = try await fixture(url: "https://www.netflix.com/browse")
        #expect(try await run(wrongPage, subtitles: "Dutch", path: "/browse") == [])
        let view = try await fixture()
        #expect(try await run(view, subtitles: "Dutch", path: "/watch/2") == [])
        _ = try await view.evaluateJavaScript("control.disabled = true", in: nil, contentWorld: .defaultClient)
        #expect(try await run(view, subtitles: "Dutch") == [])
    }

    @Test(.timeLimit(.minutes(1))) func localizedMenuAndVisibleCheckmark() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            control.setAttribute('aria-label','Audio en ondertiteling');
            control.setAttribute('data-uia','control-audio-subtitle');
            options.innerHTML = `
                <button data-uia="subtitle-item-0">Uit<svg width="8" height="8" data-icon="Checkmark"></svg></button>
                <button data-uia="subtitle-item-1">Nederlands</button>`;
            void 0
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await run(view, action: "toggle") == ["Nederlands"])
    }

    @Test(.timeLimit(.minutes(1))) func respectsEarlierManualChoiceAndAbortsIfPlayerChanges() async throws {
        let view = try await fixture()
        _ = try await view.evaluateJavaScript("""
            v.iNetflixManualLanguagePath = location.pathname
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await run(view, subtitles: "Dutch") == [])
        _ = try await view.evaluateJavaScript("""
            delete v.iNetflixManualLanguagePath;
            control.addEventListener('mouseover', () => v.remove());
            """, in: nil, contentWorld: .defaultClient)
        #expect(try await run(view, subtitles: "Dutch") == [])
    }
}
