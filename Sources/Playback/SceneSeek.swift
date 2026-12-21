extension PlayerReadout {
    // Prefer Netflix's own timeline so the displayed progress and the stream
    // stay in sync. Only the player can fetch an unbuffered streaming segment.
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
        const interrupt = event => { if (event.isTrusted) listener.abort(); };
        for (const kind of ['keydown','pointerdown','click'])
            window.addEventListener(kind, interrupt, {capture:true,signal:listener.signal});
        try {
            const preferBuffer = typeof fallback !== "undefined" && fallback;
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
                (typeof replayToken === 'string' && (video.iNetflixReplay?.token !== replayToken || video.iNetflixReplay.interrupted)) ||
                playerObstructed())
                return false;
            const timeline = slider();
            if (timeline && !preferBuffer) {
                if (timeline.closest('[aria-disabled="true"],[inert],[disabled]')) return false;
                const rect = timeline.getBoundingClientRect();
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
            for (let i = 0; i < video.buffered.length; i++) {
                if (video.buffered.start(i) <= seconds && seconds < video.buffered.end(i)) {
                    video.currentTime = seconds;
                    return true;
                }
            }
            return false;
        } finally { listener.abort(); }
        """#
}
