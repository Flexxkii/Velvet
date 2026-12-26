package enum PlayerCue: String, CaseIterable {
    case intro, recap, next

    // Only the opt-in end card can advance episodes. The normal transport
    // "Next episode" button is present throughout playback and is excluded.
    package static let detect = #"""
        function usable(button) {
            if (!visible(button) || playerDisabled(button)) return false;
            const rect = button.getBoundingClientRect();
            return button.contains(document.elementFromPoint(rect.x + rect.width/2, rect.y + rect.height/2));
        }
        const postplay = '[data-uia="postplay"],.watch-video--seamless-label,.watch-video--postplay';
        function creditsButton() {
            if (!video || blocked || video.paused || video.ended || document.hidden) return;
            for (const button of document.querySelectorAll('button,[role="button"]')) {
                const id = button.getAttribute('data-uia') || '';
                const label = (button.getAttribute('aria-label') || button.textContent || '').trim();
                if ((/^(?:postplay-)?watch-credits(?:-seamless)?(?:-button)?$/.test(id) ||
                    (button.closest(postplay) && /^watch credits$/i.test(label))) && usable(button)) return button;
            }
        }
        function playerCue() {
            if (!video || blocked || (video.paused && !video.ended) || document.hidden) return;
            for (const button of document.querySelectorAll('button,[role="button"]')) {
                if (button.disabled || button.getAttribute('aria-disabled') === 'true') continue;
                const id = button.getAttribute('data-uia') || '';
                const label = (button.getAttribute('aria-label') || button.textContent || '').trim();
                let kind;
                if (/^(?:player-)?skip-intro(?:-button)?$/.test(id) || /^skip intro$/i.test(label)) kind = 'intro';
                if (/^(?:player-)?skip-recap(?:-button)?$/.test(id) || /^skip recap$/i.test(label)) kind = 'recap';
                if (/^(?:next-episode-seamless-button|next-episode-button-postplay|postplay-next-episode(?:-button)?)$/.test(id)
                    || (button.closest(postplay) &&
                        /^next episode$/i.test(label))) kind = 'next';
                if (kind && (!video.ended || kind === 'next') && usable(button)) return {kind, button};
            }
        }
        """#

    package static let confirm = #"""
        \#(PlayerReadout.player)
        \#(detect)
        const cue = playerCue();
        if (!currentPlayer(expectedPath) || !cue || cue.kind !== kind || (!video.ended && video.readyState < 3)) return false;
        document.velvetSceneSeek?.abort();
        cue.button.click();
        return true;
        """#

    package static let watchCredits = #"""
        \#(PlayerReadout.player)
        \#(detect)
        if (!currentPlayer(expectedPath)) return false;
        const credits = creditsButton();
        if (!credits) return false;
        document.velvetSceneSeek?.abort();
        credits.click();
        return true;
        """#
}
