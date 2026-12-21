package enum LanguageReadout {
    private static let control = #"[data-uia="control-audio-subtitle"],button[aria-label="Audio & Subtitles" i],button[aria-label="Audio and Subtitles" i]"#

    // The viewer may already have chosen a track during the initial pause,
    // before the first playing sample. Keep that fact on this video only.
    package static let manualChoices = #"""
        ;(() => {
            if (location.origin !== 'https://www.netflix.com') return;
            window.addEventListener('volumechange', event => {
                const video = event.target;
                if (video instanceof HTMLVideoElement && !video.muted && video.volume > 0)
                    delete video.iNetflixManualMutePath;
            }, true);
            window.addEventListener('click', event => {
                if (!event.isTrusted || !/^\/watch\/\d+$/.test(location.pathname)) return;
                const target = event.target;
                const track = target.closest?.('[data-uia^="audio-item-"],[data-uia^="subtitle-item-"]') ||
                    [...document.querySelectorAll('h3')].some(h =>
                        /^(audio|subtitles)$/i.test(h.innerText.trim()) && h.nextElementSibling?.contains(target));
                if (!track && !target.closest?.('\#(control)')) return;
                \#(PlayerReadout.player)
                if (video) video.iNetflixManualLanguagePath = location.pathname;
                if (video && track) {
                    delete video.iNetflixReplay;
                    delete video.iNetflixMuteCaptions;
                    if (video.muted || video.volume === 0) video.iNetflixManualMutePath = location.pathname;
                }
            }, true);
        })();
        """#

    // All interaction stays in the isolated client world. Only use the same
    // controls the viewer can see, and let Netflix manage track changes.
    package static let command = #"""
        \#(PlayerReadout.player)
        if (!video || video.ended || location.pathname !== expectedPath) return false;
        if (blocked) return action === 'muteStart' || action === 'muteEnd' ? 'busy' : false;
        if (action === 'restore' && video.iNetflixManualLanguagePath === expectedPath) return false;
        const muting = action === 'muteStart' || action === 'muteEnd';
        const replaying = action === 'replayStart' || action === 'replayEnd';
        const temporary = muting || replaying;
        const muted = () => video.muted || video.volume === 0;
        const replay = video.iNetflixReplay;
        if (replaying && (!replay || replay.token !== replayToken || replay.path !== expectedPath)) return false;
        if (action === 'muteStart') {
            if (!muted() || video.iNetflixManualMutePath === expectedPath) return false;
            if (replay && !replay.temporary) return 'busy';
            video.iNetflixMuteCaptions = {token: captionToken, path: expectedPath};
        }
        const mute = video.iNetflixMuteCaptions;
        if (muting && (!mute || mute.token !== captionToken || mute.path !== expectedPath)) return 'changed';
        if (action === 'toggle' || (action === 'apply' && subtitles)) {
            delete video.iNetflixReplay;
            delete video.iNetflixMuteCaptions;
            if (muted()) video.iNetflixManualMutePath = location.pathname;
        }

        const request = {};
        video.iNetflixLanguageRequest = request;
        const listener = new AbortController();
        const interrupt = event => { if (event.isTrusted) listener.abort(); };
        for (const kind of ['keydown', 'pointerdown', 'click']) {
            window.addEventListener(kind, interrupt, {capture: true, signal: listener.signal});
        }
        const active = () => !listener.signal.aborted && video.iNetflixLanguageRequest === request &&
            location.pathname === expectedPath && video.isConnected && visible(video) &&
            !video.ended && !video.error && !video.seeking && (action !== 'restore' || !video.paused) &&
            (!replaying || video.iNetflixReplay === replay) &&
            (!muting || video.iNetflixMuteCaptions === mute) && !playerObstructed();
        const shown = selector => [...document.querySelectorAll(selector)].filter(visible);
        // Netflix's open lists scroll independently. The selected language
        // can be outside the viewport while a window resize is settling.
        const rendered = node => {
            if (!node?.isConnected || !node.getClientRects().length ||
                getComputedStyle(node).visibility !== 'visible') return false;
            for (let parent = node; parent; parent = parent.parentElement) {
                if (getComputedStyle(parent).opacity === '0') return false;
            }
            return true;
        };
        const enabled = node => rendered(node) &&
            !node.closest(':disabled,[disabled],[inert],[aria-disabled="true"],[aria-hidden="true"]') &&
            getComputedStyle(node).pointerEvents !== 'none';
        const usable = node => {
            if (!enabled(node) || !visible(node)) return false;
            // A scrolled list can contain a laid-out row clipped behind another control.
            const rect = node.getBoundingClientRect();
            return node.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
        };
        const clean = text => text.normalize().trim().replace(/\s+/g, ' ').toLowerCase();
        const label = node => (node.innerText || node.getAttribute('aria-label') || '').trim().replace(/\s+/g, ' ');
        const name = node => clean(label(node));
        const button = () => shown('\#(control)')[0];
        const rows = kind => {
            const items = [...document.querySelectorAll('[data-uia^="' + kind + '-item-"]')].filter(rendered);
            if (items.some(visible)) return items;
            // Also support the two visible, headed lists in the player menu.
            const title = kind === 'audio' ? 'audio' : 'subtitles';
            const headings = shown('h3');
            const heading = headings.find(h => name(h) === title);
            if (!heading || !headings.some(h => name(h) === (kind === 'audio' ? 'subtitles' : 'audio'))) return [];
            const list = heading.nextElementSibling;
            if (!list) return [];
            const entries = [...list.querySelectorAll('[role="menuitemradio"],[role="radio"],[role="option"],li')];
            const options = (entries.length ? entries : [...list.children]).filter(rendered);
            return options.some(visible) ? options : [];
        };
        const open = () => rows('subtitle').length > 0 || rows('audio').length > 0;
        const checked = node => node.matches('[aria-checked="true"],[aria-selected="true"],[aria-current="true"],.selected,.track-list-item-selected') ||
            [...node.querySelectorAll('[data-icon*="checkmark" i],[data-uia*="checkmark" i],svg[aria-label="Selected" i]')].some(rendered);
        const available = kind => rows(kind).filter(row => enabled(row) && label(row) && label(row).length <= 120);
        const selected = kind => {
            const active = rows(kind).filter(checked);
            return active.length === 1 && enabled(active[0]) ? label(active[0]) : '';
        };
        const original = /\[(?:original|origineel|originale|orijinal|oryginalny|originalversion|オリジナル)\]/i;
        const match = (items, value) => {
            if (!value) return;
            const target = clean(value);
            const plain = node => name(node).replace(original, '').trim()
                .replace(/(\s+(\[cc\]|\(cc\)|\(5\.1\)|\(atmos\)))+$/i, '');
            return items.find(node => name(node) === target) || items.find(node => plain(node) === target);
        };
        const waitFor = async (test, limit = 400) => {
            const deadline = performance.now() + limit;
            while (active() && !test() && performance.now() < deadline)
                await new Promise(resolve => setTimeout(resolve, 35));
            return active() && !!test();
        };
        const key = (node, key, keyCode) => {
            for (const kind of ['keydown', 'keyup']) node.dispatchEvent(new KeyboardEvent(kind,
                {key, code: key, keyCode, which: keyCode, bubbles: true, cancelable: true, view: window}));
        };
        const reveal = async () => {
            if (open()) return true;
            if (!button()) key(video, 'Tab', 9);
            if (!await waitFor(button)) return false;
            const control = button();
            if (!usable(control)) return false;
            control.dispatchEvent(new MouseEvent('mouseover', {bubbles: true, view: window}));
            if (await waitFor(open, 250)) return true;
            if (!active() || !usable(control)) return false;
            if (control.getAttribute('aria-expanded') !== 'true') control.click();
            return await waitFor(open);
        };

        const select = async (kind, item) => {
            if (!item || !active()) return '';
            const target = label(item);
            if (selected(kind) === target) return target;
            if (!usable(item)) item.scrollIntoView({block:'nearest', behavior:'instant'});
            if (!usable(item) || !active() || checked(item)) return '';
            item.click();
            // The Netflix menu may close after a choice. Re-read the current
            // selection from the player, never infer success from the click.
            await waitFor(() => !open() || selected(kind) === target);
            if (active() && !open() && await reveal()) await waitFor(() => selected(kind) === target);
            return target;
        };

        const alreadyOpen = open();
        let leaveOpen = false;
        try {
            if (muting && alreadyOpen) return 'busy';
            if (action === 'replayEnd' && alreadyOpen) return 'waiting';
            if (!active() || ((action === 'restore' || replaying) && alreadyOpen)) return false;
            if (!await reveal() || !active()) return false;
            if (action === 'menu') { leaveOpen = true; return true; }
            // Allow the two columns and their checkmarks to finish mounting.
            // Never change a selection while waiting for the initial read.
            if (action === 'list') {
                await waitFor(() => selected('audio') && selected('subtitle'), 500);
                if (!active() || !open()) return false;
            }
            if (temporary && !await waitFor(() => selected('subtitle'), 500)) return false;
            const prefs = typeof preferences === 'object' ? preferences : {};
            let wantedAudio = '', wantedSubtitles = '';
            if (action === 'restore' || action === 'apply') {
                const items = available('audio');
                const item = action === 'apply' ? items.find(row => label(row) === audio) :
                    match(items, prefs.seriesAudio) ||
                    (prefs.original && items.find(row => original.test(name(row)) && !/ [-–—] /.test(name(row)))) ||
                    match(items, audio) || match(items, prefs.fallbackAudio);
                wantedAudio = await select('audio', item);
            }
            if (!active() || !open()) return false;
            const items = available('subtitle');
            if (action === 'toggle' || temporary) {
                const off = items.find(row => /^(off|uit|aus|désactivé|desactivado|desativado|disattivati|kapalı)$/.test(name(row)));
                const current = selected('subtitle');
                if (!off || !current) { leaveOpen = !temporary; return false; }
                const owner = muting ? mute : replay;
                if (action === 'replayEnd' || action === 'muteEnd') {
                    if (muting && muted() && !releaseWhileMuted) return 'busy';
                    if (current !== owner.temporary || label(off) !== owner.previous) return 'changed';
                    const target = await select('subtitle', off);
                    return active() && target === owner.previous && selected('subtitle') === target;
                }
                if (muting && !muted()) return false;
                if (temporary && current !== label(off)) {
                    // Whichever starts first, only one action owns restoration.
                    // Keep the track until both replay and mute have ended.
                    if (replaying && mute?.path === expectedPath && mute.temporary === current) return 'shared';
                    if (muting && replay?.path === expectedPath && replay.temporary === current &&
                        replay.previous === label(off)) {
                        mute.previous = replay.previous;
                        mute.temporary = current;
                        delete video.iNetflixReplay;
                        return 'temporary';
                    }
                    return 'on';
                }
                let item = off;
                if (current === label(off)) {
                    const options = items.filter(row => row !== off);
                    const last = video.iNetflixLastSubtitle;
                    item = match(options, last?.path === expectedPath ? last.name : '') ||
                        match(options, prefs.seriesSubtitles) || match(options, subtitles) ||
                        match(options, prefs.fallbackSubtitles) || options[0];
                } else {
                    video.iNetflixLastSubtitle = {path: expectedPath, name: current};
                }
                wantedSubtitles = await select('subtitle', item);
                if (temporary) {
                    if (!active() || !wantedSubtitles || selected('subtitle') !== wantedSubtitles) return false;
                    owner.previous = current;
                    owner.temporary = wantedSubtitles;
                    return 'temporary';
                }
            } else if (action === 'restore' || action === 'apply') {
                const item = action === 'apply' ? items.find(row => label(row) === subtitles) :
                    match(items, prefs.seriesSubtitles) || match(items, subtitles) || match(items, prefs.fallbackSubtitles);
                wantedSubtitles = await select('subtitle', item);
            }
            if (!active() || !open()) return false;
            const currentAudio = selected('audio'), currentSubtitles = selected('subtitle');
            return {
                audio: [...new Set(available('audio').map(label))],
                subtitles: [...new Set(available('subtitle').map(label))],
                currentAudio, currentSubtitles,
                verifiedAudio: wantedAudio === currentAudio ? currentAudio : '',
                verifiedSubtitles: wantedSubtitles === currentSubtitles ? currentSubtitles : ''
            };
        } finally {
            if (!alreadyOpen && !leaveOpen && active() && open()) {
                const control = button();
                if (usable(control)) {
                    control.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: video, view: window}));
                    if (open() && active() && !document.fullscreenElement) key(control, 'Escape', 27);
                }
            }
            if (muting && video.iNetflixMuteCaptions === mute &&
                (!mute.temporary || (action === 'muteEnd' && !alreadyOpen && (!muted() || releaseWhileMuted))))
                delete video.iNetflixMuteCaptions;
            listener.abort();
        }
        """#
}
