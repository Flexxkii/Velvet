extension PlayerReadout {
    package static let cancelSceneSeek = #"""
        \#(player)
        if (location.pathname === expectedPath) video?.velvetSceneSeek?.abort();
        """#

    // An exact buffered position avoids rounding short jumps to the same
    // timeline pixel. Only Netflix can fetch an unbuffered segment.
    package static let sceneSeek = #"""
        \#(player)
        if (!video || blocked || video.ended || location.pathname !== expectedPath ||
            !Number.isFinite(video.duration) || Math.abs(video.duration - length) > 2 ||
            !Number.isFinite(seconds) || seconds < 0 || seconds >= video.duration) return false;
        const slider = () => {
            const controls = '[role="slider"][aria-label*="time" i],[role="slider"][aria-valuemax],input[type="range"][aria-label*="time" i]';
            const containers = '[data-uia="timeline"],.watch-video--timeline,.watch-video--scrubber-container,.scrubber-bar';
            const usable = el => visible(el) && el.getBoundingClientRect().width > innerWidth * .4;
            return [...document.querySelectorAll(controls)].find(usable) ||
                [...document.querySelectorAll(containers)].find(usable);
        };
        const listener = new AbortController();
        // A second native scrub does not generate a trusted page event.
        // It must supersede any older wait for Netflix's controls.
        video.velvetSceneSeek?.abort();
        video.velvetSceneSeek = listener;
        const interrupt = event => { if (event.isTrusted) listener.abort(); };
        for (const kind of ['keydown','pointerdown','click'])
            window.addEventListener(kind, interrupt, {capture:true,signal:listener.signal});
        try {
            const buffered = () => {
                const ranges = video.buffered;
                for (let i = 0; i < ranges.length; i++) {
                    if (ranges.start(i) <= seconds && seconds < ranges.end(i)) return true;
                }
                return false;
            };
            const preferBuffer = (typeof fallback !== 'undefined' && fallback) ||
                (typeof replayToken !== 'string' && buffered());
            if (!preferBuffer && !slider()) {
                const args = {key:'Tab',code:'Tab',keyCode:9,which:9,view:window,bubbles:true,cancelable:true};
                for (const type of ['keydown','keyup']) video.dispatchEvent(new KeyboardEvent(type, args));
                const deadline = performance.now() + 380;
                while (performance.now() < deadline && !slider() && !listener.signal.aborted)
                    await new Promise(resolve => setTimeout(resolve,35));
            }
            if (listener.signal.aborted) return 'interrupted';
            if (!video.isConnected || !visible(video) || video.ended ||
                video.error || video.seeking || location.pathname !== expectedPath ||
                !Number.isFinite(video.duration) || Math.abs(video.duration - length) > 2 ||
                (typeof replayToken === 'string' && (video.velvetReplay?.token !== replayToken || video.velvetReplay.interrupted)) ||
                playerObstructed())
                return false;
            const timeline = slider();
            if (timeline?.closest('[aria-disabled="true"],[inert],[disabled]')) return false;
            if (timeline && !preferBuffer) {
                const rect = timeline.getBoundingClientRect();
                // In Mini Player a short rewind can land on the scrubber thumb.
                // Step back through Netflix's controls, then refine inside the
                // newly buffered data. Leave long jumps and playing video alone.
                const rewind = video.currentTime - seconds;
                if (typeof scrub !== 'undefined' && scrub && video.paused &&
                    rewind >= 1 && rewind <= 30 && rewind * rect.width / video.duration < 6) {
                    \#(stepSeek)
                    const reached = await stepSeek(seconds, () => !listener.signal.aborted && video.paused);
                    return listener.signal.aborted ? 'interrupted' : reached;
                }
                const fraction = seconds / video.duration;
                const x = rect.left + rect.width * (getComputedStyle(timeline).direction === 'rtl' ? 1 - fraction : fraction);
                const y = rect.top + rect.height / 2;
                const target = document.elementFromPoint(x,y);
                if (!target || !timeline.contains(target) || target.closest('a') ||
                    (target.closest('button') && target.closest('button') !== timeline)) return false;
                const events = ['pointermove','mousemove','pointerdown','mousedown','pointerup','mouseup','click'];
                for (const type of events) {
                    const EventType = type.startsWith('pointer') ? PointerEvent : MouseEvent;
                    target.dispatchEvent(new EventType(type, {clientX:x,clientY:y,view:window,button:0,
                        pointerType:'mouse',isPrimary:true,buttons:type.endsWith('down') ? 1 : 0,
                        bubbles:true,cancelable:true,composed:true}));
                }
                return true;
            }
            if (!buffered()) return false;
            video.currentTime = seconds;
            return true;
        } finally {
            listener.abort();
            if (video.velvetSceneSeek === listener) delete video.velvetSceneSeek;
        }
        """#
}
