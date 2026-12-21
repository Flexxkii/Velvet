package enum PlayerReadout {
    // Only the visible player’s four diagnostic rows cross into the app. No login,
    // device, session, or license data is collected. The page is never modified.
    package static let script = #"""
    (() => {
        if (location.origin !== 'https://www.netflix.com' || !/^\/watch\/\d+$/.test(location.pathname)) return {};
        const result = {};
        const video = [...document.querySelectorAll('video')].find(v =>
            v.videoWidth && v.videoHeight && v.getClientRects().length);
        if (video) result.dimensions = video.videoWidth + ' × ' + video.videoHeight;
        for (const box of document.querySelectorAll('textarea')) {
            if (!box.getClientRects().length || !/^(Playing bitrate \(a\/v\):|Video Track: Codec:)/m.test(box.value)) continue;
            result.report = box.value.split(/\r?\n/).filter(line =>
                /^(Rendering state|Playing bitrate \(a\/v\)|Video Track|HDR support):/.test(line)).join('\n');
            break;
        }
        return result;
    })()
    """#
}
