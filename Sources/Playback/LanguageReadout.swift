package enum LanguageReadout {
    private static let control = #"[data-uia="control-audio-subtitle"],button[aria-label="Audio & Subtitles" i],button[aria-label="Audio and Subtitles" i]"#

    // Taking over subtitles does not cancel the user's repeatable time range.
    private static let manualSubtitles = #"""
        if (video.velvetReplay) delete video.velvetReplay.captions;
        delete video.velvetMuteCaptions;
        if (video.muted || video.volume === 0) video.velvetManualMutePath = location.pathname;
        """#

    private static let trackRows = #"""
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
        const selectedRow = kind => {
            const active = rows(kind).filter(checked);
            return active.length === 1 && enabled(active[0]) ? active[0] : null;
        };
        """#

    // The viewer may already have chosen a track during the initial pause,
    // before the first playing sample. Keep that fact on this video only.
    package static let manualChoices = #"""
        ;(() => {
            if (location.origin !== 'https://www.netflix.com') return;
            window.addEventListener('volumechange', event => {
                const video = event.target;
                if (video instanceof HTMLVideoElement && !video.muted && video.volume > 0)
                    delete video.velvetManualMutePath;
            }, true);
            window.addEventListener('click', event => {
                if (!event.isTrusted || !/^\/watch\/\d+$/.test(location.pathname)) return;
                const target = event.target;
                const control = target.closest?.('\#(control)');
                if (!control && !target.closest?.('[data-uia^="audio-item-"],[data-uia^="subtitle-item-"],' +
                    'button,li,[role="menuitemradio"],[role="radio"],[role="option"],[aria-checked],[aria-selected]')) return;
                \#(PlayerReadout.player)
                const path = location.pathname;
                if (!currentPlayer(path) || blocked || playerDisabled(target)) return;
                if (control) { video.velvetManualLanguagePath = path; return; }
                \#(trackRows)
                const subtitle = available('subtitle').find(row => row.contains(target));
                const row = subtitle || available('audio').find(row => row.contains(target));
                if (!row || !visible(row)) return;
                // A captured click precedes Netflix's handler. A checked row
                // can be explicitly reselected, but a different row must first
                // become the unique selection. Never reopen the viewer's menu.
                const request = {};
                video.velvetLanguageRequest = request;
                const deadline = performance.now() + 500;
                const verify = () => {
                    if (video.velvetLanguageRequest !== request || !currentPlayer(path) ||
                        playerObstructed() || !enabled(row)) return;
                    if (selectedRow(subtitle ? 'subtitle' : 'audio') !== row) {
                        if (performance.now() < deadline) setTimeout(verify, 35);
                        return;
                    }
                    video.velvetManualLanguagePath = path;
                    if (subtitle) {
                        \#(manualSubtitles)
                    }
                };
                verify();
            }, true);
        })();
        """#

    // All interaction stays in the isolated client world. Only use the same
    // controls the viewer can see, and let Netflix manage track changes.
    package static let command = #"""
        \#(PlayerReadout.player)
        if (!currentPlayer(expectedPath) || video.ended) return false;
        if (blocked) return action === 'muteStart' || action === 'muteEnd' ? 'busy' : false;
        if (action === 'restore' && video.velvetManualLanguagePath === expectedPath) return false;
        const muting = action === 'muteStart' || action === 'muteEnd';
        const replaying = action === 'replayStart' || action === 'replayEnd';
        const temporary = muting || replaying;
        const muted = () => video.muted || video.volume === 0;
        const replay = video.velvetReplay;
        if (replaying && (!replay || replay.token !== replayToken || replay.path !== expectedPath)) return false;
        if (action === 'muteStart') {
            if (!muted() || video.velvetManualMutePath === expectedPath) return false;
            if (replay?.path === expectedPath && !replay.started) return 'busy';
            video.velvetMuteCaptions = {token: captionToken, path: expectedPath};
        }
        const mute = video.velvetMuteCaptions;
        if (muting && (!mute || mute.token !== captionToken || mute.path !== expectedPath)) return 'changed';
        if (action === 'muteEnd' && replay?.path === expectedPath) return 'busy';

        const request = {};
        video.velvetLanguageRequest = request;
        const listener = new AbortController();
        const interrupt = event => { if (event.isTrusted) listener.abort(); };
        for (const kind of ['keydown', 'pointerdown', 'click']) {
            window.addEventListener(kind, interrupt, {capture: true, signal: listener.signal});
        }
        const active = () => !listener.signal.aborted && video.velvetLanguageRequest === request &&
            currentPlayer(expectedPath) &&
            !video.ended && !video.error && !video.seeking && (action !== 'restore' || !video.paused) &&
            (!replaying || video.velvetReplay === replay) &&
            (!muting || video.velvetMuteCaptions === mute) && !playerObstructed();
        \#(trackRows)
        const selected = kind => {
            const row = selectedRow(kind);
            return row ? label(row) : '';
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
        // Off or a fallback can mount before the preferred track. Give the
        // highest priority request one bounded wait, then use the live rows.
        const named = value => value && (items => action === 'apply' ?
            items.find(row => label(row) === value) : match(items, value));
        const resolveTrack = async (options, ...choices) => {
            const requested = choices.filter(Boolean);
            if (!requested.length) return;
            await waitFor(() => requested[0](options()), 500);
            if (!active()) return;
            const items = options();
            for (const choose of requested) {
                const item = choose(items);
                if (item) return item;
            }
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
            const prefs = action !== 'apply' && typeof preferences === 'object' && preferences ? preferences : {};
            let wantedAudio = '', wantedSubtitles = '';
            const choosing = action === 'restore' || action === 'apply';
            if (choosing) {
                const item = await resolveTrack(() => available('audio'),
                    named(prefs.seriesAudio),
                    prefs.original && (items => items.find(row => original.test(name(row)) && !/ [-–—] /.test(name(row)))),
                    named(audio), named(prefs.fallbackAudio));
                wantedAudio = await select('audio', item);
            }
            // Netflix can mount a second column later, including after an
            // audio choice closes and reopens the menu. Never retry a click.
            if (temporary || action === 'toggle') {
                if (!await waitFor(() => selected('subtitle'), 500) && temporary) return false;
            }
            if (!active() || !open()) return false;
            if (action === 'toggle' || temporary) {
                const isOff = row => /^(off|uit|aus|désactivé|desactivado|desativado|disattivati|kapalı)$/.test(name(row));
                const off = available('subtitle').find(isOff);
                const current = selected('subtitle');
                if (!off || !current) { leaveOpen = !temporary; return false; }
                const owner = muting ? mute : replay;
                if (action === 'replayEnd' || action === 'muteEnd') {
                    if (muting && muted() && !releaseWhileMuted) return 'busy';
                    if (current !== owner.captions?.temporary || label(off) !== owner.captions.previous) return 'changed';
                    const target = await select('subtitle', off);
                    return active() && target === owner.captions?.previous && selected('subtitle') === target;
                }
                if (muting && !muted()) return false;
                if (temporary && current !== label(off)) {
                    // Whichever starts first, only one action owns restoration.
                    // Keep the track until both replay and mute have ended.
                    if (replaying && mute?.path === expectedPath && mute.captions?.temporary === current) return 'shared';
                    if (muting && replay?.path === expectedPath && replay.captions?.temporary === current &&
                        replay.captions.previous === label(off)) {
                        mute.captions = replay.captions;
                        delete replay.captions;
                        return 'temporary';
                    }
                    return 'on';
                }
                let item = off;
                if (current === label(off)) {
                    const last = video.velvetLastSubtitle;
                    item = await resolveTrack(() => available('subtitle').filter(row => !isOff(row)),
                        named(last?.path === expectedPath ? last.name : ''), named(prefs.seriesSubtitles),
                        named(subtitles), named(prefs.fallbackSubtitles), items => items[0]);
                    if (selected('subtitle') !== current || (muting && !muted())) return false;
                } else {
                    video.velvetLastSubtitle = {path: expectedPath, name: current};
                }
                wantedSubtitles = await select('subtitle', item);
                if (temporary) {
                    if (!active() || !wantedSubtitles || selected('subtitle') !== wantedSubtitles) return false;
                    owner.captions = {previous: current, temporary: wantedSubtitles};
                    return 'temporary';
                }
            } else if (choosing) {
                const item = await resolveTrack(() => available('subtitle'),
                    named(prefs.seriesSubtitles), named(subtitles), named(prefs.fallbackSubtitles));
                wantedSubtitles = await select('subtitle', item);
            }
            if (!active() || !open()) return false;
            const currentAudio = selected('audio'), currentSubtitles = selected('subtitle');
            // Disabled, missing and ignored options leave temporary ownership
            // intact. Explicitly confirming the same subtitle still counts.
            if ((action === 'toggle' || action === 'apply') && wantedSubtitles && wantedSubtitles === currentSubtitles) {
                \#(manualSubtitles)
            }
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
            if (muting && video.velvetMuteCaptions === mute &&
                (!mute.captions || (action === 'muteEnd' && !alreadyOpen && (!muted() || releaseWhileMuted))))
                delete video.velvetMuteCaptions;
            listener.abort();
        }
        """#
}
