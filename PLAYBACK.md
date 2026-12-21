# Netflix playback test

## iNetflix 0.6.0

**Netflix delivered a 3840 × 2160 Dolby Vision stream in the main window, immersive view, macOS full screen and Mini Player.** The signed local build played [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554) on 21 December 2026 on an Apple M5 Pro running macOS 27.3 with its built-in Liquid Retina XDR display. The app retained the same WKWebView, default user agent and Netflix player across window changes.

### Live measurements

The following readings were taken during one continuous build 6 session after reopening a scene from Quick Actions. The final episode list interaction changes are covered separately below. Netflix reported Playing, codec dvhe.05.01, 23.976 fps, HDR support enabled and zero corrupted frames at each checkpoint. Frame counts are cumulative.

| Mode | Position (s) | Stream dimensions | Video (kbps) | Frames | Dropped |
| --- | ---: | ---: | ---: | ---: | ---: |
| After opening a saved scene | 780.732 | 3840 × 2160 | 7,460 | 265 | 0 |
| Main window with Playback Information | 789.749 | 3840 × 2160 | 7,460 | 455 | 0 |
| Immersive, controls hidden | 798.776 | 3840 × 2160 | 7,460 | 679 | 0 |
| Native macOS full screen | 803.195 | 3840 × 2160 | 11,388 | 811 | 0 |
| Mini Player with Playback Information | 807.394 | 3840 × 2160 | 11,388 | 901 | 2 |
| Main window after restoring | 810.399 | 3840 × 2160 | 17,680 | 948 | 2 |

The Live panel matched Netflix at 789.749 seconds. At the Session checkpoint, the app estimated two seconds to first playback, one second from first playback to 4K, a single change from 1920 × 1080 to 3840 × 2160 and no observed rebuffers. At that point 13 of 18 playing samples had bitrate readings, all 7.46 Mbps. The bitrate increased later in the session. Trends displayed four charts with explicitly missing samples. These values depend on polling and the time Netflix diagnostics are visible. A separate earlier run took 16.5 seconds to reach 4K.

The codec and resolution identify the incoming stream. The window scales it to fit. Panel brightness and HDR tone mapping were not measured. macOS full screen used Control-Command-F. Netflix’s own element full-screen window is a separate mode.

### Feature checks

- The app migrated the saved 0.5 episode and retained the signed-in WebKit session. Continue Watching showed episode progress, remaining time and a resume action. A test bookmark displayed Netflix artwork. The profile’s two language fields appeared after Home identified the active viewer. The automation switches, automatic full screen and finish clock defaulted to off.
- ⌘K filtered local results and opened the library using Return. ⌘B captured a named scene at 12:57. After relaunch, searching for its name and pressing Return opened the episode. Netflix’s scrubber reported 777.661 seconds, followed by advancing 4K playback. The temporary bookmarks were deleted and the empty list verified. Earlier integration testing caught an ignored timeline click. The app now checks the resulting time and gives a manual timestamp when it cannot confirm the jump.
- ⌘E showed all four second-season chapters, the current selection and its visible synopsis. ⇧⌘A opened Netflix’s Audio & Subtitles panel. ⇧⌘S was invoked twice. The exact selected subtitle was not independently identified in the accessibility tree.
- During repeated testing one catalogue load stalled before presenting the personalized rows. A fresh launch and navigation back to Home restored the catalogue. A direct watch link also showed Netflix’s initial Play screen during one run. Opening the named scene from the recognized profile subsequently started playback successfully.

### Final build and verification scope

After the last episode navigation change, the signed app displayed the four Season 2 chapters and the native Seasons control. Selecting Season 1 showed all eight episode titles, from One Planet through Forests. The same test episode remained paused. The app uses the list’s focus state to confirm the intended option before sending Return. A direct click alone had left the previous season visible in an earlier build.

During this final test the initial episode load needed a reload. Playback started at 1920 × 1080 with Dolby Vision and the finish clock appeared. The Mac control session disconnected while the title continued playing muted. After reconnecting, Netflix reported 3840 × 2160 at 17,680 kbps, dvhe.05.01, 23.976 fps and 4 dropped frames out of 7,528 with zero corrupted frames. The original audio setting and both optional display settings were restored, diagnostics closed and the paused scrubber returned to 724.113 seconds, within a tenth of a second of the starting position. Home showed the episode with 39 minutes remaining.

All 112 release tests passed across the two targets. The local ad hoc signature and both property lists verified. Build 6 targets macOS 14 with SDK 27.3. Only macOS 27.3 was exercised live. Isolated tests cover opt-in skip countdowns and cancellation, end-of-episode timer precedence, language selection, season transitions, buffered and timeline seeks, profile separation, history migration, sign-out cleanup, full-screen state transitions and sanitized report output. No live account change, automatic skip, end-of-episode advance or language preference restoration was forced. The exact automatic full-screen entry and exit, idle cursor visibility, VoiceOver and the 0.6 save panel were not independently verified. The manual full-screen test is recorded above.

Codex implemented and verified the library, bookmarking, automation and app integration. The episode, language and quality agents contributed the navigator, language controls, Quick Actions, immersive controls, diagnostics and focused tests. Independent review identified account-boundary cleanup, completion on postplay transitions, stale season results and seeking with a hidden timeline. The release includes the corresponding corrections.

## iNetflix 0.5.0

**Verified a 3840 × 2160 Dolby Vision stream in the standard window, immersive view, macOS full screen and Mini Player.** The app played [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554) on 21 December 2026 on an Apple M5 Pro running macOS 27.3 with its built-in Liquid Retina XDR display. The WKWebView retained the default user agent and Netflix’s own playback pipeline.

### Final build

These measurements come from a single session of build 5. Netflix’s playing bitrate line identified dvhe.05.01 at 23.976 fps while rendering was active. HDR support was enabled and there were zero corrupted frames throughout. Frame counts are cumulative.

| Mode | Position (s) | Stream dimensions | Video (kbps) | Frames | Dropped |
| --- | ---: | ---: | ---: | ---: | ---: |
| Resume from the sidebar | 660.720 | 1920 × 1080 | 860 | 154 | 0 |
| Standard window with Playback Information | 688.544 | 3840 × 2160 | 3,205 | 802 | 0 |
| Immersive, controls hidden | 694.559 | 3840 × 2160 | 7,460 | 933 | 0 |
| Native macOS full screen | 698.952 | 3840 × 2160 | 7,460 | 1,070 | 0 |
| Mini Player with Playback Information | 707.429 | 3840 × 2160 | 11,388 | 1,199 | 1 |
| Mini Player after two seeks and resume | 713.889 | 3840 × 2160 | 17,680 | 1,429 | 1 |
| Main window after restoring | 718.901 | 3840 × 2160 | 17,680 | 1,581 | 1 |

The panel reported an estimated 2.1 seconds to first playback and no sampled rebuffers. The native and Netflix measurements matched at 688.544, 698.952 and 707.429 seconds. With the Netflix controls hidden, the native skip buttons moved the paused title from 711.191 seconds to 701.192 and back to 711.193. Playback resumed in Mini Player before returning to the main window. Minimizing paused the video at 719.403 seconds and restoring kept it paused. Audio was restored, diagnostics closed and Home displayed the correct title with 39 minutes remaining.

The 4K measurement describes the incoming stream. The window scales it to fit. Panel brightness and HDR tone mapping were not measured. Netflix’s own F-key full-screen window did not expose diagnostic text to the Mac accessibility tool. The native full-screen sample above used Control-Command-F.

### Feature checks

- The signed-in WebKit session survived relaunches. The native Continue Watching row showed the episode and remaining time after profile recognition. In one run the saved position was 608.755 seconds and the resumed episode was playing at 609.190. The test did not require a different profile or account.
- The five Settings tabs, ⌘/ shortcut guide, ⌘L watch link, Space, mute, keyboard seeks, Mini Player controls, and 15-minute and end-of-episode timers were exercised. Both timers displayed remaining time and were cancelled. Retry was briefly enabled for testing and restored to off. Automatic resume and automatic quit remained off.
- Mini Player measured 512 × 288 points at Medium and 384 × 216 at Small. An early seek test exposed a stall outside the buffered range. The revised player uses Netflix’s own controls for ten-second seeks. A separate stress test with repeated backward and forward seeks while paused recorded 107 dropped frames at frame 589. Those results are separate from the uninterrupted run above.
- An export through the macOS save panel contained video and audio measurements, startup and rebuffer estimates and recent numeric samples. It excluded the title, position, account details and raw Netflix diagnostics.

### Verification scope

All 77 release tests passed across the Playback and iNetflix targets. Tests included isolated WebKit pages for visible, hidden and disabled controls, form focus, profile recognition, buffered position recovery and report filtering. Other checks covered retry caps, timer expiry and cancellation, audio output classification, system notifications, Mini Player geometry and the media command adapter. The local ad hoc signature and both property lists verified. The app targets macOS 14 and was built with SDK 27.3. Only macOS 27.3 was exercised live.

The Mac automation service timed out when opening the Dock and Control Center. Their actions, physical media keys, AirPods and headphone removal remain unverified live. No real lock, network outage, system sleep, automatic quit, episode boundary or account switch was forced. Profile recognition depends on visible Netflix labels. Local history uses the profile name, so matching names can share an entry. Clear local history in Advanced settings when changing accounts.

Codex implemented and verified the app integration. The Mini Player, quality and system agents implemented their respective components and focused tests. Independent review identified profile-switcher ambiguity, accidental resume after an offline pause, retry cancellation, buffered seeking and audio monitoring gaps. The release includes the corresponding corrections.

## iNetflix 0.4.0

**Verified 3840 × 2160 Dolby Vision in the main window and Mini Player** on 21 December 2026 on an Apple M5 Pro Mac running macOS 27.3 with its built-in Liquid Retina XDR display. The signed-in WebKit session played [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554). Netflix reported the following measurements on the playing bitrate line while rendering was active.

| Window state | Position (s) | Stream dimensions | Video (kbps) | Codec | Frames | Dropped |
| --- | ---: | ---: | ---: | --- | ---: | ---: |
| First integration build, after retry | 393.706 | 1920 × 1080 | 860 | dvhe.05.01 | 91 | 0 |
| Same stream after entering Mini Player | 404.719 | 1920 × 1080 | 860 | dvhe.05.01 | 320 | 0 |
| Mini Player with the information panel | 417.759 | 3840 × 2160 | 1,645 | dvhe.05.01 | 638 | 0 |
| Final build, main window after reload | 436.371 | 1920 × 1080 | 860 | dvhe.05.01 | 93 | 0 |
| Final build, Mini Player with ⌘I | 455.291 | 3840 × 2160 | 1,645 | dvhe.05.01 | 560 | 0 |
| Final build, main window in immersive mode | 459.254 | 3840 × 2160 | 3,205 | dvhe.05.01 | 654 | 0 |
| Final build, Mini Player with ⌘I | 468.282 | 3840 × 2160 | 7,460 | dvhe.05.01 | 839 | 0 |
| Final build, main window before ⌘M | 471.291 | 3840 × 2160 | 11,388 | dvhe.05.01 | 931 | 0 |

**Recovery.** The first startup stayed paused with no regular transport controls. The app offered Retry, which reloaded the title in the 512 × 320 point Mini Player. That load remained on a spinner. A second Retry in the main window started playback. No automatic reload occurred. The window title updated to “Our Planet · E1 · Chapter 1: World on the Move”.

**Controls.** The toolbar and Playback menu switched between 1180 × 740 and 512 × 320 points. Native Play and Pause worked. After minimizing through the Window menu and restoring the player, Netflix reported Paused at 435.107 seconds. The native panel matched Netflix at 23.976 fps with HDR support enabled and reported mp4a.40.5 stereo audio at 128 kbps. These measurements establish the stream format. Physical HDR brightness and tone mapping were not measured.

**Final build.** During an initial launch without normal Netflix controls, playback paused on leaving Mini Player. After one reload, the episode started normally. Two round trips with ⇧⌘M kept the same stream playing and preserved Netflix’s mute setting. At 468.282 seconds the native panel matched Netflix at 7.46 Mbps, with 45 recent samples. Netflix reported zero dropped or corrupted frames through frame 931. Pressing ⌘M paused the title at 472.005 seconds and restoring the window left it paused. I restored audio and the 2.5-second immersive delay, closed diagnostics and returned to Home with the sidebar visible.

**Automated checks.** All 47 release tests passed. These include startup and playback stalls, user pauses, title and audio extraction, play commands scoped to the current video, stale command rejection, elapsed time updates, quality history, sanitized copy text, Mini Player shortcut handling, and independent window and sidebar restoration. The Now Playing adapter was tested with a substitute output. Physical media keys and Control Center routing were not verified live. The local signature verified with a macOS 14 minimum and SDK 27.3. Live testing used macOS 27.3 only.

Codex implemented the window and player integration and ran the live checks. The recovery, media and playback agents contributed the stall detector, Now Playing adapter and quality panel with focused tests. Independent review identified blocking dialogs, unready video, sidebar persistence and minimize timing as edge cases.

## iNetflix 0.3.0

**Verified 3840 × 2160 Dolby Vision in immersive playback** on 21 December 2026 on the Apple M5 Pro Mac running macOS 27.3 with its built-in Liquid Retina XDR display. The signed-in WebKit session played [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554) with the default user agent. Each sample below uses Netflix’s playing bitrate during active playback.

| Window state | Position (s) | Stream dimensions | Video (kbps) | Codec | Frames | Dropped |
| --- | ---: | ---: | ---: | --- | ---: | ---: |
| Returned from Netflix full screen | 322.488 | 1920 × 1080 | 860 | dvhe.05.01 | 418 | 2 |
| Playback Information open | 327.501 | 3840 × 2160 | 1,645 | dvhe.05.01 | 512 | 2 |
| Immersive, quality badge disabled | 334.571 | 3840 × 2160 | 3,205 | dvhe.05.01 | 693 | 2 |
| Final build, immersive with Keep on Top | 385.488 | 3840 × 2160 | 17,680 | dvhe.05.01 | 97 | 0 |
| Final build, Playback Information open | 389.439 | 3840 × 2160 | 17,680 | dvhe.05.01 | 192 | 0 |
| Final build, immersive with normal settings | 393.451 | 3840 × 2160 | 17,680 | dvhe.05.01 | 280 | 0 |

The first three samples came from a run that included a pause and resume in Netflix full screen. After returning to the app window, the information panel and Netflix agreed on the codec, resolution, 23.976 fps and HDR support. The two dropped frames were already present at the first sample. Netflix reported zero corrupted frames. Stream data identifies the encoded video. Panel brightness and HDR tone mapping were not measured.

The final build needed one reload (⌘R) when the test episode stayed paused at startup. Netflix initially showed zero total frames despite an advancing playback position. The last three samples were taken once the counter began advancing. At 389.439 seconds the native panel matched Netflix at 17.68 Mbps with zero dropped frames out of 192. With the panel and toolbar hidden the count advanced to 280, still with zero dropped or corrupted frames. I paused at 06:34, restored audio, dark appearance and the quality badge, closed diagnostics and returned to Home.

**Navigation and controls.** Live checks covered Home, Films, genre filters, search, the collapsed sidebar fallback, light and dark appearances, an immersive mode toggle, pause, top-edge interaction, and ⌘I from hidden controls. The sharing indicator occupied the window button area during manual review. A separate AppKit test checked all three standard buttons through a hide and restore cycle.

All 23 release tests passed, including isolated WebKit fixtures, the state-only video readout, window restoration and cancellation. The signed app targets macOS 14 and links against SDK 27.3. Only macOS 27.3 was exercised live.

Codex integrated and tested the release. The sidebar agent refined the native controls, the playback agent added catalogue fixtures, and the independent reviewer identified the WebKit full-screen window transition and toolbar hover cases addressed in this build.

## iNetflix 0.2.0

**Verified 3840 × 2160 Dolby Vision** on 21 December 2026 with macOS 27.3, the Apple M5 Pro and the built-in Liquid Retina XDR display. The app used Netflix’s own player with no user-agent changes. These measurements came from [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554) during active playback in a window.

| Launch path | Position (s) | Stream dimensions | Video (kbps) | Codec | Frames | Dropped |
| --- | ---: | ---: | ---: | --- | ---: | ---: |
| Search → Resume | 263.074 | 3840 × 2160 | 3,205 | dvhe.05.01 | 680 | 0 |
| Search → Resume | 266.081 | 3840 × 2160 | 7,460 | dvhe.05.01 | 773 | 0 |
| Playback menu, final build | 281.728 | 1920 × 1080 | 860 | dvhe.05.01 | 406 | 0 |
| Playback menu, final build | 294.765 | 3840 × 2160 | 3,205 | dvhe.05.01 | 731 | 0 |
| Playback menu, final build | 296.770 | 3840 × 2160 | 3,205 | dvhe.05.01 | 779 | 0 |

The final live sample matched the native panel at 4K, Dolby Vision, 23.976 fps, HDR enabled and zero dropped frames out of 779. Netflix reported zero corrupted frames. The built-in display scales the 4K stream. These checks do not measure physical HDR output.

One earlier menu launch needed a reload. That earlier run recorded three dropped frames during testing that included a full-screen transition. The subsequent catalogue run and final menu launch started directly. Playback was paused at 04:58, audio restored, diagnostics hidden and the app returned to Home. The signed-in WebKit session survived relaunches.

All 18 release tests passed, including URL routing, search encoding, diagnostic parsing and in-memory WebKit fixtures. The local signature verified with a macOS 14 minimum and SDK 27.3. Manual checks included sidebar hiding and restoration, first-keystroke focus, history, settings, the Keep on Top toggle and the playback panel. The UI was tested on macOS 27.3 only.

Codex implemented and tested the window and integrated contributions from the icon and playback agents. An independent review identified search focus and menu availability issues. The final build routes Command-F to native search before the video can interpret F as full screen.

## Original prototype

Tested on 21 December 2026 using iNetflix revision `054d4c6` on macOS 27.3, Apple M5 Pro, built-in 3024 × 1964 Liquid Retina XDR display and AC power. The app opened Netflix directly in the system WKWebView with the default user agent. The user signed into the app and selected the profile.

### Active video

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

### Result

**The prototype streamed 4K Dolby Vision.** Netflix reported HDR support enabled and a Dolby Vision video track at 23.976 fps. The first 4K sample was about 50 seconds after resuming. The app's native readout matched the player. With the diagnostics hidden, the WebKit video element also reported 3840 × 2160. The final live sample had zero dropped frames and zero corrupted frames.

The earlier Safari and Chrome tests used the same episode. These samples compare resolution and format. The players were at different positions and stages of adaptive streaming, so the bitrates cannot establish a quality difference. The prototype was buffering 17,680 kbps while still playing 425 kbps at 720p. Only the playing bitrate appears in the table.

This verifies the stream delivered on this Mac with this account and title. The built-in screen scales the image to fit. No independent panel luminance or tone-mapping measurement was made. The episode was left paused at 03:19 with the player unmuted and Netflix diagnostics closed.

### Verification

The local release build passed signature checks and all 11 automated tests. The live test also exercised sign-in, episode navigation, the summary toggle, diagnostics, mute and pause. Codex implemented and ran the prototype, with a second agent contributing the playback parser and tests and a separate agent reviewing the code. Review changes covered redirect checks and incomplete diagnostic rows.
