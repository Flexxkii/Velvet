package struct EpisodeReadout: Decodable {
    package struct Episode: Decodable, Identifiable, Equatable {
        package let id: String
        package let number: String
        package let title: String
        package let summary: String
        package let watchPath: String?
        package let minutes: Int?
        package let current: Bool
        package let enabled: Bool
    }

    package let episodes: [Episode]
    package let seasons: [String]
    package let season: String
    package let hasSeasonList: Bool
    package var choosingSeason: Bool { hasSeasonList && episodes.isEmpty }
    package let previous: Bool
    package let next: Bool
    package let available: Bool

    // Only the isolated WebKit client world holds the short-lived sheet token.
    // Never dismiss a menu the user opened, or one belonging to a later sheet.
    package static let close = #"""
        const sheet = globalThis.velvetEpisodes;
        if (sheet?.token === token) {
            delete globalThis.velvetEpisodes;
            sheet.close();
        }
        """#

    package static let script = #"""
        \#(PlayerReadout.player)
        if (!currentPlayer(expectedPath) || blocked) return;
        const find = (selector, root = document) => [...root.querySelectorAll(selector)].find(visible);
        const enabled = node => !!node?.isConnected && !node.closest(':disabled,[disabled],[inert],[aria-disabled="true" i]');
        const episodeControl = (() => {
            \#(DiscoveryReadout.playbackControls)
            return row => {
                // Plain rows can be their own listbox actions. With nested
                // controls, never send Enter or a coordinate click to the row.
                const candidates = [...row.querySelectorAll(controls)];
                if (row.matches('a[href]')) candidates.push(row);
                if (!candidates.length) return promotion(row) ? null : row;
                return uniqueTarget(candidates.filter(n =>
                    n.matches('a[href]') || /^(play|resume)\b/i.test(label(n))));
            };
        })();
        const rendered = el => el && el.getClientRects().length && getComputedStyle(el).visibility === 'visible' &&
            !el.closest('[aria-hidden="true"]') && getComputedStyle(el).opacity !== '0';
        const text = node => rendered(node) ? node.innerText.replace(/\s+/g,' ').trim() : '';
        const key = (node, key, keyCode) => {
            const args = {key, code:key, keyCode, which:keyCode, view:window, bubbles:true, cancelable:true};
            for (const type of ['keydown','keyup']) node.dispatchEvent(new KeyboardEvent(type, args));
        };
        const toggle = () => find('[data-uia="control-episodes"],button[aria-label="Episodes" i]');
        const selected = '[aria-selected="true"],[aria-current="true"],[aria-current="page"],[aria-checked="true"]';
        const episode = '[data-uia="episode-item"],[data-uia^="episode-item-"],[data-uia="episode-row"]';
        const option = episode + ',[role="option"],[role="listitem"],[role="menuitemradio"],[aria-selected],[aria-current]';
        const episodeList = '[data-uia="episode-selector"],[data-uia="episode-list"]';
        const containers = episodeList + ',[role="listbox"],[role="list"],[role="menu"],ul,ol';
        const lists = () => [...document.querySelectorAll(containers)].filter(visible);
        const seasonTitle = el => el?.querySelector('[aria-label^="Season " i]')?.getAttribute('aria-label')?.match(/^Season\s+\d+$/i)?.[0]
            || el?.innerText.trim().match(/^Season\s+\d+$/im)?.[0];
        const episodeLabels = el => find(episode, el) || (el.querySelector(selected) || el.contains(document.activeElement)) &&
            (seasonTitle(el) || /^(Chapter|Episode)\s+\d+/im.test(el.innerText) ||
                el.querySelector('[aria-label^="Chapter " i],[aria-label^="Episode " i]'));
        const fullscreen = () => document.fullscreenElement || document.webkitFullscreenElement;
        const samePlayer = sheet => sheet.fullscreen === fullscreen() && sheet.video === video &&
            currentPlayer(expectedPath) && !playerObstructed();
        const active = () => globalThis.velvetEpisodes?.token === token &&
            samePlayer(globalThis.velvetEpisodes) && !video.error && !video.seeking;
        const wait = async (predicate, duration = 800) => {
            const deadline = performance.now() + duration;
            while (active()) {
                const value = predicate();
                if (value || performance.now() >= deadline) return value;
                await new Promise(resolve => setTimeout(resolve, 50));
            }
        };
        if (action === 'open') {
            globalThis.velvetEpisodes?.close();
            const separate = !!fullscreen() || (typeof fullscreenSheet !== 'undefined' && fullscreenSheet);
            globalThis.velvetEpisodes = {token, video, fullscreen:fullscreen(), separate, close() {
                if (!this.opened || !samePlayer(this)) return;
                this.opened = false;
                if (!this.separate) return key(toggle() || video, 'Escape', 27);
                // Escape can leave fullscreen. Undo only our own click or hover.
                if (toggle() !== this.button || !enabled(this.button) ||
                    !this.menu?.isConnected || (!visible(this.menu) && !this.pendingPane)) return;
                if (this.clicked) this.button.click();
                else this.button.dispatchEvent(new MouseEvent('mouseout', {bubbles:true, view:window}));
            }};
        }
        if (!active()) return;
        const sheet = globalThis.velvetEpisodes;
        if ((action === 'open' || sheet.separate && sheet.recognized && !sheet.opened) && !toggle())
            key(video, 'Tab', 9);
        const button = await wait(toggle);
        if (!active()) return;
        const direct = action => find(action === 'next'
            ? '[data-uia="control-next"],button[aria-label="Next Episode" i]'
            : '[data-uia="control-previous"],button[aria-label="Previous Episode" i]');
        if (['previous','next'].includes(action) && sheet.direct?.[action]) {
            const control = direct(action);
            if (control !== sheet.direct[action] || !enabled(control)) return;
            control.click();
            return 'selected';
        }
        // A visible language or speed picker is not an episode menu.
        if (action === 'open') sheet.existing = new Set(lists());
        const list = () => {
            const candidates = lists().filter(el => !el.contains(button));
            const known = candidates.find(el => el.matches(episodeList) ||
                el.id && el.id === button?.getAttribute('aria-controls') ||
                sheet.level && el.matches('[role="listbox"]') && seasonTitle(el) === sheet.level) ||
                candidates.find(el => el.matches('[role="listbox"]') && episodeLabels(el)) ||
                candidates.find(episodeLabels);
            if (known) return known;
            const fresh = candidates.filter(el => sheet.opened && !sheet.existing.has(el));
            return fresh.find(el => el.contains(document.activeElement)) ||
                fresh.find(el => find(option, el) || el.matches('[role="listbox"]'));
        };
        let menu = list();
        let readOnly = false;
        if (enabled(button) && !menu && button.getAttribute('aria-expanded') !== 'true' &&
            !(sheet.opened && !sheet.recognized)) {
            sheet.opened = true;
            sheet.button = button;
            sheet.pendingPane = false;
            const panesBefore = new Set(document.querySelectorAll('[role="listbox"]'));
            button.dispatchEvent(new MouseEvent('mouseover', {bubbles:true, view:window}));
            menu = await wait(() => list() || button.getAttribute('aria-expanded') === 'true', 200);
            if (!active()) return;
            sheet.clicked = !menu && enabled(button);
            if (sheet.clicked) button.click();
            menu = await wait(list);
            // In a background Space WebKit can defer painting the newly
            // opened pane. Only read an unambiguous active episode list.
            // Never send keys or clicks to unpainted rows.
            if (!menu && action === 'open' && active() && sheet.separate && sheet.clicked) {
                const panes = [...document.querySelectorAll('[role="listbox"]')].filter(el =>
                    !panesBefore.has(el) && el.getClientRects().length &&
                    el.querySelectorAll(':scope > [data-uia="episode-pane-item"]:is(' + selected + ')').length === 1);
                if (panes.length === 1) {
                    menu = panes[0];
                    readOnly = sheet.pendingPane = true;
                }
            }
            sheet.menu = menu;
        }
        if (!active()) return;
        if (menu) sheet.recognized = true;
        if (action === 'netflix' && (menu || enabled(button))) {
            delete globalThis.velvetEpisodes;
            return 'selected';
        }
        // Netflix may replace the whole list when moving between seasons.
        const refreshMenu = () => {
            menu = list();
            if (menu && sheet.opened) sheet.menu = menu;
        };
        const finish = result => {
            if (sheet.separate) sheet.close();
            return JSON.stringify(result);
        };

        // Some titles expose a season menu, others just a season label.
        const seasonPicker = () => readOnly ? null : menu && find(
            '[data-uia="season-selector"],[data-uia="season-select"],[aria-haspopup="listbox"],select',
            menu.closest('[data-uia="episode-selector"]') || menu);
        const seasonControl = seasonPicker();
        const label = el => (el?.getAttribute('aria-label') || el?.label || text(el)).trim().slice(0, 120);
        const isSeason = el => /^Season\s+\d+$/i.test(label(el));
        const seasonRows = () => {
            if (!menu || seasonPicker()) return [];
            const items = [...menu.querySelectorAll('[aria-label],[role="option"],button,li,div,span')]
                .filter(el => rendered(el) && isSeason(el) && !el.closest(episode + ',a[href]'));
            return items.filter(el => !items.some(other => other !== el && other.contains(el)));
        };
        const seasonName = () => {
            const picker = seasonPicker();
            return label(picker?.selectedOptions?.[0] || picker) ||
                seasonTitle(menu) ||
                menu?.getAttribute('aria-label')?.slice(0, 120) || '';
        };
        // Some listboxes mark only the current item. Its peers can be plain
        // buttons or divs with accessible names rather than role="option".
        const episodeRows = () => {
            if (!menu) return [];
            const picker = seasonPicker();
            const eligible = el => rendered(el) && !picker?.contains(el) && !el.contains(picker) &&
                !el.matches('[data-uia="season-item"],h1,h2,h3,[role="heading"]') &&
                (text(el) || label(el)) && !isSeason(el);
            const rows = [...menu.querySelectorAll(option)].filter(el => eligible(el) && !el.parentElement.closest(option));
            const marked = find(selected, menu);
            let anchor = rows.find(row => row.contains(marked)) || marked || rows[0] ||
                (menu.contains(document.activeElement) && document.activeElement);
            while (anchor && anchor !== menu) {
                const peers = [...anchor.parentElement.children].filter(el => el.tagName === anchor.tagName && eligible(el));
                if (peers.length > rows.length && peers.includes(anchor) && peers.length > 1) return peers;
                if (rows.length > 1) break;
                anchor = anchor.parentElement;
            }
            if (rows.length) return rows;
            return [...menu.children].filter(eligible);
        };
        const episodeFields = (row, i) => {
            const lines = row.innerText.split(/\n+/).map(s => s.trim()).filter(Boolean);
            const number = text(row.querySelector('[data-uia="episode-number"]')) ||
                (/^\d+$/.test(lines[0]) ? lines.shift() : String(i+1));
            const title = (text(row.querySelector('[data-uia="episode-title"]')) ||
                lines.find(s => s !== number) || label(row)).slice(0, 240);
            // undefined means a resolvable linkless row. null means unsafe.
            const control = episodeControl(row);
            const watchPath = control === null ? null : control.pathname;
            return {lines,number,title,watchPath};
        };
        const identities = () => episodeRows().map((row, i) => {
            const {number,title,watchPath} = episodeFields(row,i);
            return {key:JSON.stringify([number,title]).normalize(), path:watchPath};
        });
        const choices = () => seasonControl?.options ? [...seasonControl.options] :
            [...document.querySelectorAll('[data-uia="season-item"],[role="option"]')].filter(el =>
                visible(el) && (el.matches('[data-uia="season-item"]') && menu.contains(el) ||
                    document.getElementById(seasonControl.getAttribute('aria-controls'))?.contains(el)));
        // Netflix's two-level menu uses the first row as a back button.
        // Only follow it for a requested season or episode, never to discover data.
        const header = () => {
            const items = seasonRows(), first = episodeRows()[0];
            const row = items[0];
            if (items.length === 1 && first && enabled(row) && !row.matches(selected) &&
                !row.contains(first) && !first.contains(row) &&
                (row.compareDocumentPosition(first) & Node.DOCUMENT_POSITION_FOLLOWING)) return row;
        };
        const seasonIndex = () => {
            const items = seasonRows().filter(enabled);
            return items.length > 1 && episodeRows().every(el => items.some(item => el.contains(item))) ? items : null;
        };
        // A Netflix listbox may listen on a nested hit target or handle
        // navigation at the list level. Only send Return after the list
        // confirms that the intended row has keyboard focus.
        const activate = async (target, items, matches = () => true) => {
            const valid = () => active() && menu?.contains(target) && enabled(target) && rendered(target) && matches();
            if (!valid()) return false;
            const focus = () => {
                const owner = menu.querySelector('[aria-activedescendant]') || menu;
                const id = owner.getAttribute('aria-activedescendant');
                const node = id ? document.getElementById(id) : document.activeElement;
                return items.find(row => node && row.contains(node));
            };
            const original = menu;
            const destination = items.indexOf(target);
            let remaining = items.length;
            while (focus() && focus() !== target && destination >= 0 && remaining-- > 0) {
                const current = focus();
                const up = items.indexOf(current) > destination;
                key(current, up ? 'ArrowUp' : 'ArrowDown', up ? 38 : 40);
                const moved = await wait(() => focus() !== current, 120);
                if (!valid() || !visible(original)) return false;
                if (!moved) break;
            }
            if (focus() === target && visible(target)) {
                key(target, 'Enter', 13);
                return true;
            }
            target.scrollIntoView({block:'nearest'});
            const rect = target.getBoundingClientRect();
            const x = rect.x + rect.width * .35, y = rect.y + rect.height / 2;
            const hit = document.elementFromPoint(x,y);
            if (!hit || !target.contains(hit) || !visible(target)) return false;
            const args = {clientX:x,clientY:y,view:window,button:0,bubbles:true,cancelable:true};
            for (const type of ['mouseover','mousemove','mousedown','mouseup','click']) {
                if (!valid() || !target.contains(hit) || !enabled(hit)) return false;
                hit.dispatchEvent(new MouseEvent(type,{...args,buttons:type === 'mousedown' ? 1 : 0}));
            }
            return true;
        };
        // Some players reopen at the playing season. Retrace an explicit
        // choice only in a menu we opened, then verify the episode again.
        const reopened = sheet.separate && sheet.opened;
        let index = seasonIndex();
        const restore = reopened && action === 'play' && sheet.choices?.includes(selection) &&
            sheet.level && (index || seasonName() !== sheet.level);
        const requested = restore ? sheet.level : action === 'season' ? season : null;
        if (requested && sheet.index && !sheet.index.includes(requested)) return;
        if (!index && (action === 'seasons' || (requested && reopened && sheet.index))) {
            const back = header();
            if (!back || !active() ||
                (label(back) !== sheet.header && !(reopened && label(back) === sheet.initialHeader))) return;
            if (!restore) sheet.choices = [];
            if (!await activate(back, [back, ...episodeRows()])) return;
            index = await wait(() => { refreshMenu(); return seasonIndex(); }, 1600);
            if (!index || !active()) return;
        }
        if (index && ['open','seasons'].includes(action)) {
            sheet.choices = [];
            sheet.index = index.map(label);
            const current = index.find(row => row.matches(selected) || find(selected, row));
            return finish({episodes:[], seasons:sheet.index, season:label(current), hasSeasonList:true,
                previous:false, next:false, available:true});
        }
        const previous = requested ? identities() : [];
        if (requested && sheet.index) {
            const matches = index?.filter(el => label(el) === requested);
            if (matches?.length !== 1 || !active()) return;
            const item = matches[0];
            if (!sheet.separate) sheet.index = null;
            sheet.level = requested;
            if (!await activate(item, index, () => label(item) === requested)) return;
        } else if (seasonControl && enabled(seasonControl) && (action === 'open' || requested)) {
            if (!seasonControl.options && !choices().length) {
                seasonControl.click();
                await wait(() => choices().length);
            }
            if (!active()) return;
            const options = choices().filter(enabled);
            sheet.seasons = options.map(label).filter(Boolean);
            if (requested) {
                const matches = options.filter(el => label(el) === requested);
                if (matches.length !== 1) return;
                const item = matches[0];
                if (!restore) sheet.choices = [];
                sheet.level = requested;
                if (seasonControl.options) {
                    seasonControl.selectedIndex = item.index;
                    seasonControl.dispatchEvent(new Event('change', {bubbles:true}));
                } else item.click();
            } else if (!seasonControl.options) seasonControl.click();
        } else if (requested) return;
        if (requested) {
            // A changed first row can coexist with the old season's tail.
            // Compare paths when available, otherwise the full row labels.
            const paths = new Set(previous.map(ep => ep.path).filter(Boolean));
            const labels = new Set(previous.map(ep => ep.key));
            const linkless = new Set(previous.filter(ep => !ep.path).map(ep => ep.key));
            let last = '';
            const refreshed = await wait(() => {
                refreshMenu();
                const rows = seasonName() === requested ? identities() : [];
                const fresh = rows.length && rows.every(ep => ep.path
                    ? !paths.has(ep.path) && !linkless.has(ep.key) : !labels.has(ep.key));
                const current = fresh ? JSON.stringify(rows) : '';
                const stable = current && last === current;
                last = current;
                return stable;
            }, 1600);
            if (!active() || !refreshed) return;
        }
        const name = seasonName();
        const seasons = [...new Set([name, ...(sheet.seasons || [])].filter(Boolean))];

        // Rows below the fold are still rendered in the scrollable Netflix list.
        // Do not read display:none content or invisible preloaded menus.
        const rows = readOnly
            ? [...menu.querySelectorAll(':scope > [data-uia="episode-pane-item"]')].filter(rendered)
            : episodeRows();
        if (rows.length && name && text(rows[0]) === name && !rows[0].matches('[aria-selected="true"]')) rows.shift();
        const readEpisode = (row, i) => {
            const {lines,number,title,watchPath} = episodeFields(row,i);
            const summary = (text(row.querySelector('[data-uia="episode-synopsis"],[data-uia="episode-description"],p')) ||
                lines.filter(s => s !== number && s !== title).join(' ')).replace(/^Now Playing\b\s*/i, '').slice(0, 800);
            const marked = row.matches(selected) || !!find(selected, row);
            const current = watchPath === expectedPath || (watchPath === undefined && marked);
            const usable = watchPath !== null && (!marked || current);
            const length = lines.find(line => /^\d{1,3}\s*(m|min)$/i.test(line));
            const minutes = length ? parseInt(length,10) : undefined;
            const id = JSON.stringify([name,number,title,watchPath]).normalize();
            return {id,number,title,summary,current,watchPath,minutes,enabled:usable && enabled(row)};
        };
        const episodes = rows.map(readEpisode);
        const ids = new Set(), duplicates = new Set();
        for (const ep of episodes) {
            if (ids.has(ep.id)) duplicates.add(ep.id);
            ids.add(ep.id);
        }
        episodes.forEach((ep,i) => {
            if (duplicates.has(ep.id)) {
                ep.id += '#' + i;
                ep.enabled = ep.current = false;
            }
        });
        if (action === 'open' && !(typeof strictCurrent !== 'undefined' && strictCurrent) &&
            !episodes.some(ep => ep.current)) {
            const title = text(find('[data-uia="video-title"]'));
            const matches = episodes.filter(ep => ep.enabled && ep.watchPath === undefined && ep.title && title.endsWith(ep.title));
            if (matches.length === 1) matches[0].current = true;
        }
        const marked = episodes.filter(ep => ep.current);
        if (marked.length > 1 || (sheet.current && marked.length && marked[0].id !== sheet.current)) {
            sheet.current = null;
            for (const ep of episodes) ep.current = false;
        }
        if (action === 'open' || action === 'season' && !sheet.current)
            sheet.current = episodes.find(ep => ep.current)?.id;
        for (const ep of episodes) {
            if (sheet.current === ep.id) ep.current = true;
            if (!sheet.current || readOnly) ep.enabled = false;
        }
        const current = episodes.findIndex(ep => ep.current);
        const neighbor = step => current >= 0 && episodes[current+step]?.enabled === true;
        if (['play','previous','next'].includes(action)) {
            const index = action === 'play' ? episodes.findIndex(ep => ep.id === selection)
                : current < 0 ? -1 : current + (action === 'next' ? 1 : -1);
            const target = episodes[index];
            if (!target?.enabled || target.current || !active() ||
                !sheet.choices?.includes(target.id) || !rows[index].isConnected) return;
            const control = episodeControl(rows[index]);
            const stillMatches = () => {
                if (seasonName() !== name || episodeControl(rows[index]) !== control) return false;
                const fresh = readEpisode(rows[index], index);
                return fresh.enabled && fresh.id === target.id;
            };
            if (!control || !await activate(control, [header(), ...rows].filter(Boolean), stillMatches)) return;
            return 'selected';
        }
        if (!['open','season'].includes(action)) return;
        sheet.choices = episodes.filter(ep => ep.enabled && !ep.current).map(ep => ep.id);
        sheet.direct = {};
        for (const direction of ['previous','next']) {
            const control = direct(direction);
            if (enabled(control)) sheet.direct[direction] = control;
        }
        sheet.header = readOnly ? '' : label(header());
        if (action === 'open') sheet.initialHeader = sheet.header;
        return finish({episodes,seasons,season:name,hasSeasonList:!!sheet.header,available:!!menu || enabled(button),
            previous:!!sheet.direct.previous || neighbor(-1), next:!!sheet.direct.next || neighbor(1)});
        """#
}
