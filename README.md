# iNetflix

iNetflix is a local macOS app built with SwiftUI, AppKit and the system WKWebView. Native controls handle navigation, search, window preferences and playback information. Netflix provides the catalogue, sign-in, profile management and protected player. The [live playback report](PLAYBACK.md) records 4K Dolby Vision on the test Mac.

## Build and launch

With Xcode selected and Swift 6.2 or newer, run the following from the project directory.

```sh
swift test -c release
./build.sh
open build/iNetflix.app
```

Open Package.swift in Xcode to edit the source. The build script targets macOS 14 or newer and links against the selected macOS SDK so that recent systems can use their native toolbar and sidebar styling. The local bundle uses an ad hoc signature and the App Sandbox with outgoing network access. It is not notarized for distribution.

## Using the app

Sign in directly on www.netflix.com. The app remembers the WebKit session across launches.

**Browsing.** The sidebar shows the current section and its keyboard shortcut. When it’s open, iNetflix hides the matching Netflix tabs and search controls. Notifications, profiles and catalogue filters remain available. Collapse the sidebar to restore the full Netflix header. By default the sidebar closes when a title starts and returns to its previous position when you leave the player.

**Mini Player.** During a title, press ⇧⌘M or choose **Playback → Enter Mini Player**. The same player shrinks into a resizable floating window. Use the toolbar to play, pause or exit. The app remembers the sizes and positions of both windows separately and restores the browsing sidebar on launch. Exit full screen before switching modes.

**Immersive playback.** With the sidebar closed, the toolbar and window buttons hide after 2.5 seconds of playback. Move the pointer to the top edge, pause, or press ⌘I to bring them back. Choose a delay from 1 to 10 seconds in **Settings → Window controls**, or toggle **Playback → Immersive Playback**.

**Playback controls.** The window title follows the movie or episode when Netflix supplies it. With **Show in Now Playing** enabled, iNetflix supplies the title and timeline to macOS and handles [system media commands](https://developer.apple.com/documentation/MediaPlayer/MPRemoteCommandCenter) for play and pause. macOS chooses the active media app. Use **Playback → Play or Pause** to control iNetflix directly. Minimizing the window [pauses WebKit playback](https://developer.apple.com/documentation/webkit/wkwebview/pauseallmediaplayback%28completionhandler%3A%29) by default. Resume manually after restoring the window. Both options are in **Settings → Playback**.

**Recovery.** If the player hasn’t started after 25 seconds or its playback position stops advancing for 18 seconds during play or buffering, iNetflix can offer **Retry**. This reloads the current title. Dismiss the suggestion to continue waiting. A normal pause after playback starts does not trigger a retry. The detector cannot identify frozen pictures when the video clock continues advancing.

| Shortcut | Action |
| --- | --- |
| ⌘F | Reveal the sidebar and focus search. Press Return to submit. |
| ⌘1 through ⌘7 | Home, Series, Films, New & Popular, Games, Languages and My Netflix |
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
4. The panel includes available audio measurements, dropped-frame percentage and up to 60 recent samples of video width and bitrate. Gaps indicate missing data. **Copy** puts just the current measurements on the clipboard, excluding the title, position and identifiers.
5. Close the panel and use the Netflix shortcut again to hide the diagnostics. Netflix can change its shortcut and English field names, so unavailable measurements are omitted.

## Privacy and limitations

Sign out in Netflix’s account menu. The app uses a separate WebKit session and the default user agent. It restricts main-window navigation to HTTPS Netflix domains. The header adjustment uses a removable stylesheet for known catalogue controls. If Netflix changes its layout, some links may reappear.

On watch pages, iNetflix checks the title, timeline and visible video state once per second. The quality badge and information panel also read dimensions and selected visible playback measurements. History is kept in memory and cleared between titles. The app saves no raw diagnostics. Avoid sharing the full Netflix overlay because it can contain device and session identifiers.

The app reports the stream’s dimensions and format. The display scales the video to fit. Panel brightness and HDR tone mapping require separate measurements. Availability can vary by title, display, account and service behavior. See [Netflix’s Mac requirements](https://help.netflix.com/en/node/55764).
