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

Sign in directly on www.netflix.com. The app remembers the WebKit session across launches. The sidebar follows the section you open. It hides when a title starts and restores its previous position when you go back to browsing. In **Settings** you can change this behavior, choose a light, dark or system appearance and hide the live resolution in the toolbar.

| Shortcut | Action |
| --- | --- |
| ⌘F | Reveal the sidebar and focus search. Press Return to submit. |
| ⌘1 through ⌘7 | Home, Series, Films, New & Popular, Games, Languages and My Netflix |
| ⌘[ and ⌘] | Back and forward |
| ⌘R | Reload the current page |
| ⇧⌘T | Toggle Keep on Top |
| ⌘I | Open or close Playback Information during a title |
| ⌘, | Open Settings |

The toolbar has a full-screen window button. Netflix's own player also supports full-screen video. Exit the video’s full-screen view to access the window toolbar.

## Checking stream quality

1. Choose **Playback → Play Test Episode – Our Planet II** or search for the series and play [Chapter 1, World on the Move](https://www.netflix.com/watch/81236554). Allow playback quality to increase.
2. Press **⌘I** to see video dimensions and playback state. To see the video codec, bitrate, HDR support and frame counts, close the panel, focus the windowed player, press **Control + Option + Shift + D** to open Netflix’s diagnostics, then press **⌘I**.
3. Check that the state is **Playing**. The resolution comes from Netflix’s playing bitrate line when available and otherwise from the video element. Dolby Vision is shown only when the video codec identifies it. HDR support by itself cannot establish a Dolby Vision stream.
4. Close the panel and use the Netflix shortcut again to hide the diagnostics. Netflix can change its shortcut and English field names, so unavailable measurements are omitted.

## Privacy and limitations

Sign out in Netflix’s account menu. The app uses a separate WebKit session and the default user agent. It restricts main-window navigation to HTTPS Netflix domains. The optional quality readout checks the visible video and selected visible playback measurements once per second on watch pages. It saves no raw diagnostics. Avoid sharing the full Netflix overlay because it can contain device and session identifiers.

The app reports the stream’s dimensions and format. The display scales the video to fit. Panel brightness and HDR tone mapping require separate measurements. Availability can vary by title, display, account and service behavior. See [Netflix’s Mac requirements](https://help.netflix.com/en/node/55764).
