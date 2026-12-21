package enum CatalogueChrome {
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
