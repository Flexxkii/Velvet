/// A query stays in the native field until submission. Only accept cards
/// rendered for that exact search in the existing Netflix document.
package enum SearchReadout {
    package static let results = #"""
        \#(DiscoveryReadout.common)
        const params = new URL(location.href).searchParams;
        if (!allowed || location.pathname !== '/search' || !expected || params.get('q') !== expected ||
            params.getAll('q').length !== 1 || params.has('jbv') || gated() ||
            first(document,'[role=dialog],[role=alertdialog],.previewModal--container')) return;
        const seen = new Set(), cards = [];
        const section = first(document,'.search-results,.searchResults,[data-uia="search-results"]') || document;
        const cardSelector = '.title-card,[data-uia="title-card"],.slider-item,[data-uia="search-result"]';
        for (const link of section.querySelectorAll('a[href]')) {
            if (link.closest('header,footer,nav,[role=navigation]') || !enabled(link) || !pathOf(link)) continue;
            const card = link.closest(cardSelector) || link;
            if (seen.has(card)) continue;
            seen.add(card);
            // Prefer a real preview link, even when a Play control precedes it.
            const paths = [link, ...card.querySelectorAll('a[href]')].filter(enabled).map(pathOf);
            const path = paths.find(p=>p.startsWith('/title/')) || paths.find(Boolean);
            if (!path || seen.has(path)) continue;
            const title = [text(first(card,'.fallback-text,[data-uia=title-card-title],h3')),
                first(card,'img')?.alt,card.getAttribute('aria-label'),link.getAttribute('aria-label'),
                link.title,text(link)].map(clean)
                .find(t=>t && t.length <= 180 && !/^(?:watch|more info|play|resume|details)$/i.test(t));
            if (!title) continue;
            // Do not infer formats from artwork, the query, or a missing episode label.
            const {format, genres} = searchMetadata(card);
            seen.add(path);
            cards.push({name:title, path, artwork:artwork(card), kind:format, genres});
            if (cards.length >= 150) break;
        }
        return JSON.stringify(cards);
        """#
}
