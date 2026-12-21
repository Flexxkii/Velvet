package enum CatalogueChrome {
    // The isolated world owns one removable sheet per document. Keep Netflix's
    // header geometry intact so responsive layout and profile menus still work.
    package static func script(sidebarVisible: Bool) -> String {
        #"""
        (() => {
            if (location.origin !== 'https://www.netflix.com') return;
            const catalogue = /^\/(browse|search|latest|games|title)(\/|$)/.test(location.pathname);
            const installed = window.iNetflixCatalogueSheet;
            if (!catalogue || !\#(sidebarVisible)) {
                if (installed) {
                    document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== installed);
                    delete window.iNetflixCatalogueSheet;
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
            window.iNetflixCatalogueSheet = sheet;
        })()
        """#
    }
}
