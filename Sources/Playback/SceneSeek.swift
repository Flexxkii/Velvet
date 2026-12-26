extension PlayerReadout {
    package static let cancelSceneSeek = #"""
        if (location.origin === 'https://www.netflix.com' && location.pathname === expectedPath)
            document.velvetSceneSeek?.abort();
        """#

    package static let sceneSeek = #"""
        \#(player)
        \#(seekPosition)
        return await seekPosition(seconds, length, {
            fallback: typeof fallback !== 'undefined' && fallback,
            scrub: typeof scrub !== 'undefined' && scrub,
            replayToken: typeof replayToken === 'string' ? replayToken : null
        });
        """#

    // A native scrub, bookmark or relative skip owns the same operation from
    // timeline reveal through the last fallback step, even if the video changes.
    static let seekPosition = #"""
        const seekPosition = async (seconds, length, {forward, fallback, scrub, replayToken}) => {
            if (!video || location.pathname !== expectedPath || !Number.isFinite(length) ||
                !Number.isFinite(seconds) || seconds < 0 || seconds >= video.duration) return false;
            if (replayToken && (video.velvetReplay?.token !== replayToken || video.velvetReplay.interrupted))
                return false;
            document.velvetSceneSeek?.abort();
            if (!replayToken && video.velvetReplay) video.velvetReplay.interrupted = true;
            const listener = new AbortController();
            document.velvetSceneSeek = listener;
            const interrupt = event => { if (event.isTrusted) listener.abort(); };
            for (const kind of ['keydown','pointerdown','click'])
                window.addEventListener(kind, interrupt, {capture:true,signal:listener.signal});
            const relative = typeof forward === 'boolean';
            const valid = () => !listener.signal.aborted && document.velvetSceneSeek === listener &&
                currentPlayer(expectedPath) && !video.ended && !video.error && !playerObstructed() &&
                Number.isFinite(video.duration) && Math.abs(video.duration - length) <= 2 &&
                (!relative || !playerDisabled(skipButton(forward))) &&
                (!replayToken || (video.velvetReplay?.token === replayToken && !video.velvetReplay.interrupted));
            const failed = () => listener.signal.aborted ? 'interrupted' : false;
            try {
                if (blocked || !valid()) return failed();
                \#(stepSeek)
                const buffered = () => {
                    const ranges = video.buffered;
                    for (let i = 0; i < ranges.length; i++) {
                        if (ranges.start(i) <= seconds && seconds < ranges.end(i)) return true;
                    }
                    return false;
                };
                // A maximum value alone can describe volume or another setting.
                // Collapse a known timeline wrapper and its slider to one target.
                const slider = () => {
                    const containers = '[data-uia="timeline"],.watch-video--timeline,.watch-video--scrubber-container,.scrubber-bar';
                    const controls = '[role="slider"],input[type="range"]';
                    const matches = [...document.querySelectorAll(containers + ',' + controls)].filter(el => {
                        if (!visible(el) || el.getBoundingClientRect().width <= innerWidth * .4) return false;
                        const label = (el.getAttribute('aria-label') || '').trim();
                        if (/volume|speed|brightness/i.test(label)) return false;
                        return el.matches(containers) || /^(?:time(?:line)?|seek(?: time)?(?: scrubber)?|playback (?:time|position|progress)|time scrubber|scrubber)$/i.test(label);
                    });
                    const targets = matches.filter(el => !matches.some(child => child !== el && el.contains(child)));
                    return targets.length > 1 ? false : targets[0];
                };
                const preferBuffer = fallback || (!replayToken && buffered());
                if (!preferBuffer && slider() === undefined) {
                    const args = {key:'Tab',code:'Tab',keyCode:9,which:9,view:window,bubbles:true,cancelable:true};
                    for (const type of ['keydown','keyup']) {
                        if (!valid() || video.seeking) return failed();
                        video.dispatchEvent(new KeyboardEvent(type, args));
                    }
                    const deadline = performance.now() + 380;
                    while (performance.now() < deadline && slider() === undefined && valid())
                        await new Promise(resolve => setTimeout(resolve,35));
                }
                if (!valid() || video.seeking) return failed();
                const timeline = slider();
                if (timeline === false || playerDisabled(timeline)) return false;
                if (timeline && !preferBuffer) {
                    const rect = timeline.getBoundingClientRect();
                    // A tiny paused Mini Player rewind can land on the thumb.
                    const rewind = video.currentTime - seconds;
                    if (scrub && video.paused && rewind >= 1 && rewind <= 30 && rewind * rect.width / video.duration < 6) {
                        const reached = await stepSeek(seconds, () => valid() && video.paused &&
                            slider() === timeline && !playerDisabled(timeline));
                        return listener.signal.aborted ? 'interrupted' : reached;
                    }
                    const fraction = seconds / video.duration;
                    const x = rect.left + rect.width * (getComputedStyle(timeline).direction === 'rtl' ? 1 - fraction : fraction);
                    const y = rect.top + rect.height / 2;
                    const target = document.elementFromPoint(x,y);
                    if (!target || !timeline.contains(target) || target.closest('a') ||
                        (target.closest('button') && target.closest('button') !== timeline)) return false;
                    const control = target.closest('[role="slider"],input[type="range"]');
                    if (control && control !== timeline) return false;
                    for (const type of ['pointermove','mousemove','pointerdown','mousedown','pointerup','mouseup','click']) {
                        if (!valid() || slider() !== timeline || !timeline.contains(target) ||
                            playerDisabled(target) || document.elementFromPoint(x,y) !== target) return failed();
                        const EventType = type.startsWith('pointer') ? PointerEvent : MouseEvent;
                        target.dispatchEvent(new EventType(type, {clientX:x,clientY:y,view:window,button:0,
                            pointerType:'mouse',isPrimary:true,buttons:type.endsWith('down') ? 1 : 0,
                            bubbles:true,cancelable:true,composed:true}));
                    }
                    return true;
                }
                if (buffered()) {
                    video.currentTime = seconds;
                    return true;
                }
                // Only a missing timeline and an evicted segment authorize
                // replay steps. A rejected gesture must never turn into skips.
                if (!relative && !(replayToken && !fallback && !timeline)) return false;
                const reached = await stepSeek(seconds, () => {
                    if (!valid()) return false;
                    const current = slider();
                    return current !== false && !playerDisabled(current);
                });
                return listener.signal.aborted ? 'interrupted' : reached;
            } finally {
                listener.abort();
                if (playerDocument.velvetSceneSeek === listener) delete playerDocument.velvetSceneSeek;
            }
        };
        """#
}
