package enum SmartReplayReadout {
    // Capture the exact playhead at the command, rather than the last sample.
    // The isolated-world marker binds all later work to this video and request.
    package static let start = #"""
        \#(PlayerReadout.player)
        if (!video || blocked || video.ended || location.pathname !== expectedPath ||
            !Number.isFinite(video.duration) || !Number.isFinite(video.currentTime) || video.currentTime < 1)
            return false;
        const repeating = typeof repeatSegment !== 'undefined' && repeatSegment;
        const previous = video.iNetflixReplay;
        if (repeating && (!previous || previous.token !== replayToken || previous.path !== expectedPath ||
            video.currentTime < previous.start - 2 || video.currentTime >= previous.end)) return false;
        const end = repeating ? previous.end : video.currentTime;
        const interval = typeof replayInterval === 'number' && [5,10,15,30].includes(replayInterval)
            ? replayInterval : 15;
        const start = repeating ? previous.start : Math.max(0, end - interval);
        const paused = video.paused;
        const replay = repeating ? previous : {token: replayToken, path: expectedPath, start, end};
        replay.interrupted = false;
        video.iNetflixReplay = replay;
        video.iNetflixLanguageRequest = null;
        const listener = new AbortController();
        const interrupt = event => { if (event.isTrusted) listener.abort(); };
        for (const kind of ['keydown', 'pointerdown', 'click'])
            window.addEventListener(kind, interrupt, {capture: true, signal: listener.signal});
        const current = () => !listener.signal.aborted && !replay.interrupted && video.iNetflixReplay === replay &&
            video.isConnected && visible(video) && location.pathname === expectedPath &&
            !video.error && !video.ended && !playerObstructed();
        const ready = async (test, timeout = 4000) => {
            const deadline = performance.now() + timeout;
            while (current() && !test() && performance.now() < deadline)
                await new Promise(resolve => setTimeout(resolve, 50));
            return current() && test();
        };
        try {
            \#(PlayerReadout.stepSeek)
            // Match the native scrubber. Give the player first chance to load
            // the segment. Never apply a second relative skip after a delay.
            const seek = async (seconds, length, fallback) => {
                \#(PlayerReadout.sceneSeek)
            };
            const reached = () => !video.seeking && Math.abs(video.currentTime - start) < 2 &&
                video.currentTime < end - 0.25;
            const requested = await seek(start, video.duration, false);
            if (!current() || requested === 'interrupted') return false;
            if (!await ready(reached, requested === true ? 1500 : 350)) {
                if (!current()) return false;
                if (!video.seeking && (repeating || video.currentTime >= end - 0.25)) {
                    const buffered = await seek(start, video.duration, true);
                    if (buffered !== true && requested !== true && !await stepSeek(start, current)) return 'timeline';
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
            if (video.iNetflixReplay !== replay || location.pathname !== expectedPath) return false;
            replay.started = true;
            return {start, end, captions: result || 'unavailable'};
        } finally {
            listener.abort();
            if (video.iNetflixReplay === replay && !replay.started && !replay.temporary) delete video.iNetflixReplay;
        }
        """#

    package static let finish = #"""
        \#(PlayerReadout.player)
        const replay = video?.iNetflixReplay;
        if (!replay || replay.token !== replayToken || location.pathname !== expectedPath) return 'changed';
        if (blocked || !video.ended && video.currentTime >= replay.start - 2 && video.currentTime < replay.end)
            return 'waiting';
        const restore = async action => {
            \#(LanguageReadout.command)
        };
        let result;
        try {
            if (!replay.temporary) return 'changed';
            result = await restore('replayEnd');
            return result;
        } finally {
            if (result !== 'waiting' && video.iNetflixReplay === replay) delete video.iNetflixReplay;
        }
        """#

    // A native pause must stop delayed play without forfeiting a temporary
    // subtitle selection that's already been applied.
    package static let interrupt = #"""
        \#(PlayerReadout.player)
        if (location.pathname === expectedPath && video?.iNetflixReplay?.token === replayToken)
            video.iNetflixReplay.interrupted = true;
        """#

    package static let cancel = #"""
        \#(PlayerReadout.player)
        if (location.pathname === expectedPath && video?.iNetflixReplay?.token === replayToken)
            delete video.iNetflixReplay;
        """#
}
