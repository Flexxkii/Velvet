# iNetflix

A local macOS prototype that opens Netflix's own player in a SwiftUI window using the system WKWebView. It tests whether Netflix delivers the same stream as Safari on this Mac. The app uses the default WebKit user agent and Netflix handles video selection and protected playback.

The [live playback test](PLAYBACK.md) confirmed 3840 × 2160 Dolby Vision on the test Mac.

## Build and launch

With Xcode selected and Swift 6.2 or newer, run the following from the project directory.

```sh
swift test -c release
./build.sh
open build/iNetflix.app
```

The target is macOS 14 or newer. The script creates an ad hoc signed, sandboxed app for the local Mac with outgoing network access. The bundle is intended for local testing. Open Package.swift in Xcode to edit the source.

## Reproduce the playback check

1. Sign in directly on www.netflix.com in the app and choose the same profile used in Safari.
2. Select **Our Planet II** in the toolbar or press **⌘1**. This opens [Chapter 1, World on the Move](https://www.netflix.com/watch/81236554).
3. Start playback in the window. Focus the player and press **Control + Option + Shift + D** to toggle Netflix's diagnostics. Allow time for playback quality to increase.
4. Check the **Playing bitrate** resolution and **Video Track** codec while the rendering state is **Playing**. For this episode the Safari result was 3840 × 2160 with Dolby Vision codec `dvhe.05.01` and HDR support enabled. Check that the frame count advances. A buffered representation or an HDR capability flag alone cannot establish that the player is streaming Dolby Vision.
5. Press **⌘I** to toggle the app's summary bar. It shows the video element's dimensions when available and summarizes the visible English diagnostic rows. If Netflix changes the overlay or shortcut, the summary can be incomplete. The app does not measure panel luminance or verify physical HDR output.

## Privacy and test boundaries

The app keeps its own persistent WebKit session. It does not import cookies from other browsers. Sign out using Netflix's account menu. Main-window navigation is limited to HTTPS Netflix domains. On the watch page the optional readout checks visible video dimensions and four diagnostic rows once per second. It does not save raw Netflix diagnostics. Avoid sharing the full overlay because it can contain session and device identifiers.

The test suite uses synthetic inputs and nonpersistent, in-memory WebKit pages. It checks navigation, resolution, bitrate and codec handling, sign-in isolation and filtering. Only live playback can establish which stream Netflix delivers. See [Netflix's Mac requirements](https://help.netflix.com/en/node/55764).
