package enum PlayerCue: String, CaseIterable {
    case intro, recap, next

    // Only the opt-in end card can advance episodes. The normal transport
    // "Next episode" button is present throughout playback and is excluded.
    package static let detect = #"""
        function playerCue() {
            if (!video || blocked || video.paused || video.ended || document.hidden) return;
            for (const button of document.querySelectorAll('button,[role="button"]')) {
                if (button.disabled || button.getAttribute('aria-disabled') === 'true') continue;
                const id = button.getAttribute('data-uia') || '';
                const label = (button.getAttribute('aria-label') || button.textContent || '').trim();
                let kind;
                if (/^(?:player-)?skip-intro(?:-button)?$/.test(id) || /^skip intro$/i.test(label)) kind = 'intro';
                if (/^(?:player-)?skip-recap(?:-button)?$/.test(id) || /^skip recap$/i.test(label)) kind = 'recap';
                if (/^(?:next-episode-seamless-button|next-episode-button-postplay|postplay-next-episode(?:-button)?)$/.test(id)
                    || (button.closest('[data-uia="postplay"],.watch-video--seamless-label') &&
                        /^next episode$/i.test(label))) kind = 'next';
                if (!kind || !visible(button)) continue;
                const rect = button.getBoundingClientRect();
                const hit = document.elementFromPoint(rect.x + rect.width/2, rect.y + rect.height/2);
                if (hit && button.contains(hit)) return {kind, button};
            }
        }
        """#

    package static let confirm = #"""
        \#(PlayerReadout.player)
        \#(detect)
        const cue = playerCue();
        if (location.pathname !== expectedPath || !cue || cue.kind !== kind || video.readyState < 3) return false;
        cue.button.click();
        return true;
        """#
}
