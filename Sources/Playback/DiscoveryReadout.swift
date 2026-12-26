/// Read the rendered catalogue in the isolated client world. No player APIs,
/// hidden state, account data, signed image URLs or navigation parameters.
package enum DiscoveryReadout {
    // Quick Add also installs these helpers at document start. Check the
    // current route at use time because Netflix navigates within a document.
    package static let playbackControls = #"""
        const catalogue = () => location.origin === 'https://www.netflix.com' &&
            /^\/(browse|latest|search|title)(\/|$)/.test(location.pathname);
        const shown = el => {
            if (!el?.isConnected || !el.getClientRects().length || getComputedStyle(el).visibility !== 'visible') return false;
            for (let n = el; n; n = n.parentElement)
                if (n.hidden || n.inert || n.getAttribute('aria-hidden') === 'true' || getComputedStyle(n).opacity === '0') return false;
            return true;
        };
        const clean = str => (str || '').trim().replace(/\s+/g,' ');
        const text = node => shown(node) ? clean(node.innerText || node.textContent) : '';
        const label = node => clean(node?.getAttribute('aria-label')) || text(node);
        const first = (root, selector) => [...root.querySelectorAll(selector)].find(shown);
        const enabled = el => !el.closest(':disabled,[disabled],[aria-disabled=true i],[inert]');
        const gated = () => first(document, '.profiles-gate-container,[data-uia*="profile-gate"],[data-uia="profiles-gate"],input[type=password],input[type=email],input[autocomplete=username],input[autocomplete=one-time-code]');
        const controls = 'button,[role="button"],a[href]';
        const episodeSelector = '.episode-item,.titleCard--container,[data-uia="episode-item"],[data-uia="episode-card"],[data-uia^="episode-item-"],[data-uia="episode"],[class*="episode-item"]';
        const promotion = node => node.closest('[class*="trailers" i],[data-uia*="trailer" i]') ||
            [label(node), text(node), node.title].some(t=>/\b(?:trailers?|teasers?|previews?|recaps?|clips?)\b/i.test(t || ''));
        const pathOf = a => {
            if (!a || a.origin !== location.origin || a.username || a.password || !shown(a)) return '';
            if (/^\/watch\/\d{1,16}$/.test(a.pathname)) {
                if (promotion(a) || [...a.querySelectorAll('button,[role=button]')].some(n=>shown(n) && promotion(n))) return '';
                return a.pathname;
            }
            if (/^\/title\/\d{1,16}$/.test(a.pathname)) return a.pathname;
            const ids = new URL(a.href).searchParams.getAll('jbv');
            return /^\/(browse|latest|search)(\/|$)/.test(a.pathname) && ids.length === 1 &&
                /^\d{1,16}$/.test(ids[0]) ? '/title/'+ids[0] : '';
        };
        const usable = n => {
            if (!shown(n) || !enabled(n)) return false;
            const link = n.closest('a[href]');
            return !link || pathOf(link).startsWith('/watch/');
        };
        // A nested button and its enclosing link represent the same action.
        // Different watch paths or unrelated buttons cannot confirm a choice.
        const uniqueTarget = candidates => {
            const targets = new Map();
            for (const n of candidates) {
                const target = n.closest('a[href]') || n;
                if (!usable(n) || !usable(target) || promotion(n) || promotion(target)) continue;
                targets.set(pathOf(target) || target, target);
                if (targets.size > 1) return null;
            }
            return targets.values().next().value || null;
        };
        """#

    static let common = #"""
        \#(playbackControls)
        const allowed = catalogue();
        const image = node => {
            if (!node || !shown(node)) return '';
            const url = node.currentSrc || node.src || '';
            return /^https:\/\/[\w.-]+\.nflx(?:img\.(?:net|com)|so\.net|ext\.com)\/[^?#]+(\?r=[a-f0-9]{1,8})?$/i.test(url)
                && url.length <= 1200 ? url.split('?')[0] : '';
        };
        const artwork = root => [...root.querySelectorAll('img')].filter(shown)
            .filter(img=>img.getBoundingClientRect().width >= 75 && !/logo|maturity|badge/i.test(img.alt || ''))
            .sort((a,b)=>b.getBoundingClientRect().width-a.getBoundingClientRect().width).map(image).find(Boolean) || '';
        const searchMetadata = (scope, exclude) => {
            const labels = selector => [...scope.querySelectorAll(selector)]
                .filter(n => shown(n) && (!exclude || !n.closest(exclude)) &&
                    (!n.href || n.origin === location.origin)).map(label);
            const types = labels('[data-uia="title-type"],[data-uia="video-type"],.title-type,.duration,.year-and-duration,[data-uia="duration"]');
            const genres = labels('[data-uia="genre"],[data-uia="genres"],.genre,.genres,a[href*="/browse/genre/"]')
                .flatMap(t => t.split(/[,·]/)).map(clean).filter(g => g && g.length <= 50 && !/[:/?#]/.test(g));
            const series = types.some(t=>/^(?:tv show|series|limited series|\d+\s+(?:seasons?|episodes?))$/i.test(t)) ||
                genres.some(g=>/\b(?:TV Shows|TV Series)$/i.test(g));
            const film = types.some(t=>/^(?:movie|film|feature film)$/i.test(t)) ||
                genres.some(g=>/\b(?:Movies|Films)$/i.test(g));
            return {format:film === series ? '' : series ? 'series' : 'film', genres:[...new Set(genres)].slice(0,8)};
        };
        """#

    package static let rows = #"""
        \#(common)
        if (!allowed || gated()) return '[]';
        const groups = [], seen = new Set();
        let name = '', group;
        for (const node of document.querySelectorAll('h2,[role=heading],.row-header-title,a[href]')) {
            if (!shown(node) || node.closest('nav,header,footer,[role=dialog],.previewModal--container')) continue;
            if (node.tagName !== 'A') {
                const heading = text(node).replace(/(?:Explore All|See more titles)$/i,'').trim();
                if (heading) {
                    name = /^continue watching for /i.test(heading) ? 'Continue Watching on Netflix' : heading.slice(0,120);
                    group = null;
                }
                continue;
            }
            const path = pathOf(node);
            if (!path || !enabled(node)) continue;
            const card = node.closest('.title-card,.slider-item,[data-uia="title-card"]') || node;
            const title = [node.getAttribute('aria-label'),card.querySelector('.fallback-text')?.innerText,
                           card.querySelector('img')?.alt,node.title,node.innerText].map(clean)
                .find(t=>t && !/^(?:watch|more info|play|resume|details)$/i.test(t));
            if (!title || title === name || title.length > 180) continue;
            if (!group) {
                if (groups.length >= 20) break;
                group = {name:name || 'From Netflix', items:[]};
                groups.push(group);
            }
            if (group.items.length >= 25 || seen.has(name + ':' + path)) continue;
            seen.add(name + ':' + path);
            group.items.push({name:title,path,artwork:artwork(card)});
        }
        return JSON.stringify(groups.filter(g=>g.items.length));
        """#

    // A card may link to a preview rather than a playable video. Resolve it
    // using the same on-screen controls a person can select in Netflix.
    package static let preview = #"""
        \#(common)
        if (!allowed || gated() || !/^\/title\/\d{1,16}$/.test(expected)) return;
        const id = expected.split('/').pop();
        const matches = () => {
            const ids = new URL(location.href).searchParams.getAll('jbv');
            if (ids.length > 1 || (ids.length && ids[0] !== id)) return false;
            return location.pathname.startsWith('/title/') ? location.pathname === expected : ids.length === 1;
        };
        if (action === 'open' && !matches()) {
            const link = [...document.querySelectorAll('a[href]')].find(a=>pathOf(a) === expected && enabled(a) && !a.closest('[role=dialog]'));
            if (!link || first(document,'[role=dialog]')) return 'missing';
            link.click();
            return 'opening';
        }
        if (!matches()) return;
        const dialogs = [...document.querySelectorAll('[role=dialog],[aria-modal=true]')].filter(shown);
        const previews = [...document.querySelectorAll('.previewModal--container,[data-uia="previewModal--container"],[data-uia="preview-modal"]')].filter(shown);
        const root = previews[0] || dialogs[0];
        if (!root || previews.length > 1 || dialogs.some(d=>!d.contains(root) && !root.contains(d)) ||
            first(root,'input,form,[role=alertdialog]')) return;
        const elements = (sel, scope=root) => [...scope.querySelectorAll(sel)].filter(shown);
        const button = regex => elements(controls).find(n=>usable(n) && regex.test(label(n)));
        if (action === 'close') {
            const close = first(root,'[data-uia="previewModal-closebtn"],[data-uia="previewModal-closebtn-button"]') || button(/^(close|dismiss|back)$/i);
            if (usable(close)) close.click();
            return;
        }
        const seriesLabel = /^(season|series|part|volume|book|chapter|collection)\s+\d+\b/i;
        const picker = first(root, 'select,[role=combobox],.episodeSelector button[aria-haspopup],button[aria-haspopup=listbox]')
            || elements('button,[role=button]').find(n=>seriesLabel.test(label(n)) || seriesLabel.test(text(n)));
        const current = (picker?.tagName === 'SELECT' ? clean(picker.selectedOptions[0]?.textContent) : text(picker) || label(picker))
            .replace(/\s*\(\d+ episodes?\)$/i,'');
        const options = () => picker?.tagName === 'SELECT' ? [...picker.options] :
            elements('[role=option],[role=menuitem],[role=menuitemradio],.episodeSelector li, [role=listbox] li,[role=menu] li');
        const optionName = n => clean(n?.innerText || n?.textContent).replace(/\s*\(\d+ episodes?\)$/i,'');
        if (action === 'seasons' || action === 'season') {
            if (!usable(picker)) return;
            if (!options().length && picker.tagName !== 'SELECT') picker.click();
            for (let i=0; i<12 && !options().length; i++) await new Promise(r=>setTimeout(r,60));
            if (!matches() || gated()) return;
            const list = options().filter(n=>enabled(n) && (picker.tagName === 'SELECT' || usable(n)) && optionName(n) && optionName(n).length <= 120 && !/^(?:see|show|view) all episodes$/i.test(optionName(n)));
            if (action === 'seasons') return JSON.stringify([...new Set(list.map(optionName))]);
            const choice = list.filter(n=>optionName(n) === selection);
            if (choice.length !== 1) return;
            if (picker.tagName === 'SELECT') {
                picker.selectedIndex = choice[0].index;
                picker.dispatchEvent(new Event('change',{bubbles:true}));
            } else if (usable(choice[0])) choice[0].click();
            return 'changed';
        }
        const related = '[data-uia="more-like-this"],.more-like-this-container,.moreLikeThis--container,[class*="moreLikeThis"],[class*="trailers"],[class*="collection--"],[data-uia*="trailer"]';
        const rows = elements(episodeSelector).filter(n=>!n.parentElement?.closest(episodeSelector) &&
            !n.closest(related) && (!n.matches('.titleCard--container') || n.closest('.episodeSelector') ||
            n.matches('.episode-item,[data-uia="episode-item"],[data-uia="episode-card"]') ||
            first(n,'.titleCard--number,[data-uia=episode-number]') || /^\s*\d{1,3}\s*\n/.test(n.innerText)));
        // A single Netflix play link can contain a button with the same
        // accessible name. Treat it as one action, scoped to this preview.
        const primary = new Set();
        for (const n of elements(controls)) {
            const target = n.closest('a[href]') || n;
            if (!usable(n) || !usable(target) || target.closest(episodeSelector) || target.closest(related)) continue;
            const descriptions = [label(n),text(n),label(target),text(target)];
            const explicit = descriptions.some(t=>/^(play|resume|continue watching)$/i.test(t));
            const mainLink = target.matches('.playLink,[data-uia="play-button"],[data-uia="previewModal-playButton"]') ||
                target.closest('.previewModal--player_container,.previewModal--player,[data-uia="play-button-container"]');
            if (explicit || (mainLink && pathOf(target).startsWith('/watch/'))) primary.add(target);
        }
        const play = uniqueTarget(primary);
        if (action === 'play') {
            if (!play) return;
            play.click();
            return 'selected';
        }
        const get = (scope,sel) => text(first(scope,sel));
        const episodeControl = row => {
            const candidates = [...row.querySelectorAll(controls)];
            if (row.matches(controls)) candidates.push(row);
            if (!candidates.length) return uniqueTarget([first(row,'.titleCard-imageWrapper,.episode-thumbnail') || row]);
            return uniqueTarget(candidates.filter(n=>pathOf(n).startsWith('/watch/') || /^(play|resume)\b/i.test(label(n))));
        };
        const getEpisode = (row,i) => {
            const lines = (row.innerText || '').split('\n').map(clean).filter(Boolean);
            const number = get(row,'.episode-item-number,.titleCard--number,[data-uia=episode-number]') ||
                lines.find(s=>/^\d{1,3}$/.test(s)) || String(i+1);
            const length = lines.find(s=>/^\d+\s*(m|min)$/i.test(s)) || '';
            const title = get(row,'.titleCard-title_text,.titleCard-title_text-container span:first-child,[data-uia=episode-title],h3,h4') ||
                lines.find(t=>t !== number && t !== length && !/^(play|resume)$/i.test(t)) || '';
            const summary = get(row,'.titleCard-synopsis,.episode-synopsis,[data-uia=episode-synopsis],p') ||
                lines.find(t=>t !== title && t.length>30) || '';
            const control = episodeControl(row);
            const path = pathOf(control);
            const bar = first(row,'progress,[role=progressbar]');
            const max = Number(bar?.getAttribute('aria-valuemax') || bar?.max || 100);
            const raw = Number(bar?.getAttribute('aria-valuenow') ?? bar?.value);
            const progress = bar && raw >= 0 && raw <= max && max > 0 ? raw/max : null;
            return {number:number.slice(0,12),title:title.slice(0,180),summary:summary.slice(0,450),
                    path,available:!!control,artwork:artwork(row),length,progress};
        };
        const episodes = rows.slice(0,150).map(getEpisode);
        if (action === 'episode') {
            if (season !== current || !selection) return;
            const matches = episodes.map((e,i)=>({e,i})).filter(({e})=>e.number === number && e.title === selection);
            if (matches.length !== 1) return;
            const control = episodeControl(rows[matches[0].i]);
            if (!control) return;
            control.click();
            return 'selected';
        }
        const lines = root.innerText.split('\n').map(clean).filter(Boolean);
        const meta = lines.slice(0,16).filter(t=>t.length<120).join(' ');
        const description = get(root,'.previewModal--sectionWidth .previewModal--overview,.previewModal--overview,.previewModal--detailsMetadata-left .previewModal--sectionWidth,[data-uia="previewModal-synopsis"],[data-uia="title-info-synopsis"]') ||
            lines.find(t=>t.length>48 && !/^(cast|genres|this (show|movie)|starring|more like)/i.test(t)) || '';
        const badgeText = elements('[aria-label],img[alt],span').filter(n=>!n.closest(episodeSelector) && !n.closest(related)).map(n=>n.getAttribute('aria-label') || n.alt || text(n))
            .filter(t=>t.length<32);
        const formats = [...new Set(badgeText.filter(t=>/^(4K|Ultra HD(?: 4K)?|Dolby Vision|HDR(?:10\+?)?|Dolby Atmos|HD|5\.1)$/i.test(t)))];
        const maturity = get(root,'.maturity-number,.maturity-rating,[data-uia=maturity-rating]') ||
            badgeText.find(t=>/^(?:TV-(?:G|PG|MA|14|Y7?)|PG(?:-13)?|R|G|AL|(?:6|7|9|12|14|16|18)\+?)$/.test(t)) || '';
        const year = meta.match(/\b(?:19|20)\d{2}\b/)?.[0] || '';
        const length = meta.match(/\b(?:limited series|\d+\s*(?:seasons?|episodes?|parts?|volumes?))\b/i)?.[0] ||
            lines.slice(0,12).find(t=>/^(?:\d+\s*h(?:\s*\d+\s*m)?|\d+\s*(?:min|m))$/i.test(t)) || '';
        return JSON.stringify({description:description.slice(0,700),year,length,maturity:maturity.slice(0,18),formats,
            ...searchMetadata(root, episodeSelector + ',' + related),
            artwork:artwork(root),season:current.slice(0,120),canChoose:!!picker,canPlay:!!play,
            resume:/resume|continue watching/i.test(label(play)+" "+text(play)),watchPath:pathOf(play).startsWith('/watch/') ? pathOf(play) : '',
            episodes:episodes.filter(e=>e.title && e.number)});
        """#
}
