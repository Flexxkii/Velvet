package enum LanguageReadout {
    private static let control = #"[data-uia="control-audio-subtitle"],button[aria-label="Audio & Subtitles" i],button[aria-label="Audio and Subtitles" i]"#

    // The viewer may already have chosen a track during the initial pause,
    // before the first playing sample. Keep that fact on this video only.
    package static let manualChoices = #"""
        ;(() => {
            if (location.origin !== 'https://www.netflix.com') return;
            window.addEventListener('click', event => {
                if (!event.isTrusted || !/^\/watch\/\d+$/.test(location.pathname)) return;
                const target = event.target;
                if (!target.closest?.('\#(control),[data-uia^="audio-item-"],[data-uia^="subtitle-item-"]') &&
                    ![...document.querySelectorAll('h3')].some(h =>
                        /^(audio|subtitles)$/i.test(h.innerText.trim()) && h.nextElementSibling?.contains(target))) return;
                \#(PlayerReadout.player)
                if (video) video.iNetflixManualLanguagePath = location.pathname;
            }, true);
        })();
        """#

    // All interaction stays in the isolated client world. Only use the same
    // controls the viewer can see, and let Netflix manage track changes.
    package static let command = #"""
        \#(PlayerReadout.player)
        if (!video || blocked || video.ended || location.pathname !== expectedPath) return false;
        if (action === 'restore' && video.iNetflixManualLanguagePath === expectedPath) return false;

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
            ![...document.querySelectorAll('[role="dialog"], [role="alertdialog"], [data-uia="player-error"]')].some(visible);
        const shown = selector => [...document.querySelectorAll(selector)].filter(visible);
        const usable = node => {
            if (!node?.isConnected || !visible(node) ||
                node.closest(':disabled,[disabled],[inert],[aria-disabled="true"],[aria-hidden="true"]') ||
                getComputedStyle(node).pointerEvents === 'none') return false;
            // A scrolled list can contain a laid-out row clipped behind another control.
            const rect = node.getBoundingClientRect();
            return node.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
        };
        const clean = text => text.normalize().trim().replace(/\s+/g, ' ').toLowerCase();
        const name = node => clean(node.innerText || node.getAttribute('aria-label') || '');
        const button = () => shown('\#(control)')[0];
        const rows = kind => {
            const items = shown('[data-uia^="' + kind + '-item-"]');
            if (items.length) return items;
            // Also support the two visible, headed lists in the player menu.
            const title = kind === 'audio' ? 'audio' : 'subtitles';
            const headings = shown('h3');
            const heading = headings.find(h => name(h) === title);
            if (!heading || !headings.some(h => name(h) === (kind === 'audio' ? 'subtitles' : 'audio'))) return [];
            const list = heading.nextElementSibling;
            if (!list) return [];
            const entries = [...list.querySelectorAll('[role="menuitemradio"],[role="radio"],[role="option"],li')];
            return (entries.length ? entries : [...list.children]).filter(visible);
        };
        const open = () => rows('subtitle').length > 0 || rows('audio').length > 0;
        const checked = node => node.matches('[aria-checked="true"],[aria-selected="true"],[aria-current="true"],.selected,.track-list-item-selected') ||
            [...node.querySelectorAll('[data-icon*="checkmark" i],[data-uia*="checkmark" i],svg[aria-label="Selected" i]')].some(visible);
        const match = (items, value) => {
            const target = clean(value);
            if (!target) return;
            const plain = node => name(node).replace(/(\s+(\[original\]|\[cc\]|\(cc\)|\(5\.1\)|\(atmos\)))+$/i, '');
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

        try {
            const alreadyOpen = open();
            if (!active() || (action === 'restore' && alreadyOpen)) return false;
            if (!await reveal() || !active()) return false;
            if (action === 'menu') return true;
            if (action === 'restore' && audio) {
                const item = match(rows('audio'), audio);
                if (usable(item) && !checked(item)) item.click();
            }
            if (active() && (action === 'toggle' || subtitles)) {
                if (!await reveal() || !active()) return false;
                const items = rows('subtitle');
                let item = match(items, subtitles);
                if (action === 'toggle') {
                    const off = items.find(row => /^(off|uit|aus|désactivé|desactivado|desativado|disattivati|kapalı)$/.test(name(row)));
                    const selected = items.filter(checked);
                    // Leave the menu available for a manual choice if Netflix
                    // doesn't expose a single unambiguous selection.
                    if (!off || selected.length !== 1) return false;
                    if (selected[0] === off) {
                        const options = items.filter(row => row !== off && usable(row));
                        const last = video.iNetflixLastSubtitle;
                        item = match(options, last?.path === expectedPath ? last.name : '') ||
                            match(options, subtitles) || options[0];
                    } else {
                        video.iNetflixLastSubtitle = {path: expectedPath, name: name(selected[0])};
                        item = off;
                    }
                    if (!usable(item)) return false;
                }
                if (usable(item) && !checked(item)) item.click();
            }
            if (!alreadyOpen && active() && open()) {
                const control = button();
                if (usable(control)) {
                    control.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: video, view: window}));
                    if (open() && active() && !document.fullscreenElement) key(control, 'Escape', 27);
                }
            }
            return true;
        } finally {
            listener.abort();
        }
        """#
}
