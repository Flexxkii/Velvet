# Netflix playback test

Tested on 21 December 2026 using iNetflix revision `054d4c6` on macOS 27.3, Apple M5 Pro, built-in 3024 × 1964 Liquid Retina XDR display and AC power. The app opened Netflix directly in the system WKWebView with the default user agent. The user signed into the app and selected the profile.

## Active video

[Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554) resumed near the 139-second mark. Each position below is in seconds from the start of the episode. The readings come from Netflix's **Playing bitrate** and **Video Track** fields while playback was running in a window. Only selected non-identifying measurements are recorded.

| Player | Position (s) | Stream dimensions | Video (kbps) | Codec | Frames | Dropped |
| --- | ---: | ---: | ---: | --- | ---: | ---: |
| Chrome 159 | 100.897 | 1920 × 1080 | 2,114 | av01.0.04M.08 | 478 | 0 |
| Safari 27.3 | 139.684 | 3840 × 2160 | 11,388 | dvhe.05.01 | 1,435 | 0 |
| iNetflix | 148.566 | 1280 × 720 | 425 | dvhe.05.01 | 237 | 0 |
| iNetflix | 169.124 | 1920 × 1080 | 604 | dvhe.05.01 | 754 | 0 |
| iNetflix | 175.142 | 1920 × 1080 | 860 | dvhe.05.01 | 895 | 0 |
| iNetflix | 189.180 | 3840 × 2160 | 3,205 | dvhe.05.01 | 1,227 | 0 |
| iNetflix | 192.189 | 3840 × 2160 | 3,205 | dvhe.05.01 | 1,321 | 0 |
| iNetflix | 198.962 | 3840 × 2160 | 7,460 | dvhe.05.01 | 1,462 | 0 |

## Result

**The prototype streamed 4K Dolby Vision.** Netflix reported HDR support enabled and a Dolby Vision video track at 23.976 fps. The first 4K sample was about 50 seconds after resuming. The app's native readout matched the player. With the diagnostics hidden, the WebKit video element also reported 3840 × 2160. The final live sample had zero dropped frames and zero corrupted frames.

The earlier Safari and Chrome tests used the same episode. These samples compare resolution and format. The players were at different positions and stages of adaptive streaming, so the bitrates cannot establish a quality difference. The prototype was buffering 17,680 kbps while still playing 425 kbps at 720p. Only the playing bitrate appears in the table.

This verifies the stream delivered on this Mac with this account and title. The built-in screen scales the image to fit. No independent panel luminance or tone-mapping measurement was made. The episode was left paused at 03:19 with the player unmuted and Netflix diagnostics closed.

## Verification

The local release build passed signature checks and all 11 automated tests. The live test also exercised sign-in, episode navigation, the summary toggle, diagnostics, mute and pause. Codex implemented and ran the prototype, with a second agent contributing the playback parser and tests and a separate agent reviewing the code. Review changes covered redirect checks and incomplete diagnostic rows.
