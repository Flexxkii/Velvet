package enum PlayerReadout {
    // Only visible playback measurements cross into the app. No login, device,
    // session, or license data is collected. The page is never modified.
    package static func script(includeDiagnostics: Bool) -> String {
        #"""
        (() => {
            if (location.origin !== 'https://www.netflix.com' || !/^\/watch\/\d+$/.test(location.pathname)) return {};
            const result = {};
            function visible(element) {
                const rect = element.getBoundingClientRect();
                if (!rect.width || !rect.height || rect.right <= 0 || rect.bottom <= 0 ||
                    rect.left >= innerWidth || rect.top >= innerHeight ||
                    getComputedStyle(element).visibility !== 'visible') return false;
                for (let node = element; node; node = node.parentElement) {
                    if (getComputedStyle(node).opacity === '0') return false;
                }
                return true;
            }
            const video = [...document.querySelectorAll('video')].find(v =>
                v instanceof HTMLVideoElement && v.videoWidth && v.videoHeight && visible(v));
            if (video) {
                result.state = video.ended ? 'Ended' : video.paused ? 'Paused' :
                    video.readyState < HTMLMediaElement.HAVE_FUTURE_DATA ? 'Buffering' : 'Playing';
            }
            if (!\#(includeDiagnostics)) return result;
            if (video) {
                result.width = String(video.videoWidth);
                result.height = String(video.videoHeight);
                result.dimensions = result.width + ' × ' + result.height;
            }
            for (const box of document.querySelectorAll('textarea')) {
                if (!visible(box) || !/^(Playing bitrate \(a\/v\):|Video Track: Codec:)/m.test(box.value)) continue;
                result.report = box.value.split(/\r?\n/).filter(line =>
                    /^(Rendering state|Playing bitrate \(a\/v\)|Video Track|HDR support):/.test(line) ||
                    /^(?:Total (?:Dropped )?Frames:\s*\d+|Framerate:\s*\d+(?:\.\d+)?)\s*$/.test(line)).join('\n');
                break;
            }
            return result;
        })()
        """#
    }
}
