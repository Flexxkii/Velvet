package enum PlayerReadout {
    // Shared by measurements and explicit transport commands. Never target a
    // catalogue preview, an offscreen preload or controls on a different site.
    package static let player = #"""
        if (location.origin !== 'https://www.netflix.com' || !/^\/watch\/\d{1,16}$/.test(location.pathname)) return {};
        function visible(element) {
            const rect = element.getBoundingClientRect();
            if (!rect.width || !rect.height || rect.right <= 0 || rect.bottom <= 0 ||
                rect.left >= innerWidth || rect.top >= innerHeight ||
                getComputedStyle(element).visibility !== 'visible') return false;
            for (let node = element; node; node = node.parentElement) {
                if (getComputedStyle(node).opacity === '0') return false;
            }
            return true;
        }
        const playerRoute = () => window.velvetWatchRoute?.destination === location.href ? window.velvetWatchRoute : null;
        const route = playerRoute();
        if (route && !route.mounted()) return {};
        const playerVideos = () => [...document.querySelectorAll('video')].filter(v =>
            v instanceof HTMLVideoElement && !route?.previews.has(v) && visible(v));
        const candidates = playerVideos();
        const video = candidates.find(v => v.videoWidth && v.videoHeight);
        const pending = !video && candidates.find(v => !v.paused || v.networkState === HTMLMediaElement.NETWORK_LOADING);
        const skipButton = forward => document.querySelector(forward
            ? '[data-uia="control-forward10"],button[aria-label="Seek forward" i]'
            : '[data-uia="control-back10"],button[aria-label="Seek back" i]');
        const playerObstructed = () => [...document.querySelectorAll(
            'dialog[open],[role="dialog"],[role="alertdialog"],[data-uia="player-error"],' +
            'input[type="email"],input[name="email" i],input[type="password"],input[autocomplete~="username"],' +
            'input[autocomplete~="current-password"],input[autocomplete~="one-time-code"],form[action*="/login"],[data-uia="login-form"],' +
            '.profiles-gate-container,[data-uia="profiles-gate"],[data-uia="profile-gate"],' +
            '[data-uia="profile-gate-container"],[data-uia="profiles-gate-container"]'
        )].some(visible);
        const playerDisabled = element => !!element?.closest(':disabled,[disabled],[aria-disabled="true" i],[inert]');
        const blocked = video?.seeking || video?.error || pending?.error || playerDisabled(video) || playerObstructed();
        const playerDocument = document;
        const currentPlayer = path => {
            if (!video || document !== playerDocument || video.ownerDocument !== document || !video.isConnected ||
                location.pathname !== path || playerDisabled(video) || playerRoute() !== route ||
                (route && !route.mounted())) return false;
            const active = playerVideos().filter(v => v.videoWidth && v.videoHeight);
            return active.length === 1 && active[0] === video;
        };
        """#

    // Commands share one implementation for the menu, media keys, keyboard and Mini Player.
    static let perform = #"""
        if (!currentPlayer(expectedPath)) return false;
        if (action === 'forward' || action === 'backward') {
            if (blocked || video.ended || video.error || video.seeking || playerObstructed() ||
                !Number.isFinite(video.duration)) return false;
            const forward = action === 'forward';
            // A direct currentTime jump outside the current segment can leave
            // Netflix waiting for a decoder. Let its player request the segment.
            const skip = skipButton(forward);
            if (playerDisabled(skip)) return false;
            if (skip && visible(skip)) {
                skip.click();
            } else {
                // Netflix removes transport buttons after inactivity. Send this
                // user command to the active player through its arrow shortcut.
                const key = forward ? 'ArrowRight' : 'ArrowLeft';
                const keyCode = forward ? 39 : 37;
                const event = {key, code:key, keyCode, which:keyCode, view:window, bubbles:true, cancelable:true};
                const operation = document.velvetSceneSeek?.signal.aborted ? null : document.velvetSceneSeek;
                video.dispatchEvent(new KeyboardEvent('keydown', event));
                if (operation?.signal.aborted || !currentPlayer(expectedPath) || playerObstructed() ||
                    playerDisabled(skipButton(forward))) return false;
                video.dispatchEvent(new KeyboardEvent('keyup', event));
            }
            return true;
        }
        // A pause may still silence media behind a dialog. Never start or
        // adjust playback there.
        if (blocked && action !== 'pause' && !(action === 'toggle' && !video.paused)) return false;
        if (action === 'mute') {
            video.muted = !video.muted;
            return true;
        }
        if (action === 'volumeUp' || action === 'volumeDown') {
            video.volume = Math.max(0, Math.min(1, video.volume + (action === 'volumeUp' ? 0.1 : -0.1)));
            if (action === 'volumeUp') video.muted = false;
            return true;
        }
        if (!['play','pause','toggle'].includes(action)) return false;
        const play = action === 'toggle' ? video.paused : action === 'play';
        if (play !== video.paused) return true;
        const button = document.querySelector(play ? '[data-uia="control-play-pause-play"]'
                                                    : '[data-uia="control-play-pause-pause"]');
        if (playerDisabled(button)) return false;
        if (button && visible(button) && !blocked) button.click();
        else if (play) await video.play();
        else video.pause();
        return true;
        """#

    // The calling seek owns fallback eligibility and cancellation. Recheck
    // them on every poll, including the final buffered adjustment.
    static let stepSeek = #"""
        const stepSeek = async (target, valid) => {
            const duration = video.duration;
            const allowed = () => valid() && currentPlayer(expectedPath) && !video.error &&
                !video.ended && video.duration === duration && !playerObstructed();
            const buffered = () => {
                if (!allowed() || video.seeking || playerDisabled(skipButton(target > video.currentTime))) return false;
                for (let i = 0; i < video.buffered.length; i++) {
                    if (video.buffered.start(i) <= target && target < video.buffered.end(i)) {
                        video.currentTime = target;
                        return true;
                    }
                }
                return false;
            };
            const waitFor = async (condition, timeout) => {
                const deadline = performance.now() + timeout;
                while (allowed()) {
                    if (condition()) return true;
                    if (performance.now() >= deadline) break;
                    await new Promise(resolve => setTimeout(resolve, 40));
                }
                return false;
            };
            for (let count = 0; count < 3 && allowed(); count++) {
                if (video.seeking) return false;
                const origin = video.currentTime;
                if (Math.abs(origin - target) < 1 || buffered()) return true;
                const forward = target > origin;
                if (forward && target - origin < 9) break;
                const step = async action => {
                    \#(perform)
                };
                if (!await step(forward ? 'forward' : 'backward')) return false;
                const moved = () => !video.seeking && (forward ? video.currentTime > origin + 5 :
                    video.currentTime < origin - 5 || video.currentTime < 1);
                if (!await waitFor(moved, 2500)) return false;
                const expected = Math.max(0, Math.min(video.duration, origin + (forward ? 10 : -10)));
                if (Math.abs(video.currentTime - expected) > 2.5) return false;
            }
            return await waitFor(() => !video.seeking && (Math.abs(video.currentTime - target) < 1 || buffered()), 2000);
        };
        """#

    static let relativeSeek = #"""
        \#(seekPosition)
        const seekRelative = async delta => {
            if (!video || blocked || video.ended || location.pathname !== expectedPath ||
                !Number.isFinite(video.duration) || !Number.isFinite(video.currentTime)) return false;
            const target = Math.max(0, Math.min(video.currentTime + delta, video.duration - 0.01));
            return await seekPosition(target, video.duration, {forward: delta > 0});
        };
        """#

    // Require a second of buffered media on each side of the destination.
    // A gap or a buffer edge needs Netflix's normal segment selection.
    private static let bufferedSkip = #"""
        if ((action === 'forward' || action === 'backward') && video && !blocked &&
            currentPlayer(expectedPath) && !video.ended && Number.isFinite(video.duration) &&
            video.readyState >= HTMLMediaElement.HAVE_FUTURE_DATA) {
            const forward = action === 'forward';
            const skip = skipButton(forward);
            if (playerDisabled(skip)) return false;
            const from = video.currentTime;
            const to = from + (forward ? 10 : -10);
            const covers = (ranges, margin) => {
                for (let i = 0; i < ranges.length; ++i) {
                    if (ranges.start(i) <= Math.min(from, to - margin) &&
                        ranges.end(i) > Math.max(from, to + margin)) return true;
                }
                return false;
            };
            if (to >= 1 && to + 1 < video.duration && covers(video.buffered, 1) && covers(video.seekable, 0)) {
                video.currentTime = to;
                return true;
            }
        }
        """#

    package static let transport = #"""
        \#(player)
        if ((action === 'backward' || action === 'forward') && location.pathname === expectedPath) {
            document.velvetSceneSeek?.abort();
            if (video?.velvetReplay) video.velvetReplay.interrupted = true;
        }
        if ((action === 'backward' || action === 'forward') &&
            typeof interval === 'number' && [5,15,30].includes(interval)) {
            \#(relativeSeek)
            return await seekRelative(action === 'forward' ? interval : -interval);
        }
        \#(bufferedSkip)
        \#(perform)
        """#

    // Only restore an interrupted video if the new player has the same path,
    // a matching running time and an already buffered segment.
    package static let restore = #"""
        \#(player)
        if (!currentPlayer(expectedPath) || blocked || video.ended || document.velvetSceneSeek ||
            !Number.isFinite(video.duration) || Math.abs(video.duration - length) > 2 ||
            !Number.isFinite(seconds) || seconds < 5 || seconds >= video.duration ||
            Math.abs(video.currentTime - seconds) < 5 || (onlyAtStart && video.currentTime > 5)) return false;
        for (let i = 0; i < video.buffered.length; i++) {
            if (video.buffered.start(i) <= seconds && seconds < video.buffered.end(i)) {
                video.currentTime = seconds;
                return true;
            }
        }
        return false;
        """#

    // Register before the page does so one key cannot trigger two player
    // commands. WebKit routes editable fields and Netflix menus as usual.
    package static let shortcuts = #"""
        (() => {
            if (location.origin !== 'https://www.netflix.com') return;
            window.addEventListener('keydown', event => {
                if (!/^\/watch\/\d{1,16}$/.test(location.pathname) || event.defaultPrevented ||
                    event.ctrlKey || event.metaKey || event.shiftKey || event.altKey || event.isComposing) return;
                const target = event.target;
                if (target?.isContentEditable || target?.closest?.(
                    'input,textarea,select,[role="textbox"],[role="combobox"],[role="menu"],[role="listbox"],[role="slider"],[role="dialog"]')) return;
                if (event.key === ' ' && target?.closest?.('button,a,[role="button"]')) return;
                const action = ({' ':'toggle',arrowleft:'backward',arrowright:'forward',arrowup:'volumeUp',
                    arrowdown:'volumeDown',m:'mute',f:'fullscreen'})[event.key.toLowerCase()];
                if (!action) return;
                const expectedPath = location.pathname;
                const run = async () => {
                    \#(player)
                    if (!currentPlayer(expectedPath) || blocked) return;
                    if (action === 'backward' || action === 'forward') {
                        const skip = skipButton(action === 'forward');
                        if (!skip || !visible(skip)) return; // Route the actual arrow key to Netflix when controls fade.
                        if (event.isTrusted) {
                            document.velvetSceneSeek?.abort();
                            if (video.velvetReplay) video.velvetReplay.interrupted = true;
                        }
                    }
                    if (action === 'fullscreen') {
                        const button = document.querySelector('[data-uia^="control-fullscreen"]');
                        if (!button || !visible(button) || playerDisabled(button)) return;
                        event.preventDefault();
                        event.stopImmediatePropagation();
                        if (!event.repeat) button.click();
                        return;
                    }
                    event.preventDefault();
                    event.stopImmediatePropagation();
                    if (event.repeat && (action === 'toggle' || action === 'mute')) return;
                    \#(bufferedSkip)
                    \#(perform)
                };
                run().catch(() => {});
            }, true);
        })()
        """#

    // Only public title, timeline and visible measurements leave the page.
    package static func script(includeDiagnostics: Bool, includeSession: Bool = false) -> String {
        #"""
        (() => {
            \#(player)
            \#(PlayerCue.detect)
            const result = {};
            if (video) {
                result.state = video.ended ? 'Ended' : video.paused ? 'Paused' :
                    video.readyState < HTMLMediaElement.HAVE_FUTURE_DATA ? 'Buffering' : 'Playing';
            }
            if (\#(includeSession)) {
                if (video) {
                    // This counter belongs to one isolated WebKit document.
                    // Distinguish a replacement element from a seek in the same video.
                    if (video.velvetGeneration === undefined) {
                        document.velvetVideoGeneration = (document.velvetVideoGeneration || 0) + 1;
                        video.velvetGeneration = document.velvetVideoGeneration;
                    }
                    result.videoGeneration = String(video.velvetGeneration);
                    // Track short seeks between polls in the isolated world.
                    // The counter and its listener live only as long as this video.
                    if (video.velvetSeekSequence === undefined) {
                        video.velvetSeekSequence = 0;
                        video.addEventListener('seeking', () => { video.velvetSeekSequence++; });
                    }
                    result.seekSequence = String(video.velvetSeekSequence);
                    result.position = String(video.currentTime);
                    if (Number.isFinite(video.duration)) result.duration = String(video.duration);
                    result.rate = String(video.playbackRate);
                    result.volume = String(video.muted ? 0 : Math.round(video.volume * 100));
                    result.muted = video.muted || video.volume === 0 ? '1' : '0';
                    result.width = String(video.videoWidth);
                    result.height = String(video.videoHeight);
                    const quality = video.getVideoPlaybackQuality?.();
                    if (Number.isSafeInteger(quality?.totalVideoFrames) && quality.totalVideoFrames >= 0 &&
                        Number.isSafeInteger(quality?.droppedVideoFrames) && quality.droppedVideoFrames >= 0) {
                        result.totalFrames = String(quality.totalVideoFrames);
                        result.droppedFrames = String(quality.droppedVideoFrames);
                    }
                    const cue = playerCue();
                    if (cue) result.cue = cue.kind;
                    if (cue?.kind === 'next') {
                        const card = cue.button.closest(postplay);
                        const title = card?.querySelector('[data-uia="postplay-title"],[data-uia="episode-title"],h2,h3');
                        if (title && visible(title))
                            result.nextTitle = title.textContent.replace(/\s+/g,' ').trim().slice(0,180);
                        const art = card?.querySelector('img');
                        if (art && visible(art) && art.src.length <= 1200 && !/[?#@]/.test(art.src) &&
                            /^https:\/\/[\w.-]+\.nflx(?:img\.(?:net|com)|so\.net|ext\.com)\//i.test(art.src))
                            result.nextArtwork = art.src;
                    }
                    if ((cue?.kind === 'next' || video.duration - video.currentTime <= 300) && creditsButton())
                        result.watchCredits = '1';
                    const image = navigator.mediaSession?.metadata?.artwork?.at(-1)?.src || video.poster;
                    if (image && image.length <= 1200 && !/[?#@]/.test(image) &&
                        /^https:\/\/[\w.-]+\.nflx(?:img\.(?:net|com)|so\.net|ext\.com)\//i.test(image)) result.artwork = image;
                }
                if (video?.seeking) result.seeking = '1';
                if (video?.error || pending?.error) result.mediaError = '1';
                if (video?.error?.code === MediaError.MEDIA_ERR_NETWORK && !video.seeking &&
                    !playerObstructed() && !document.hidden) result.networkError = '1';
                if (blocked) result.blocked = '1';
                else if (pending || !document.querySelector('[data-uia^="control-play-pause"], [data-uia="controls-standard"]'))
                    result.startupPending = '1';
                // A visible unfamiliar interface is not an empty player.
                // Never inspect button text or activate unknown controls.
                if (!blocked && !video && !pending && document.readyState === 'complete' &&
                    !document.querySelector('[data-uia^="control-"], [data-uia="controls-standard"]') &&
                    [...document.querySelectorAll('button,[role="button"],iframe')].some(visible))
                    result.unknownLayout = '1';

                // A frozen Netflix percentage is distinct from a slow navigation,
                // an unfamiliar layout, a paused video or a missing WebKit reply.
                if (!blocked && !document.hidden && document.readyState === 'complete' &&
                    !result.unknownLayout && (!video || (!video.ended && video.readyState < 3)) &&
                    ![...document.querySelectorAll('form,iframe,input:not([type="range"]),[role="alert"],' +
                        '[data-uia*="login"],[data-uia*="signin"],[data-uia="control-play-pause-play"]')].some(visible)) {
                    for (const node of document.querySelectorAll(
                        '.watch-video--loading-view,.loading-view,.loading-view--percentage,.player-loading,' +
                        '[data-uia*="loading"],[class*="loading-spinner"],[class*="loading-view"],' +
                        '.watch-video [role="progressbar"],[data-uia="player"] [role="progressbar"]')) {
                        if (!visible(node)) continue;
                        const text = node.textContent.trim();
                        const percent = text.match(/^(\d{1,2})\s*%$/)?.[1] ??
                            (node.matches('[role="progressbar"][aria-valuemax="100"]') && node.getAttribute('aria-valuenow'));
                        if (typeof percent === 'string' && /^\d{1,2}$/.test(percent)) {
                            result.loadingPercent = percent;
                            break;
                        }
                    }
                }

                const label = document.querySelector('[data-uia="video-title"]');
                const parts = label ? [...label.children].map(c => c.textContent.trim()).filter(Boolean) : [];
                const text = parts.join(' · ') || label?.textContent || navigator.mediaSession?.metadata?.title ||
                    (document.title.endsWith(' - Netflix') ? document.title.slice(0, -10) : '');
                const title = text.replace(/\s+/g,' ').trim();
                if (title && !/^Netflix$/i.test(title)) result.title = title.slice(0, 180);
            }
            if (!\#(includeDiagnostics)) return result;
            if (video) {
                result.width = String(video.videoWidth);
                result.height = String(video.videoHeight);
                result.dimensions = result.width + ' × ' + result.height;
            }
            for (const box of document.querySelectorAll('textarea')) {
                if (!visible(box) || !/^(Playing bitrate \(a\/v\):|Video Track: Codec:)/m.test(box.value)) continue;
                const rows = [];
                for (const line of box.value.split(/\r?\n/)) {
                    const track = line.match(/^(Audio|Video) Track:.*?Codec:\s*((?:audio|video)\/[\w.+-]+;\s*codecs=)"?([\w.-]+)/i);
                    if (track) {
                        const channels = line.match(/\bChannels:\s*(\d{1,2}(?:\.\d)?)\b/i);
                        rows.push(track[1] + ' Track: Codec: ' + track[2] + track[3] +
                            (channels ? ' Channels: ' + channels[1] : ''));
                    } else if (/^(?:Total (?:Dropped )?Frames:\s*\d+|Framerate:\s*\d+(?:\.\d+)?|Playing bitrate \(a\/v\):\s*\d+\s*\/\s*\d+(?:\s*\(\d+x\d+\))?|Rendering state:\s*(?:Playing|Paused|Buffering|Stopped|Ended))\s*$/.test(line)) {
                        rows.push(line);
                    } else {
                        const hdr = line.match(/^HDR support:\s*(true|false)\b/);
                        if (hdr) rows.push(hdr[0]);
                    }
                }
                result.report = rows.join('\n');
                break;
            }
            return result;
        })()
        """#
    }
}
