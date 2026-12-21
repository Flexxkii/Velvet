<p align="center">
  <img src="docs/images/velvet.svg" width="100%" alt="Velvet — Netflix for macOS">
</p>

<p align="center">
  <a href="https://github.com/Flexxkii/Velvet/actions/workflows/macos.yml"><img src="https://github.com/Flexxkii/Velvet/actions/workflows/macos.yml/badge.svg?branch=main" alt="macOS build and tests"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-6.4-e64a35?logo=swift&amp;logoColor=white" alt="Swift 6.4"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-b42146" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#installation"><strong>Install</strong></a> &nbsp;·&nbsp;
  <a href="docs/guide.md">Guide</a> &nbsp;·&nbsp;
  <a href="PLAYBACK.md">Playback</a> &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

**Velvet** is an independent Mac app for watching Netflix. Browse your library while an episode plays in the corner, bookmark a favourite scene, or replay a line you missed with subtitles just for those few seconds.

<p align="center">
  <a href="https://github.com/Flexxkii/Velvet/releases/download/v1.1.1/Velvet-1.1.1-arm64-unnotarized.dmg"><img src="docs/images/download.svg" width="270" alt="Download Velvet 1.1.1 for Apple silicon (unnotarized DMG)"></a><br>
  <strong>Unnotarized</strong> · Apple&nbsp;silicon · macOS&nbsp;14+<br>
  <a href="https://github.com/Flexxkii/Velvet/releases/tag/v1.1.1">v1.1.1 and checksum</a> · <a href="#build-and-run">Build from source</a>
</p>

![Velvet 1.1 in OLED mode with the New & Popular catalogue and a customized sidebar](docs/images/home.png)

### New in Velvet 1.1

**Version 1.1.1** starts loading Netflix earlier and reuses the catalogue when you return to Browse after watching a title. It also improves short rewinds and keeps window controls visible in macOS full screen. If you use [App Lock](docs/guide.md#app-lock), macOS may ask for Keychain access again after the update.

Choose **OLED** in Settings → General for black backgrounds. Use the sliders beside **Velvet** to hide sidebar items and reorder sections. The magnifying glass next to it opens Universal Search (⌘K).

While watching, press **⌘F** to search the titles already loaded on Home and add one to Up Next without leaving your video. You can also undo a deleted bookmark with **⌘Z** and extend a running sleep timer by **15 minutes**. Reopen the highlights from **Help → What’s New in Velvet**.

## Installation

The [download](https://github.com/Flexxkii/Velvet/releases/download/v1.1.1/Velvet-1.1.1-arm64-unnotarized.dmg) is for Macs with Apple silicon. **Velvet is ad hoc signed and unnotarized.** macOS may block Velvet on first launch. Review [Apple’s guidance](https://support.apple.com/en-us/102445) or [build it locally](#build-and-run).

1. Open the DMG and drag **Velvet** onto **Applications**.
2. Eject the disk image and open Velvet from Applications.
3. Sign in on the Netflix page inside Velvet and choose a profile. Watching requires an active membership.

<details>
<summary>Preview the installer</summary>

<p align="center"><img src="docs/images/installer.png" width="600" alt="Velvet disk image with a sunset over a lake and arrows from the app to the Applications folder"></p>

</details>

### Updating

**Coming from 1.0?** Quit Velvet and install the new DMG once, replacing the old app. Starting with 1.1, Velvet checks GitHub at launch. Disable this in **Settings → General → Check for updates at launch** or check manually with **Velvet → Check for Updates…**.

Velvet verifies the signed release information and the downloaded disk image before opening it. You finish installation in Finder. [How updates work](docs/guide.md#software-updates)

## Build and run

Use **Xcode 27 with Swift 6.4**. The app has no third-party package dependencies. SwiftUI and AppKit power the Mac interface. Netflix handles sign-in, profiles and protected playback in WebKit. When you return to the original window during fullscreen video, a second WebKit view lets you browse Netflix with previews suspended.

```sh
git clone https://github.com/Flexxkii/Velvet.git
cd Velvet
./build.sh
open build/Velvet.app
```

The build script creates a sandboxed app with an ad hoc signature for local use. See [Contributing](CONTRIBUTING.md) to run tests or make a DMG and ZIP.

## While you watch

Start an episode, then press <kbd>⌘0</kbd> to browse Home with the video still playing. Click the video to return.

| Shortcut | What you can do |
| :---: | --- |
| <kbd>⌘K</kbd> | Use **Universal Search** to find a saved title, a note, a collection or a command. |
| <kbd>⌘B</kbd> | **Bookmark a scene** with a timestamp, name, note and folder. |
| <kbd>⇧⌘R</kbd> | **Smart Replay** rewinds 15 seconds and briefly turns on subtitles when available. |
| <kbd>⇧⌘M</kbd> | Float the **Mini Player** above other windows and snap it to a corner. |
| <kbd>⇧⌘C</kbd> | Pick a screen for **Cinema Mode** and dim your other displays. |
| <kbd>⌘I</kbd> | Open **Playback Information** to see resolution, bitrate, codec and dropped frames when available. |

Press <kbd>⌘/</kbd> to show keyboard shortcuts. The [user guide](docs/guide.md) covers Up Next, per-profile libraries, audio preferences, sleep timers and App Lock.

### Can it play in 4K?

In the [1.0 playback test](PLAYBACK.md#packaged-release), Netflix delivered **3840 × 2160 Dolby Vision** in the main window, on Home, in Mini Player and in Cinema Mode on the test Mac. Quality varies with your plan, title, connection and display. [Check your own stream](docs/guide.md#checking-stream-quality) to see what Netflix is delivering.

<details>
<summary>See the welcome panel and playback measurements</summary>

<p align="center">
  <img src="docs/images/welcome.png" width="43%" alt="Velvet’s welcome panel with Home, local search and browsing during playback">
  &nbsp;<img src="docs/images/playback.png" width="53%" alt="Playback Information showing the measured 3840 × 2160 Dolby Vision stream at 17.68 Mbps">
</p>

<p align="center"><sub>Native SwiftUI previews. Playback Information uses readings from the <a href="PLAYBACK.md#packaged-release">Cinema Mode test</a>.</sub></p>

</details>

### What stays on my Mac?

Velvet keeps its library, bookmarks, notes and preferences locally. **Private Viewing** pauses automatic local history and recent searches. Netflix can still record activity. Signing out clears Velvet’s local profile records, so [export your library](docs/guide.md#profile-data) first if you want to keep it.

## Contributing

[Report a security vulnerability privately](SECURITY.md).

[Report a bug](https://github.com/Flexxkii/Velvet/issues/new?template=bug.yml) or read the [contribution guide](CONTRIBUTING.md) for a map of the code and the test commands. Please keep account details and raw Netflix diagnostics out of public issues.

[MIT license](LICENSE) © 2026 Teodor Anthony. Velvet is an unofficial app with no affiliation to or endorsement from Netflix.
