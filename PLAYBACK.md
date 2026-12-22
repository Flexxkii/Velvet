# Velvet playback tests

## 4K on an external display

**Velvet 1.2.0 kept a 3840 × 2160 Dolby Vision stream when Mini Player moved between the MacBook and an external 4K monitor over HDMI.** Netflix started at 1080p and reached 4K after 18.8 seconds of playback. That was the only resolution change Velvet recorded. The stream stayed at 4K when Cinema Mode filled the external display again.

### Test setup

On 22 December 2026, an M5 Pro MacBook running macOS 27.3.1 played [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554). An AOC AGON PRO AG326UD was connected directly to the Mac’s HDMI port as an extended display at 3840 × 2160 and 165 Hz. The MacBook stayed open. HDR was enabled in macOS, and the monitor used its DisplayHDR preset.

To repeat the test, choose the external monitor under **Settings → Interface → Preferred display** in Velvet. Open [Netflix’s diagnostics and Playback Information](docs/guide.md#checking-stream-quality), let the stream reach 4K, then move Mini Player between screens and return to Cinema Mode. Check the playing resolution and video codec after each move.

### Velvet 1.2.0 (build 13)

The tested app matched the one in the [published 1.2.0 disk image](https://github.com/Flexxkii/Velvet/releases/tag/v1.2.0). Netflix reported Dolby Vision (`dvhe.05.01`) at 23.976 fps at every checkpoint. Frame counts are cumulative.

| Screen and mode | Stream | Video (kbps) | Frames | Dropped |
| --- | --- | ---: | ---: | ---: |
| Startup | 1920 × 1080 | 860 | 139 | 0 |
| AOC, Cinema Mode | 3840 × 2160 | 1,645 | 466 | 2 |
| AOC, Cinema Mode | 3840 × 2160 | 7,460 | 690 | 2 |
| AOC, Mini Player | 3840 × 2160 | 7,460 | 929 | 2 |
| Built-in display, Mini Player | 3840 × 2160 | 7,460 | 1,074 | 2 |
| AOC, Mini Player | 3840 × 2160 | 7,460 | 1,170 | 2 |
| AOC, Cinema Mode | 3840 × 2160 | 7,460 | 1,360 | 3 |
| AOC, Cinema Mode | 3840 × 2160 | 7,460 | 1,650 | 3 |

At the one-minute check, Velvet reported zero rebuffers and Dolby Vision for all 56.7 seconds with a codec reading. Another 4.2 seconds lacked codec evidence. Netflix reported zero corrupted frames at every 4K checkpoint.

### Longer HDMI test on a development build

A separate local build labelled 1.1.1 (12) reached **17.68 Mbps** in 4K Dolby Vision. It differed from the published 1.1.1 build. The player had 132.9 seconds of video buffered at the first external Cinema Mode check. It was still playing 4K at the same bitrate 138.9 seconds later, beyond that initial buffer. Velvet recorded zero rebuffers across the run.

### What the measurements show

These readings describe the stream Netflix delivered. [Apple documents](https://support.apple.com/en-gb/102205) that macOS converts Dolby Vision to HDR10 for external HDR10 displays such as the [AG326UD](https://www.aoc.com/api/asset/pi34959?ext=pdf&name=AG326UD_English#page=14). The test did not measure the HDMI signal, negotiated HDCP version, panel brightness or tone mapping. USB-C, docks and other monitors remain untested.

## Velvet 1.0.0

For the downloadable, unnotarized Apple silicon DMG, use the checksum on the [GitHub release](https://github.com/Flexxkii/Velvet/releases/tag/v1.0.0). The checksums below identify the earlier local test archives, which predate the new installer layout.

The renamed app uses the same macOS bundle identifier and sandbox. After relaunch, Home showed the same signed-in profile and exact resume position. The sidebar, app menu and About panel all showed Velvet. All 242 release tests passed across 34 suites. Both packaged copies passed signature checks and matched the app in `build/Velvet.app`.

| File | SHA-256 |
| --- | --- |
| Velvet-1.0.0.dmg | `6ce13791d7aedb9ea98377d61e582c0b0b83bec5c1a7041af1c796e7a95c3cf5` |
| Velvet-1.0.0.zip | `82690b22ecbc8ef2beae987505b4048bd8ae909cd393fbe30dd8aed33d5a80d6` |

The playback measurements below predate the rename. Git revision [`a825f75`](https://github.com/Flexxkii/Velvet/commit/a825f75a6a5458893b46630813b990d538755711) records the original filenames and checksums.

## Original 1.0.0 release

Tested on 21 December 2026 on an Apple M5 Pro running macOS 27.3 with the built-in Liquid Retina XDR display. The episode was [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554). Netflix supplied the protected stream in the original WKWebView with WebKit’s default session and user agent. These measurements describe the incoming video. They do not measure display brightness, physical 4K pixels or HDR tone mapping.

### Packaged release

**Version 1.0.0 (build 10) received 3840 × 2160 Dolby Vision in the standard window, embedded Home player, floating Mini Player and Cinema Mode.** Netflix reported Playing at 23.976 fps with `dvhe.05.01` and HDR support at every checkpoint below. The signed app was identical to the app extracted from the ZIP and the one mounted from the DMG. The catalogue and episode loaded without a manual retry on this run.

| Mode | Position (s) | Stream | Video (kbps) | Frames | Dropped | Corrupted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Standard, 2360 × 1480 | 732.448 | 1920 × 1080 | 860 | 241 | 0 | 0 |
| Embedded player on Home | 740.472 | 3840 × 2160 | 1,645 | 426 | 0 | 0 |
| Restored player | 741.473 | 3840 × 2160 | 1,645 | 472 | 0 | 0 |
| Embedded after extended playback | 1052.600 | 3840 × 2160 | 17,680 | 7,910 | 0 | 0 |
| Collapsed on Home | 1061.704 | 3840 × 2160 | 17,680 | 8,120 | 0 | 0 |
| Restored player | 1067.719 | 3840 × 2160 | 17,680 | 8,292 | 0 | 0 |
| Mini Player, 1024 × 576 | 1069.725 | 3840 × 2160 | 17,680 | 8,337 | 0 | 0 |
| Cinema Mode, 3024 × 1898 | 1074.736 | 3840 × 2160 | 17,680 | 8,449 | 2 | 0 |
| Mini Player, 1024 × 576 | 1078.747 | 3840 × 2160 | 17,680 | 8,523 | 3 | 0 |
| Restored window, 2360 × 1480 | 1083.764 | 3840 × 2160 | 17,680 | 8,601 | 3 | 0 |

Playback Information recorded **2.1 seconds to first playback, 17.1 seconds to 4K and zero rebuffers**. The resolution was 4K for 342.1 of 358 measured seconds (95.6%). Another 1.2 seconds lacked resolution evidence. The codec indicated Dolby Vision for 350.9 of 350.9 measured seconds. Another 8.3 seconds lacked codec evidence. The average measured video bitrate was 16.565 Mbps. The native cumulative counter agreed with Netflix on all three dropped frames. The comparable playback intervals accounted for 3 of 8,506 frames.

The computer control session restarted during the Home test. Playback continued in the same window. After reconnecting I verified the player state and completed the window transitions. I restored the original position at 724.113 seconds and confirmed Paused and volume at 100%. The final deliberate seek increased the Netflix drop count to 185 of 8,897, with zero corrupted frames. I closed diagnostics, left the player and returned to Home. The original episode showed 39 minutes remaining.

Home’s accessibility scroll value was 0.78975 before and after switching to Search and back. During active playback it was 0.63059 before and after leaving Home for the player and returning. Customize Home showed the three sizes, grid option, visibility controls and defaults. About displayed version 1.0.0 (10).

### Earlier release candidate

The signed release candidate started the episode from native Home using the existing Netflix sign-in. Playback Information measured **2.0 seconds to first playback and 16.7 seconds from playback to 4K**. Once Netflix reached 3840 × 2160 it stayed there across Home, both embedded sizes, the regular window, floating Mini Player, Cinema Mode and the direct transition back to Mini Player. There was no manual retry during this episode. The readings below came from Netflix’s visible diagnostics. The codec was `dvhe.05.01`, HDR support was true, and the frame rate was 23.976 fps at each checkpoint. Window sizes are screenshot pixels.

| View | Position (s) | Stream | Video (kbps) | Frames | Dropped | Corrupted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Standard window | 730.849 | 1920 × 1080 | 860 | 229 | 0 | 0 |
| Embedded player on Home | 742.779 | 3840 × 2160 | 1,645 | 508 | 0 | 0 |
| Collapsed on Home | 745.727 | 3840 × 2160 | 3,205 | 553 | 0 | 0 |
| Expanded on Home | 746.827 | 3840 × 2160 | 3,205 | 601 | 0 | 0 |
| Standard window | 751.744 | 3840 × 2160 | 7,460 | 696 | 0 | 0 |
| Mini Player, 1024 × 576 | 756.758 | 3840 × 2160 | 11,388 | 832 | 0 | 0 |
| Cinema Mode, 3024 × 1898 | 759.772 | 3840 × 2160 | 11,388 | 915 | 1 | 0 |
| Mini Player, 1024 × 576 | 765.790 | 3840 × 2160 | 17,680 | 1,011 | 3 | 0 |
| Standard window, 2360 × 1480 | 772.955 | 3840 × 2160 | 17,680 | 1,196 | 3 | 0 |

At the Session check, 31.5 of 47.1 seconds with measured resolution were in 4K. Netflix reported Dolby Vision throughout the 40.9 seconds with codec evidence. Another 7.3 seconds lacked codec evidence. The monitor recorded no rebuffers. I paused and restored the original position at 724.113 of 3051.715 seconds. Volume remained at 100%. The cumulative Netflix drop count grew to 95 of 1,516 frames during the deliberate restoration seeks, with zero corrupted frames.

The candidate’s session panel reported zero drops over its comparable intervals although Netflix reported three cumulative drops. In a live transition the dropped counter advanced before the frame total. The release keeps the frame baseline while the total is unchanged during continuous playback, shows the source’s cumulative counter alongside comparable intervals and identifies embedded playback in transition events. A regression test reproduces the out-of-order frame counters.

### Interface and recovery checks

- The first development launch stalled while loading the catalogue. The recovery notice appeared. Quitting and reopening worked without clearing the WebKit session. The underlying cause is unknown. A macOS prompt or stalled catalogue may still need manual attention.
- The welcome panel appeared once. Settings search for “Cinema” selected Interface and exposed display selection, fade, exit and secondary-screen controls. Switch Profile opened Netflix’s account menu. I left the selected profile unchanged.
- The first search attempt failed to recognize the active viewer on Netflix’s search page. After correcting recognition, typing “Our Planet” showed one local match while the web view remained at Browse. Explicit submission produced 49 combined results. The native detail sheet showed two seasons and four episodes in the selected season. Closing it restored all 49 results, with a genre filter. I removed the temporary local search. Netflix may retain submitted searches.
- Back restored Home with the correct 39 minutes remaining. Cached details offered Favourite and Up Next without navigating away. The candidate only partly restored scrolling after a sidebar transition, so the release checks the position again after layout and respects intervening user scrolling.

### Verification scope and build

The release test run passed **242 tests across 34 suites**. The build targets macOS 14 and links the macOS 27.3 SDK with Apple Swift 6.4.4. The property lists, strict code signatures, DMG integrity, Applications link, ZIP integrity and recursive comparisons against the built app all passed. This local build is ad hoc signed. No Developer ID Application identity was available for distribution signing and notarization.

| File | SHA-256 |
| --- | --- |
| Original 1.0.0 DMG | `7d24e223e5dabf8d1275ce03b95a9729ab00952968b6bd55ba8c3414301db57e` |
| Original 1.0.0 ZIP | `21b0fb87d2374b0482573e8bf2799569f70a55821461e91eff349568b27ebab9` |

Live tests used the internal display on macOS 27.3. External monitor selection and dimming, physical media keys, hardware authentication, other profiles, end-of-episode autoplay, repeat replay, forced sleep and network outages, a full VoiceOver session, Reduce Motion and increased contrast were not exercised on the live account. No separate CPU or memory benchmark was run. Catalogue cards, metadata and controls depend on Netflix’s visible page. The session cache is bounded and scoped to the viewer. Submitting a new Netflix search or loading a different catalogue during playback navigates the single player away from the video.

Codex implemented Home, embedded playback, profile settings, the native shell, icon and packaging, integrated the work and ran live playback tests. The languages06 worker contributed native search, mini09 contributed Cinema Mode and window transitions, and review07 contributed playback recovery, Smart Replay and Smart Up Next. The review09 worker independently reviewed the changes. Follow-up fixes covered profile identification, clearing cached data, library navigation during episode selection, screen transitions, App Lock and access to the last row behind the embedded video.

## Version 0.9.0

**The packaged app received 3840 × 2160 Dolby Vision in a standard window, immersive playback, Mini Player and Cinema Mode.** One manual Retry was needed before the player started. Once it started, the same stream continued through the window changes. These measurements describe the incoming Netflix stream on this Mac. They do not measure display brightness or HDR tone mapping.

Tested 21 December 2026 on an Apple M5 Pro running macOS 27.3 with the built-in Liquid Retina XDR display. The test video was [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554). The update retained the existing Netflix login and local 0.8 progress. All modes use the same WKWebView with WebKit’s default data store and user agent.

### Packaged release

Native Home opened the Our Planet detail sheet. Resume navigated to the correct Netflix watch page. WebKit stalled at 30% loading, and the app offered Retry. Choosing it brought up the episode with the full Netflix controls. The cause of the delay was not established. The app did not request credentials or change automatic retry preferences.

Netflix reported Playing at 23.976 fps with video codec dvhe.05.01 and HDR support enabled at all checkpoints below. All rows are from one playback session. Window dimensions are screenshot pixels. Frame counts are cumulative.

| Mode | Position (s) | Stream dimensions | Video (kbps) | Frames | Dropped | Corrupted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Window after Retry | 727.192 | 1920 × 1080 | 860 | 154 | 0 | 0 |
| Immersive window, 2360 × 1480 | 742.421 | 3840 × 2160 | 1,645 | 477 | 0 | 0 |
| Mini Player, 1024 × 576 | 746.272 | 3840 × 2160 | 3,205 | 564 | 0 | 0 |
| Mini Player after audio popover | 752.790 | 3840 × 2160 | 7,460 | 746 | 0 | 0 |
| Restored window | 756.619 | 3840 × 2160 | 7,460 | 827 | 0 | 0 |
| Cinema Mode, 3024 × 1898 | 759.031 | 3840 × 2160 | 11,388 | 905 | 0 | 0 |
| Cinema Mode, toolbar hidden | 761.036 | 3840 × 2160 | 11,388 | 951 | 0 | 0 |
| Restored window, 2360 × 1480 | 764.428 | 3840 × 2160 | 17,680 | 1,042 | 0 | 0 |
| After Playback Information | 768.439 | 3840 × 2160 | 17,680 | 1,090 | 0 | 0 |

The native monitor recorded **16.5 seconds to 4K** from first playback. At the final panel check, 28.2 of 43.7 seconds with measured resolution were in 4K (64.5%). All 34.5 seconds with known codec were Dolby Vision. There was another 1 second without resolution evidence and 10.3 seconds without codec evidence. Closing Netflix diagnostics to use track controls creates a gap in codec readings. The panel recorded no rebuffering.

I paused and restored the original position at 724.113 seconds and Netflix volume at 100% unmuted. After the restoration seek, the cumulative counters were 173 dropped and zero corrupted out of 1,477 frames. The table above ends before that seek. I closed diagnostics and returned the app to Home, where the episode showed 39 minutes remaining.

### Live feature checks

- Home showed seven personalized rows from the signed-in catalogue on one launch. Titles and row counts vary. The Our Planet detail sheet displayed artwork, metadata, a synopsis and per-episode thumbnails. The season picker switched between eight and four episodes. The local progress bar matched the saved 23.73% position, and Home showed episode 1 of 4. A first pass had included unrelated collection cards. Filtering those cards and resolving nested Play buttons corrected the list and restored Resume.
- Netflix’s diagnostics were initially at 1080p with Dolby Vision. The native panel separated below-4K resolution, HDR capability and a confirmed Dolby Vision codec. A later reading showed 3840 × 2160. In Trends, stepping back held a past interval. Live resumed sampling.
- The Mini Player showed English [Original] and English (CC) in its own audio and subtitle popover. The per-series replay setting showed the 15-second default. Netflix’s diagnostic overlay can interfere with the language menu. Close it with ⌃⌥⇧D before choosing tracks.
- During development one startup stayed on a player shell. The recovery notice offered Retry, which loaded the correct episode. An earlier build also hit an AppKit frame assertion while leaving Cinema Mode after Mini Player. The fix schedules full-screen changes outside the layout pass and restores [AppKit resize increments](https://developer.apple.com/documentation/appkit/nswindow/aspectratio?language=objc) when exiting Mini Player.

The final build exposed six shortcut editors with their assigned keys in the macOS accessibility tree. App Lock, subtitles on mute, caption customization and automatic Mini Player remain optional. Tests used simulated authentication success and failure. I did not enable App Lock or change the viewer’s tracks.

### Window regression test

The revised window sizing passed two Mini Player → standard window → Cinema Mode → standard window cycles. The second cycle was at 4K. Netflix reported Playing at 23.976 fps with dvhe.05.01, HDR support and no corrupted frames at each checkpoint. The video stayed in the same player. Frame counts below are cumulative.

| Mode | Position (s) | Stream dimensions | Video (kbps) | Frames | Dropped |
| --- | ---: | ---: | ---: | ---: | ---: |
| Standard, immersive | 849.268 | 3840 × 2160 | 1,645 | 233 | 0 |
| Standard, toolbar visible | 857.286 | 3840 × 2160 | 7,460 | 415 | 0 |
| Mini Player | 860.293 | 3840 × 2160 | 7,460 | 494 | 0 |
| Restored window | 864.305 | 3840 × 2160 | 11,388 | 563 | 0 |
| Cinema Mode, toolbar hidden | 868.827 | 3840 × 2160 | 11,388 | 672 | 0 |
| After Cinema Mode | 871.127 | 3840 × 2160 | 17,680 | 717 | 1 |

The native monitor measured 16.6 seconds to 4K after playback began and 100% Dolby Vision over 16.5 seconds of measured codec time at one checkpoint. A separate 3.2 seconds had no codec reading. Earlier in the test the player paused around a window change and was resumed manually. A Smart Replay attempt failed to reach the requested position. On retry the timeline changed from 874.197 to 859.198 seconds, and the app reported that subtitles were already on. Netflix’s drop counter increased during replay and the later manual seek. The table covers the window changes before those seeks.

### Build and verification scope

The release run passed 214 tests across 31 suites. The app targets macOS 14 and links the macOS 27.3 SDK. Strict signature verification, plist checks, archive integrity and byte comparison of the packaged executable passed. The local build is ad hoc signed and unnotarized. SHA-256 for the original 0.9.0 ZIP is `85912ff9b8d345ed4120622a2c54f70085f45849219c261dbf1f8d1345648e2b`.

Only macOS 27.3 and the internal display were exercised live. Hardware authentication, physical media keys, external display blanking, a full VoiceOver session, automatic queue advancement, caption styling across titles and comparison export through the file panel were not tested on the live account. Recommendations and controls depend on what Netflix renders for each profile and title.

Implementation and live checks by Codex. The mini09 worker contributed Mini Player, Cinema Mode and Now Playing. The languages06 worker contributed captions, replay and catalogue fixtures. The review07 worker contributed diagnostics, recovery and shortcuts. The review09 worker independently reviewed app lock, navigation and playback handoffs.

## Version 0.8.0

Tested on 21 December 2026 on an Apple M5 Pro running macOS 27.3 with its built-in Liquid Retina XDR display. The test title was [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554). The app retained the existing Netflix login and local 0.7 profile. Playback used a single WKWebView with the default WebKit data store and user agent.

### Initial build 8 playback

Netflix’s visible diagnostics reported Playing, 23.976 fps, video codec dvhe.05.01, HDR support enabled and zero corrupted frames at each checkpoint. The readings are from one continuous playback session. Frame counts are cumulative.

| Mode | Position (s) | Stream dimensions | Video (kbps) | Frames | Dropped |
| --- | ---: | ---: | ---: | ---: | ---: |
| Started from Home | 727.057 | 1920 × 1080 | 860 | 151 | 0 |
| Window with Playback Information | 743.037 | 3840 × 2160 | 1,645 | 518 | 0 |
| Immersive with toolbar hidden | 750.003 | 3840 × 2160 | 3,205 | 654 | 0 |
| macOS full screen | 753.240 | 3840 × 2160 | 7,460 | 749 | 0 |
| Floating Mini Player | 761.709 | 3840 × 2160 | 7,460 | 957 | 0 |
| Restored window | 775.498 | 3840 × 2160 | 7,460 | 1,274 | 0 |

Window capture sizes changed between 2360 × 1480, 3024 × 1898 and 1024 × 576 pixels. Events recorded all four transitions with 4K Dolby Vision on both sides, three video bitrate changes and one resolution change. At the 48th playing observation, Session showed first playback in 2.1 seconds, 4K after 17.5 seconds of playback, 29.9 seconds in 4K, 44.4 seconds of confirmed Dolby Vision and no observed rebuffering. Both duration counters require consecutive readings. A higher Dolby Vision time is expected because the stream started in 1080p Dolby Vision.

### Feature checks

- Home showed the original resume position, artwork and 39 minutes remaining. Customize Home exposed all six sections. Universal Search found the episode locally and kept it under the Episodes filter. Private Viewing changed the window title and its indicator.
- Play Next added the current episode. Up Next showed 39 minutes and a finish time. Removing the item and choosing Undo restored the item and estimate. The episode navigator offered a queue action on each of the four chapters. Netflix’s visible catalogue exposed details links only. Quick Add offered the watch-link fallback. Rendered watch-link discovery was verified with an isolated WebKit fixture.
- Interface settings showed the built-in display and separate current and potential HDR headroom. There was no second display to physically disconnect or dim.
- Smart Replay initially returned without moving the playhead. The revised implementation first tries the timeline. When that fails and a segment is unavailable, the app uses Netflix’s own skip controls to load it, then seeks inside the buffer to the original target. On a subsequent live run, a paused video moved from 703.215 to 688.215 seconds and resumed with its English (CC) selection intact. At a later paused checkpoint after multiple seeks, Netflix reported 135 dropped frames out of 1,611. Seek discontinuities can raise this cumulative counter.
- The menu bar controller showed artwork, 4K, time remaining, volume and transport controls. Its Pause button stopped the player. Toggling Private Viewing replaced the title and artwork with a private indicator. Turning it off restored the title. The menu bar’s Show command returned to the main window.
- Review identified edge cases around profile-scoped deletion, lock and pause interruptions, hidden library editors, fast episode transitions and position confirmation. The fixes preserve manual pauses, keep already-confirmed temporary subtitles eligible for restoration and bind episode removal to its selected player, document and profile.

### Final signed release

**The packaged app received 3840 × 2160 Dolby Vision in a normal window, macOS full screen, immersive playback and Mini Player.** Netflix showed dvhe.05.01, HDR support enabled and 23.976 fps at every checkpoint. No video restart occurred between window modes. These results establish the incoming stream format for this title, account and Mac. They do not measure display brightness or HDR tone mapping.

| Mode | Position (s) | Stream dimensions | Video (kbps) | Frames | Dropped |
| --- | ---: | ---: | ---: | ---: | ---: |
| Initial playback | 709.008 | 1920 × 1080 | 860 | 123 | 0 |
| Window with Playback Information | 722.009 | 3840 × 2160 | 1,645 | 450 | 0 |
| Full screen | 729.281 | 3840 × 2160 | 3,205 | 631 | 0 |
| Immersive with toolbar hidden | 734.655 | 3840 × 2160 | 7,460 | 765 | 0 |
| Mini Player | 737.665 | 3840 × 2160 | 7,460 | 812 | 0 |
| Restored window | 742.681 | 3840 × 2160 | 7,460 | 948 | 0 |
| After Smart Replay | 749.969 | 3840 × 2160 | 17,680 | 1,859 | 194 |

- The native monitor measured first playback in 2.1 seconds and 4K after 16.8 seconds. At 36 playing observations, 17.8 seconds of 4K and 30.3 seconds of Dolby Vision were confirmed. There were no observed rebuffers or corrupted frames.
- The Smart Replay test began paused at 745.976 seconds with subtitles Off. Playback resumed at 730.984 seconds with temporary subtitles. Private Viewing was toggled during playback. The controller hid the artwork and title, then restored them. At 746.708 seconds, the app reported restoration and Netflix’s subtitle picker confirmed Off. English (CC), English [Original], unmuted 100% player volume and the original Off menu bar setting were restored.
- At the paused checkpoint after the replay, Session counted 0 drops in 1,330 measured ordinary playback frames and 194 in 402 frames around seeks. The Netflix counter is cumulative. The native counts use only intervals with comparable frame counters. The classification is based on sampled playback and jumps in media time.
- After testing, Netflix confirmed a paused position of 724.113 seconds and unmuted 100% volume. The original 39-minute resume point reappeared on Home, with the same progress fraction as in 0.7. The test queue entry was gone.

### Build and verification scope

The release test run passed all 168 tests across 27 suites. The packaged executable targets macOS 14 and links the macOS 27.3 SDK. Strict code signature verification, plist validation, ZIP integrity and byte comparison of the archived and tested executable passed. The local bundle is ad hoc signed and unnotarized. SHA-256 for the original 0.8.0 ZIP is `621f0c5e8df8733fb95745b8c6a0e6e0bbe41135055bb1862d6cf504398fb3d6`.

Automatic sleep, lock, network recovery, multi-display fallback and end-of-title handoff were checked with automated tests or code review. No physical display disconnect, account sign-out, forced system lock, network outage or full-episode autoplay test was performed. Live Netflix controls and labels can change.

The main agent integrated the release and ran the live checks. The Cinema Mode, language and quality workers contributed implementation and tests. A separate reviewer checked the integration and reviewed the corrections.

## Version 0.7.0

**Netflix delivered 3840 × 2160 Dolby Vision in Cinema Mode, the regular window, immersive playback and Mini Player.** Tested on 21 December 2026 on an Apple M5 Pro running macOS 27.3 with its built-in Liquid Retina XDR display, using [Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554). The app keeps a single WKWebView with the default WebKit data store and user agent. The existing Netflix login and local 0.6 history survived the update.

### First live run

These are readings from Netflix diagnostics during one continuous build 7 session, before the final timing fix for Audio & Subtitles. Netflix reported Playing at 23.976 fps with codec dvhe.05.01, HDR support enabled and zero corrupted frames throughout these checkpoints. Frame counts are cumulative.

| Mode | Position (s) | Stream dimensions | Video (kbps) | Frames | Dropped |
| --- | ---: | ---: | ---: | ---: | ---: |
| Automatic full screen after starting from Up Next | 727.340 | 1920 × 1080 | 860 | 98 | 3 |
| Cinema Mode with Trends | 741.319 | 3840 × 2160 | 1,645 | 413 | 3 |
| Cinema Mode with compact overlay | 751.351 | 3840 × 2160 | 3,205 | 683 | 3 |
| Window with toolbar | 762.900 | 3840 × 2160 | 17,680 | 891 | 7 |
| Immersive, controls hidden | 766.912 | 3840 × 2160 | 17,680 | 982 | 7 |
| Floating Mini Player | 769.921 | 3840 × 2160 | 17,680 | 1,072 | 7 |

The incoming resolution is independent of window size. The window capture bounds changed from 2360 × 1480 pixels to 1024 × 576 pixels in Mini Player. This test establishes the incoming codec and dimensions. It does not measure HDR tone mapping or display brightness.

The native Session view measured 2.1 seconds to first playback and 16.7 seconds from first playback to 4K. At 24 playing observations it showed one resolution change, no rebuffers, 21 bitrate samples and 96/100 stability. The 15-minute chart option updated the grouping to 15 seconds per interval. Later, after pausing, seeking and resizing, Netflix reported 186 dropped frames out of 1,557 at the paused checkpoint. That figure includes the discontinuity and is separate from the continuous playback table.

### Feature checks

- The first launch stalled while WebKit waited on macOS Keychain. The recovery notice appeared. Retry alone did not resolve that wait. Reopening the app restored Home without clearing local data or signing out.
- Continue Watching showed the existing artwork, progress and 39 minutes remaining. Both grid and list modes were selectable. Adding the episode to Up Next, starting it from the queue and returning to the queue after playback left it empty. Queue autoplay was off.
- Automatic Cinema Mode entered macOS full screen on the current display. The manual exit restored the normal window. The optional compact overlay matched Netflix’s stream after the next sample. Both temporary settings were restored.
- Dragging the Mini Player scrubber requested 726.64 seconds. Netflix’s timeline confirmed 726.62 seconds. Double-clicking the floating video restored the original window size. The bookmark sheet used the paused timestamp and exposed notes and folder fields.
- The first Mini Player language shortcut opened the native picker before Netflix had finished laying out its selections. The same menu in the regular window correctly showed English [Original] and English (CC). The revised code waits for the restored layout and the selected tracks, with a regression test for late labels.

### Final ZIP verification

The final ad hoc signed build 7 was tested again after the language change. The app opened the saved episode from the existing profile. The native Session view showed 2.1 seconds to first playback and 25.8 seconds to 4K. At the full-screen checkpoint, 25 of 28 playing observations included bitrate, stability was 100/100, and no rebuffers were observed. Netflix reported dvhe.05.01, 23.976 fps, HDR support enabled and zero corrupted frames at each checkpoint below.

| Mode | Position (s) | Stream dimensions | Video (kbps) | Frames | Dropped |
| --- | ---: | ---: | ---: | ---: | ---: |
| Main window during startup | 731.953 | 1920 × 1080 | 860 | 186 | 0 |
| Native macOS full screen | 754.138 | 3840 × 2160 | 1,645 | 731 | 0 |
| Immersive, controls hidden | 761.549 | 3840 × 2160 | 3,205 | 908 | 1 |
| Regular window with Live panel | 762.552 | 3840 × 2160 | 7,460 | 908 | 1 |
| Mini Player with Live panel | 770.568 | 3840 × 2160 | 11,388 | 1,118 | 1 |

A reading during full-screen exit showed Paused at 757.769 seconds. Playback resumed without input and retained 4K Dolby Vision. The native panel can trail the Netflix bitrate by one poll. The stream’s adaptive bitrate varies between runs.

- The first Audio & Subtitles request from Mini Player now showed both selected tracks and the option to remember them for the current series. The Episodes shortcut opened Season 2 with the current chapter selected.
- A temporary local collection was created, populated from the Continue Watching card, searched by two words and removed. The test did not alter Netflix’s My List or the profile’s language choices.
- The final paused player position was 724.113 seconds with volume 100% and mute off. Netflix reported 17,680 kbps, 183 dropped frames of 1,498 and zero corrupted frames after the backward seek. Diagnostics were closed. The app was left at Home with the original episode showing 39 minutes remaining.

### Build and coverage

All 139 release tests passed, with 86 app tests and 53 playback tests. Tests cover profile isolation, migration, import validation, backup restoration and undo, sign-out cleanup, queue timing, recovery limits, late language selections, full-screen restoration, Mini Player controls and quality reporting. Independent review identified queue timing, replay and backup issues that were fixed and reviewed again. The integration and live checks were performed in the main workspace with separate implementation work on loading and languages, Cinema Mode and Mini Player, and Quality Monitor.

The app targets macOS 14 with SDK 27.3. Only macOS 27.3 and the internal display were exercised live. External display switching, a complete automatic queue handoff, an actual track change, library file panels, VoiceOver and a sustained drop alert were not exercised on the live account. The local build has an ad hoc signature and has not been notarized. Signature verification, both property lists, archive integrity and byte comparison of the packaged executable passed.

## Version 0.6.0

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

## Version 0.5.0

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

All 77 release tests passed across the Playback and app targets. Tests included isolated WebKit pages for visible, hidden and disabled controls, form focus, profile recognition, buffered position recovery and report filtering. Other checks covered retry caps, timer expiry and cancellation, audio output classification, system notifications, Mini Player geometry and the media command adapter. The local ad hoc signature and both property lists verified. The app targets macOS 14 and was built with SDK 27.3. Only macOS 27.3 was exercised live.

The Mac automation service timed out when opening the Dock and Control Center. Their actions, physical media keys, AirPods and headphone removal remain unverified live. No real lock, network outage, system sleep, automatic quit, episode boundary or account switch was forced. Profile recognition depends on visible Netflix labels. Local history uses the profile name, so matching names can share an entry. Clear local history in Advanced settings when changing accounts.

Codex implemented and verified the app integration. The Mini Player, quality and system agents implemented their respective components and focused tests. Independent review identified profile-switcher ambiguity, accidental resume after an offline pause, retry cancellation, buffered seeking and audio monitoring gaps. The release includes the corresponding corrections.

## Version 0.4.0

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

## Version 0.3.0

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

## Version 0.2.0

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

Tested on 21 December 2026 using revision [`174937e`](https://github.com/Flexxkii/Velvet/commit/174937e54738602b3c45a2f02f61c868a2791786) on macOS 27.3, Apple M5 Pro, built-in 3024 × 1964 Liquid Retina XDR display and AC power. The app opened Netflix directly in the system WKWebView with the default user agent. The user signed into the app and selected the profile.

### Active video

[Our Planet II, Chapter 1](https://www.netflix.com/watch/81236554) resumed near the 139-second mark. Each position below is in seconds from the start of the episode. The readings come from Netflix's **Playing bitrate** and **Video Track** fields while playback was running in a window. Only selected non-identifying measurements are recorded.

| Player | Position (s) | Stream dimensions | Video (kbps) | Codec | Frames | Dropped |
| --- | ---: | ---: | ---: | --- | ---: | ---: |
| Chrome 159 | 100.897 | 1920 × 1080 | 2,114 | av01.0.04M.08 | 478 | 0 |
| Safari 27.3 | 139.684 | 3840 × 2160 | 11,388 | dvhe.05.01 | 1,435 | 0 |
| Prototype | 148.566 | 1280 × 720 | 425 | dvhe.05.01 | 237 | 0 |
| Prototype | 169.124 | 1920 × 1080 | 604 | dvhe.05.01 | 754 | 0 |
| Prototype | 175.142 | 1920 × 1080 | 860 | dvhe.05.01 | 895 | 0 |
| Prototype | 189.180 | 3840 × 2160 | 3,205 | dvhe.05.01 | 1,227 | 0 |
| Prototype | 192.189 | 3840 × 2160 | 3,205 | dvhe.05.01 | 1,321 | 0 |
| Prototype | 198.962 | 3840 × 2160 | 7,460 | dvhe.05.01 | 1,462 | 0 |

### Result

**The prototype streamed 4K Dolby Vision.** Netflix reported HDR support enabled and a Dolby Vision video track at 23.976 fps. The first 4K sample was about 50 seconds after resuming. The app's native readout matched the player. With the diagnostics hidden, the WebKit video element also reported 3840 × 2160. The final live sample had zero dropped frames and zero corrupted frames.

The earlier Safari and Chrome tests used the same episode. These samples compare resolution and format. The players were at different positions and stages of adaptive streaming, so the bitrates cannot establish a quality difference. The prototype was buffering 17,680 kbps while still playing 425 kbps at 720p. Only the playing bitrate appears in the table.

This verifies the stream delivered on this Mac with this account and title. The built-in screen scales the image to fit. No independent panel luminance or tone-mapping measurement was made. The episode was left paused at 03:19 with the player unmuted and Netflix diagnostics closed.

### Verification

The local release build passed signature checks and all 11 automated tests. The live test also exercised sign-in, episode navigation, the summary toggle, diagnostics, mute and pause. Codex implemented and ran the prototype, with a second agent contributing the playback parser and tests and a separate agent reviewing the code. Review changes covered redirect checks and incomplete diagnostic rows.
