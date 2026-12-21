package enum CatalogueChrome {
    // Use the active Netflix page for an explicit, canonical watch request.
    // The URL changes synchronously. A previous preview is never proof that
    // Netflix accepted the route, even while the new player is mounting.
    package static let openPlayer = #"""
        if (location.origin !== 'https://www.netflix.com' || location.href !== source ||
            !['/browse','/browse/genre/83','/browse/genre/34399','/latest'].includes(location.pathname) ||
            location.search || location.hash || document.readyState === 'loading' ||
            !/^https:\/\/www\.netflix\.com\/watch\/[0-9]{1,16}$/.test(destination)) return 'unavailable';
        const gates = 'dialog[open],[role=dialog],[role=alertdialog],.profiles-gate-container,' +
            '[data-uia*="profile-gate"],[data-uia*="profiles-gate"],input[type=password],' +
            'input[type=email],input[autocomplete=username],input[autocomplete=one-time-code]';
        const visible = el => el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
        const gated = () => [...document.querySelectorAll(gates)].some(visible);
        if (gated()) return 'unavailable';
        if (!document.querySelector('nav[data-uia="navigation"] a[href],.main-header .navigation-tab a[href]'))
            return 'unavailable';
        if (![...document.links].some(a => a.origin === location.origin && visible(a) &&
            (/^\/(title|watch)\/\d+$/.test(a.pathname) || /[?&]jbv=\d+/.test(a.search)))) return 'unavailable';

        const roots = '.watch-video,[data-uia="player"],.watch-video--loading-view';
        const existing = new WeakSet(document.querySelectorAll(roots));
        const previews = new WeakSet(document.querySelectorAll('video'));
        const mounted = () => [...document.querySelectorAll(roots)].some(el => !existing.has(el) && visible(el)) &&
            ![...document.querySelectorAll('video')].some(v => previews.has(v) && visible(v));
        const route = {source, destination, previews, mounted, gated};
        window.velvetWatchRoute = route;
        history.pushState(null, '', destination);
        window.dispatchEvent(new PopStateEvent('popstate', {state:null}));
        const until = performance.now() + 900;
        do {
            if (location.href !== destination || window.velvetWatchRoute !== route) return 'departed';
            if (gated()) return 'gated';
            if (mounted()) return 'player';
            await new Promise(resolve => setTimeout(resolve, 30));
        } while (performance.now() < until);
        return 'reload';
        """#

    // History can move back even when the page ignores the popstate event.
    package static let playerStillVisible = #"""
        const route = window.velvetWatchRoute;
        return location.href === destination && route?.source === destination &&
            route.destination === source && !route.gated() && route.mounted();
        """#

    // Let Netflix handle a section switch in the current document when its
    // own navigation offers one unambiguous link. The caller verifies the move.
    package static let followLink = #"""
        const routes = [\#(Catalogue.allCases.map { "'\($0.rawValue)'" }.joined(separator: ", "))]
            .map(path => location.origin + path);
        if (location.origin !== 'https://www.netflix.com' || location.href !== source ||
            document.readyState === 'loading' || source === destination ||
            !routes.includes(source) || !routes.includes(destination)) return false;

        const gates = 'dialog[open],[role=dialog],[role=alertdialog],.profiles-gate-container,' +
            '[data-uia*="profile-gate"],[data-uia*="profiles-gate"],input[type=password],' +
            'input[type=email],input[autocomplete=username],input[autocomplete=one-time-code]';
        if ([...document.querySelectorAll(gates)].some(el =>
            el.getClientRects().length && getComputedStyle(el).visibility === 'visible')) return false;

        const links = document.querySelectorAll('nav[data-uia="navigation"] a[href],.main-header .navigation-tab a[href]');
        const candidates = [...links].filter(a => a instanceof HTMLAnchorElement && a.href === destination);
        if (candidates.length !== 1) return false;
        const link = candidates[0];
        const target = link.target || document.querySelector('base[target]')?.target || '_self';
        if (target.toLowerCase() !== '_self' || link.hasAttribute('download') ||
            link.closest('[hidden],[inert],[disabled],[aria-hidden=true],[aria-disabled=true]')) return false;

        // Check the link with only Velvet's duplicate-control styling lifted.
        // Restore it synchronously, including on an unsuccessful hit test.
        const sheet = window.velvetCatalogueSheet;
        const lift = sheet && document.adoptedStyleSheets.includes(sheet) && !sheet.disabled;
        try {
            if (lift) sheet.disabled = true;
            const rect = link.getBoundingClientRect();
            if (!rect.width || !rect.height || getComputedStyle(link).visibility !== 'visible') return false;
            for (let el = link; el; el = el.parentElement) {
                if (getComputedStyle(el).opacity === '0') return false;
            }
            if (!link.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2))) return false;
            link.click();
            return true;
        } finally {
            if (lift) sheet.disabled = false;
        }
        """#

    // The isolated world owns one removable sheet per document. Keep Netflix's
    // header geometry intact so responsive layout and profile menus still work.
    package static func script(sidebarVisible: Bool) -> String {
        #"""
        (() => {
            if (location.origin !== 'https://www.netflix.com') return;
            const catalogue = /^\/(browse|search|latest|games|title)(\/|$)/.test(location.pathname);
            const installed = window.velvetCatalogueSheet;
            if (!catalogue || !\#(sidebarVisible)) {
                if (installed) {
                    document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== installed);
                    delete window.velvetCatalogueSheet;
                }
                return;
            }
            if (installed && document.adoptedStyleSheets.includes(installed)) return;
            const sheet = new CSSStyleSheet();
            sheet.replaceSync(`
                nav[data-uia="navigation"] :is(
                    [data-uia="navigation+group+items"],
                    [data-uia="tutorial+target-search"],
                    [data-uia="navigation+actions+search+icon"],
                    [data-uia="navigation+actions+search+input"],
                    [data-uia="navigation+actions+search+input+container"],
                    [data-uia="navigation+actions+search+submit"]
                ) { visibility: hidden !important; }
            `);
            document.adoptedStyleSheets.push(sheet);
            window.velvetCatalogueSheet = sheet;
        })()
        """#
    }
}
