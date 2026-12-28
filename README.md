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
  <a href="https://github.com/Flexxkii/Velvet/releases/download/v1.2.1/Velvet-1.2.1-arm64-unnotarized.dmg"><img src="docs/images/download.svg" width="270" alt="Download Velvet 1.2.1 for Apple silicon (unnotarized DMG)"></a><br>
  <strong>Unnotarized</strong> · Apple&nbsp;silicon · macOS&nbsp;14+<br>
  <a href="https://github.com/Flexxkii/Velvet/releases/tag/v1.2.1">v1.2.1 and checksum</a> · <a href="#build-and-run">Build from source</a>
</p>

![Velvet 1.1 in OLED mode with the New & Popular catalogue and a customized sidebar](docs/images/home.png)

### New in Velvet 1.2.1

**Up Next** now keeps an episode in your queue if Netflix plays a trailer or opens a different episode. Search puts exact matches from your library first. If Velvet can’t read your library or privacy settings, it hides personal data and pauses automatic history recording. You can [retry loading or reset damaged data](docs/guide.md#profile-data) in Settings.

### Fullscreen playback

While Netflix’s player is in full screen, press **⌘0** to browse Netflix in the original window or **⌘E** to see episodes. Previews stay silent, and Velvet asks before replacing your video with another title from the catalogue.

Choose **Return to Player** to switch back to the fullscreen video or **Exit Full Screen** to bring it into the window. [Learn more about fullscreen playback](docs/guide.md#keyboard-shortcuts).

## Installation

The [download](https://github.com/Flexxkii/Velvet/releases/download/v1.2.1/Velvet-1.2.1-arm64-unnotarized.dmg) is for Macs with Apple silicon. **Velvet is ad hoc signed and unnotarized.** macOS may [block Velvet on first launch](#if-macos-blocks-velvet). You can also [build it locally](#build-and-run).

1. Open the DMG and drag **Velvet** onto **Applications**.
2. Eject the disk image and open Velvet from Applications.
3. Sign in on the Netflix page inside Velvet and choose a profile. Watching requires an active membership.

<details>
<summary>Preview the installer</summary>

<p align="center"><img src="docs/images/installer.png" width="600" alt="Velvet disk image with a sunset over a lake and arrows from the app to the Applications folder"></p>

</details>

### If macOS blocks Velvet

> [!WARNING]
> Only proceed if you trust the download and the DMG’s SHA-256 checksum matches the one on the [official release page](https://github.com/Flexxkii/Velvet/releases). **Stop if macOS says Velvet is damaged or will harm your Mac.** The Terminal command below removes the quarantine flag from this copy of Velvet and can bypass Gatekeeper’s first-launch check.

If macOS can’t verify Velvet, first try [Apple’s **Open Anyway** option](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**.

If that option is unavailable, run this command in Terminal after copying Velvet to Applications, then open Velvet again.

```sh
xattr -d com.apple.quarantine /Applications/Velvet.app
```

### Updating

**Coming from 1.0?** Quit Velvet and install the new DMG once, replacing the old app. Starting with 1.1, Velvet checks GitHub at launch. Disable this in **Settings → General → Check for updates at launch** or check manually with **Velvet → Check for Updates…**.

Velvet verifies the signed release information and the downloaded disk image before opening it. You finish installation in Finder. [How updates work](docs/guide.md#software-updates)

## Build and run

Use **Xcode 27 with Swift 6.4**. The app has no third-party package dependencies. SwiftUI and AppKit power the Mac interface. Netflix handles sign-in, profiles and protected playback in WebKit. During fullscreen video, Velvet loads a second WebKit view only when you ask to browse Netflix. It unloads the catalogue after a minute out of view.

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

Yes. In the [Velvet 1.2.0 HDMI test](PLAYBACK.md#4k-on-an-external-display), Netflix delivered a **3840 × 2160 Dolby Vision** stream. It stayed in 4K as Mini Player moved from an AOC AG326UD to the MacBook’s built-in display and back, and when Cinema Mode filled the external screen.

The [earlier built-in display test](PLAYBACK.md#packaged-release) also confirmed 4K in the main window and on Home. Quality depends on your plan, title, connection and display. [Check your own stream](docs/guide.md#checking-stream-quality) with <kbd>⌘I</kbd>.

<details>
<summary>See the welcome panel and playback measurements</summary>

<p align="center">
  <img src="docs/images/welcome.png" width="43%" alt="Velvet’s welcome panel with Home, local search and browsing during playback">
  &nbsp;<img src="docs/images/playback.png" width="53%" alt="Playback Information showing the measured 3840 × 2160 Dolby Vision stream at 17.68 Mbps">
</p>

<p align="center"><sub>Native SwiftUI previews. Playback Information uses readings from the <a href="PLAYBACK.md#packaged-release">Velvet 1.0 Cinema Mode test</a>.</sub></p>

</details>

### What stays on my Mac?

Velvet keeps its library, bookmarks, notes and preferences locally. **Private Viewing** pauses automatic local history and recent searches. Netflix can still record activity. Signing out clears Velvet’s local profile records, so [export your library](docs/guide.md#profile-data) first if you want to keep it.

## Contributing

[Report a security vulnerability privately](SECURITY.md).

[Report a bug](https://github.com/Flexxkii/Velvet/issues/new?template=bug.yml) or read the [contribution guide](CONTRIBUTING.md) for a map of the code and the test commands. Please keep account details and raw Netflix diagnostics out of public issues.

[MIT license](LICENSE) © 2026 Flexxkii. Velvet is an unofficial app with no affiliation to or endorsement from Netflix.
