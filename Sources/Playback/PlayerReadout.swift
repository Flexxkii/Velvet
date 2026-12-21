package enum PlayerReadout {
    // Shared by measurements and explicit transport commands. Never target a
    // catalogue preview, an offscreen preload or controls on a different site.
    private static let player = #"""
        if (location.origin !== 'https://www.netflix.com' || !/^\/watch\/\d+$/.test(location.pathname)) return {};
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
        const candidates = [...document.querySelectorAll('video')].filter(v => v instanceof HTMLVideoElement && visible(v));
        const video = candidates.find(v => v.videoWidth && v.videoHeight);
        const pending = !video && candidates.find(v => !v.paused || v.networkState === HTMLMediaElement.NETWORK_LOADING);
        const blocked = video?.seeking || video?.error || pending?.error ||
            [...document.querySelectorAll('[role="dialog"], [role="alertdialog"], [data-uia="player-error"]')].some(visible);
        """#

    // Passed to callAsyncJavaScript with arguments rather than interpolating
    // user or page data. Use Netflix's own button whenever it is available.
    package static let transport = #"""
        \#(player)
        if (!video || location.pathname !== expectedPath || !['play','pause','toggle'].includes(action)) return false;
        const play = action === 'toggle' ? video.paused : action === 'play';
        if (play !== video.paused) return true;
        const button = document.querySelector(play ? '[data-uia="control-play-pause-play"]'
                                                    : '[data-uia="control-play-pause-pause"]');
        const disabled = button?.disabled || button?.getAttribute('aria-disabled') === 'true';
        if (play && (blocked || disabled)) return false;
        if (button && visible(button) && !disabled && !blocked) button.click();
        else if (play) await video.play();
        else video.pause();
        return true;
        """#

    // Only public title, timeline and visible measurements leave the page.
    package static func script(includeDiagnostics: Bool, includeSession: Bool = false) -> String {
        #"""
        (() => {
            \#(player)
            const result = {};
            if (video) {
                result.state = video.ended ? 'Ended' : video.paused ? 'Paused' :
                    video.readyState < HTMLMediaElement.HAVE_FUTURE_DATA ? 'Buffering' : 'Playing';
            }
            if (\#(includeSession)) {
                if (video) {
                    result.position = String(video.currentTime);
                    if (Number.isFinite(video.duration)) result.duration = String(video.duration);
                    result.rate = String(video.playbackRate);
                }
                if (blocked) result.blocked = '1';
                else if (pending || !document.querySelector('[data-uia^="control-play-pause"], [data-uia="controls-standard"]'))
                    result.startupPending = '1';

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
