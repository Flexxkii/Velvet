package enum CaptionReadout {
    // Match only the rendered text in Netflix's timed-text containers.
    // Never inspect caption contents, media text tracks or image captions.
    package static let appearance = #"""
        \#(PlayerReadout.player)
        if (!video || blocked || location.pathname !== expectedPath) return false;
        const old = window.iNetflixCaptionSheet;
        if (old) {
            document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== old.sheet);
            delete window.iNetflixCaptionSheet;
        }
        if (!rules) return true;
        const sheet = new CSSStyleSheet();
        sheet.replaceSync(`
            :is(.player-timedtext,.player-timedtext-text-container,[data-uia="player-timedtext"],
                [data-uia="subtitle-text"]) :is(span,b,i):not(:has(span,b,i,svg,canvas,img)),
            :is(.player-timedtext-text-container,[data-uia="subtitle-text"]):not(:has(*)) {
                ${rules}
            }
        `);
        document.adoptedStyleSheets.push(sheet);
        window.iNetflixCaptionSheet = {sheet, token: captionToken};
        return true;
        """#

    package static let clear = #"""
        if (location.origin !== 'https://www.netflix.com') return;
        const current = window.iNetflixCaptionSheet;
        if (current?.token === captionToken) {
            document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== current.sheet);
            delete window.iNetflixCaptionSheet;
        }
        for (const video of document.querySelectorAll('video')) {
            if (video.iNetflixMuteCaptions?.token === captionToken) delete video.iNetflixMuteCaptions;
        }
        """#
}
