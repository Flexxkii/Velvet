package enum SmartReplayReadout {
    // Capture the exact playhead at the command, rather than the last sample.
    // The isolated-world marker binds all later work to this video and request.
    package static let start = #"""
        \#(PlayerReadout.player)
        if (!currentPlayer(expectedPath) || blocked || video.ended ||
            !Number.isFinite(video.duration) || !Number.isFinite(video.currentTime) || video.currentTime < 1)
            return false;
        const repeating = typeof repeatSegment !== 'undefined' && repeatSegment;
        const previous = video.velvetReplay;
        if (repeating && (!previous || previous.token !== replayToken || previous.path !== expectedPath ||
            video.currentTime < previous.start - 2 || video.currentTime >= previous.end)) return false;
        const end = repeating ? previous.end : video.currentTime;
        const interval = typeof replayInterval === 'number' && [5,10,15,30].includes(replayInterval)
            ? replayInterval : 15;
        const start = repeating ? previous.start : Math.max(0, end - interval);
        const paused = video.paused;
        const replay = repeating ? previous : {token: replayToken, path: expectedPath, start, end};
        replay.interrupted = false;
        video.velvetReplay = replay;
        video.velvetLanguageRequest = null;
        const listener = new AbortController();
        const interrupt = event => { if (event.isTrusted) listener.abort(); };
        for (const kind of ['keydown', 'pointerdown', 'click'])
            window.addEventListener(kind, interrupt, {capture: true, signal: listener.signal});
        const current = () => !listener.signal.aborted && !replay.interrupted && video.velvetReplay === replay &&
            currentPlayer(expectedPath) &&
            !video.error && !video.ended && !playerObstructed();
        const ready = async (test, timeout = 4000) => {
            const deadline = performance.now() + timeout;
            while (current() && !test() && performance.now() < deadline)
                await new Promise(resolve => setTimeout(resolve, 50));
            return current() && test();
        };
        try {
            \#(PlayerReadout.seekPosition)
            const length = video.duration;
            const reached = () => !video.seeking && Math.abs(video.currentTime - start) < 2 &&
                video.currentTime < end - 0.25;
            const requested = await seekPosition(start, length, {replayToken});
            if (!current() || requested === 'interrupted') return false;
            if (requested !== true) return 'timeline';
            if (!await ready(reached, 1500)) {
                if (!current()) return false;
                if (!video.seeking && (repeating || video.currentTime >= end - 0.25)) {
                    // A confirmed request can be slow to settle. Retry only
                    // inside the buffer, never with a second series of skips.
                    const buffered = await seekPosition(start, length, {replayToken, fallback:true});
                    if (buffered === 'interrupted' || !current()) return false;
                }
                if (!await ready(reached)) return 'position';
            }
            if (paused && video.paused) {
                const play = async action => {
                    \#(PlayerReadout.perform)
                };
                if (!await play('play') || !await ready(() => !video.paused)) return 'paused';
            }
            if (!current() || video.paused) return 'paused';
            // Repeat the same segment without changing subtitle ownership.
            if (repeating) return {start, end, captions:'repeat'};
            const captions = async action => {
                \#(LanguageReadout.command)
            };
            const result = await captions('replayStart');
            if (video.velvetReplay !== replay || location.pathname !== expectedPath) return false;
            replay.started = true;
            return {start, end, captions: result || 'unavailable'};
        } finally {
            listener.abort();
            if (video.velvetReplay === replay && !replay.started && !replay.captions) delete video.velvetReplay;
        }
        """#

    package static let finish = #"""
        \#(PlayerReadout.player)
        const replay = video?.velvetReplay;
        if (!replay || replay.token !== replayToken || location.pathname !== expectedPath) return 'changed';
        if (blocked || !video.ended && video.currentTime >= replay.start - 2 && video.currentTime < replay.end)
            return 'waiting';
        const restore = async action => {
            \#(LanguageReadout.command)
        };
        let result;
        try {
            if (!replay.captions) return 'changed';
            result = await restore('replayEnd');
            return result;
        } finally {
            if (result !== 'waiting' && video.velvetReplay === replay) delete video.velvetReplay;
        }
        """#

    // A native pause must stop delayed play without forfeiting a temporary
    // subtitle selection that's already been applied.
    package static let interrupt = #"""
        \#(PlayerReadout.player)
        if (location.pathname === expectedPath && video?.velvetReplay?.token === replayToken)
            video.velvetReplay.interrupted = true;
        """#

    package static let cancel = #"""
        \#(PlayerReadout.player)
        if (location.pathname === expectedPath && video?.velvetReplay?.token === replayToken)
            delete video.velvetReplay;
        """#
}
