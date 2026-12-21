# iNetflix 0.6

iNetflix is a local macOS app built with SwiftUI, AppKit and the system WKWebView. Native controls handle navigation, search, window preferences and playback information. Netflix provides the catalogue, sign-in, profile management and protected player. The [live playback report](PLAYBACK.md) records 4K Dolby Vision on the test Mac.

## Build and launch

With Xcode selected and Swift 6.2 or newer, run the following from the project directory.

```sh
swift test -c release
./build.sh
open build/iNetflix.app
```

Open Package.swift in Xcode to edit the source. The build script targets macOS 14 or newer and links against the selected macOS SDK so that recent systems can use their native toolbar and sidebar styling. The local bundle uses an ad hoc signature and the App Sandbox with outgoing network access and [user-selected file access](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.files.user-selected.read-write) for report export. It is not notarized for distribution.

## Using the app

Sign in directly on www.netflix.com. The app remembers the WebKit session across launches.

**Browsing.** The sidebar shows the current section and its keyboard shortcut. When it’s open, iNetflix hides the matching Netflix tabs and search controls. Notifications, profiles and catalogue filters remain available. Collapse the sidebar to restore the full Netflix header. By default the sidebar closes when a title starts and returns to its previous position when you leave the player.

**Quick Actions (⌘K).** Type to filter recent titles, saved scenes, sections, settings and commands for the current player. Use ↑ and ↓ to select, Return to run and Escape to close. Choose **Search Netflix** to submit a query. Typing in Quick Actions stays local until you choose that search result.

**Library.** Continue Watching shows unfinished titles. Recently Watched includes completed ones. The app keeps the latest 20 movies or episodes per recognized profile, including their progress, time remaining and available artwork. Use the row menu to remove an entry. The sidebar’s Up Next shortcut and the [Dock menu](https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationdockmenu%28_%3A%29) resume the latest unfinished title. Netflix supplies the initial resume position. The app can correct a restart at the beginning if the saved position is buffered in the same video. **Settings → General → Resume the last title on launch** is off by default.

**Bookmarks (⌘B).** Save a scene during playback or while paused. The time is captured when the sheet opens. Name it or accept the timestamp. Find scenes in **Library → Bookmarks** or with ⌘K and use the row menu to rename or delete them. The app checks the title and duration before using Netflix’s timeline or an already buffered segment. If Netflix cannot seek, the app displays the saved time for manual navigation.

**Episodes (⌘E).** Inspect the player’s available episodes, current selection, and any visible descriptions. Use the season controls when Netflix offers them. Choose an episode, Previous or Next, or open the player’s own list with **Show in Netflix**. The sheet closes on selection or when paused playback resumes.

**Watching preferences.** In **Settings → Watching**, enter your preferred audio and subtitle languages as Netflix labels them. Blank fields leave Netflix’s selection alone. The app attempts a matching choice once per title on the recognized profile. Manual changes take priority. ⇧⌘A opens Netflix’s audio and subtitle menu and ⇧⌘S toggles subtitles when the selection is identifiable. Unavailable or ambiguous choices may require the Netflix menu.

**Optional automation.** The Watching tab also has independent switches for intros, recaps and next episodes, all off by default. When Netflix offers a matching button in an active main window, you have three seconds to cancel. A sleep timer set to the end of the episode prevents iNetflix from advancing. Netflix’s own autoplay setting still applies.

**Mini Player.** During a title, press ⇧⌘M or choose **Playback → Enter Mini Player**. The same player shrinks into a resizable floating window. Move the pointer over the video or pause to show the floating controls. Choose a size or corner, skip ten seconds, play, pause, open Playback Information or exit. The window follows the video aspect ratio and snaps near a corner when released. Choose Small, Medium or Large in **Settings → Mini Player** or resize manually. The app remembers the sizes and positions of both windows separately and restores the browsing sidebar on launch. Exit full screen before switching modes.

**Immersive playback.** With the sidebar closed, the toolbar and window buttons hide after 2.5 seconds of playback. Move the pointer to the top edge, pause, or press ⌘I to bring them back. Choose a delay from 1 to 10 seconds in **Settings → Interface**, or toggle **Playback → Immersive Playback**. The pointer hides when idle over the active player. Interface settings also offer automatic macOS full screen, a clock with estimated finish time, and momentary volume and seek feedback. Full screen and the clock start off. The app exits full screen on leaving playback only when it initiated that transition.

**Playback controls.** The window title follows the movie or episode when Netflix supplies it. With **Show in Now Playing** enabled, iNetflix supplies the title and timeline to macOS and handles [system media commands](https://developer.apple.com/documentation/MediaPlayer/MPRemoteCommandCenter) for play and pause. macOS chooses the active media app. Use **Playback → Play or Pause** to control iNetflix directly. Minimizing the window [pauses WebKit playback](https://developer.apple.com/documentation/webkit/wkwebview/pauseallmediaplayback%28completionhandler%3A%29) by default. Resume manually after restoring the window. Both options are in **Settings → General**. In **Settings → Playback**, pause on lock and keeping the display awake during playback default to on. Pause when headphones disconnect is optional. Detection depends on the lock notifications and the audio device type macOS reports. A wireless speaker can resemble a headset.

**Sleep timer.** During a title, open **Playback → Sleep Timer** and select 15, 30, 45, 60 or 90 minutes, or the end of the current episode. Reopen this menu to check the remaining time or cancel. The timer pauses by default. Optional quit applies to a countdown or confirmed end of playback. If Netflix advances during the credits without an explicit end, the app tries to pause the next episode and stays open. Manually switching titles near the credits can also trigger this pause.

**Recovery.** If the player hasn’t started after 25 seconds or its playback position stops advancing for 18 seconds during play or buffering, iNetflix can offer **Retry**. This reloads the current title. Dismiss the suggestion to continue waiting. In **Settings → Playback** you can enable automatic recovery with one to three attempts per title. A five-second countdown lets you cancel. The app defers retries while offline, locked or minimized. It can retry failed loads after reconnecting and request playback after waking if the title was playing before sleep. An intentional pause or lock takes priority. Netflix dialogs may require a response before recovery can proceed. A normal pause after playback starts does not trigger a retry. The detector cannot identify frozen pictures when the video clock continues advancing.

| Shortcut | Action |
| --- | --- |
| Space | Play or pause the focused video |
| ← and → | Seek backward or forward 10 seconds |
| ↓ and ↑ | Adjust video volume |
| M | Toggle mute |
| F | Toggle Netflix full screen |
| ⌘K | Quick Actions |
| ⌘B | Save the current scene |
| ⌘E | Browse episodes |
| ⇧⌘A | Open Audio & Subtitles |
| ⇧⌘S | Toggle subtitles |
| ⌘L | Open a Netflix watch or title link without tracking parameters |
| ⌘/ | Show keyboard shortcuts |
| ⌘F | Reveal the sidebar and focus search. Press Return to submit. |
| ⌘1 through ⌘7 | Home, Series, Films, New & Popular, Games, Languages and My List |
| ⌘[ and ⌘] | Back and forward |
| ⌘R | Reload the current page |
| ⇧⌘M | Enter or exit Mini Player |
| ⌘M | Minimize the window |
| ⇧⌘T | Toggle Keep on Top |
| ⇧⌘I | Toggle Immersive Playback |
| ⌘I | Open or close Playback Information during a title |
| ⌘, | Open Settings |

The toolbar has a full-screen window button. Netflix's own player also supports full-screen video. Exit the video’s full-screen view to access the window toolbar.

## Checking stream quality

1. Choose **Playback → Play Test Episode – Our Planet II** or search for the series and play [Chapter 1, World on the Move](https://www.netflix.com/watch/81236554). Allow playback quality to increase.
2. Press **⌘I** to see video dimensions and playback state. To see the video codec, bitrate, HDR support and frame counts, close the panel, focus the windowed player, press **Control + Option + Shift + D** to open Netflix’s diagnostics, then press **⌘I**.
3. Check that the state is **Playing**. The resolution comes from Netflix’s playing bitrate line when available and otherwise from the video element. Dolby Vision is shown only when the video codec identifies it. HDR support by itself cannot establish a Dolby Vision stream.
4. **Live** shows current readings. **Session** shows playback health, time to first playback and 4K, resolution changes, average and peak video bitrate, and rebuffer estimates. Time to 4K starts at first playback and excludes observed pauses and seeks. Bitrates use only available playing samples. **Trends** shows up to 60 recent samples of width, bitrate, rebuffering and frame drops. Missing measurements leave gaps. **Copy** includes just the current measurements. **Export** saves a tab-separated session report. Both exclude titles, viewing positions and identifiers.
5. Close the panel and use the Netflix shortcut again to hide the diagnostics. Netflix can change its shortcut and English field names, so unavailable measurements are omitted.

## Privacy and limitations

Sign out in Netflix’s account menu. The app uses a separate WebKit session and the default user agent. It restricts main-window navigation to HTTPS Netflix domains. The header adjustment uses a removable stylesheet for known catalogue controls. If Netflix changes its layout, some links may reappear.

**Profile data.** iNetflix stores watch paths, titles, positions, durations, permitted Netflix artwork URLs, scene names and language choices in local preferences. A hash of the visible profile name is the lookup key. The app imports the saved 0.5 title automatically. If identification fails, visit Netflix Home after choosing a profile. Different profiles using the same display name cannot be distinguished reliably.

**Settings → Advanced → Clear Local History** clears automatic viewing records for all profiles on this Mac. Turning history off has the same effect. Bookmarks and language preferences remain available independently. When iNetflix detects Netflix’s sign-out or sign-in page it clears all local profile records, including bookmarks and language choices, to prevent another account with the same profile name from inheriting them. No local removal edits Netflix’s account history.

On watch pages, iNetflix checks the title, timeline and visible video state once per second. The quality badge and information panel also read dimensions and selected visible playback measurements. Quality history is kept in memory and cleared between titles. Brief stalls between samples may go undetected. The app saves no raw diagnostics. Avoid sharing the full Netflix overlay because it can contain device and session identifiers.

The app reports the stream’s dimensions and format. The display scales the video to fit. Panel brightness and HDR tone mapping require separate measurements. Availability can vary by title, display, account and service behavior. See [Netflix’s Mac requirements](https://help.netflix.com/en/node/55764).
