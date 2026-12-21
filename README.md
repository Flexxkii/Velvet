<p align="center">
  <img src="docs/images/velvet.svg" width="100%" alt="Velvet — Netflix for macOS">
</p>

<p align="center">
  <a href="https://github.com/Flexxkii/Velvet/actions/workflows/macos.yml"><img src="https://github.com/Flexxkii/Velvet/actions/workflows/macos.yml/badge.svg?branch=main" alt="macOS build and tests"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-6.2%2B-e64a35?logo=swift&amp;logoColor=white" alt="Swift 6.2 or later"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-b42146" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#build-and-run"><strong>Build</strong></a> &nbsp;·&nbsp;
  <a href="docs/guide.md">Guide</a> &nbsp;·&nbsp;
  <a href="PLAYBACK.md">Playback tests</a> &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

**Velvet** is an independent Mac app for watching Netflix. Browse your library while an episode plays in the corner, bookmark a favourite scene, or replay a line you missed with subtitles just for those few seconds.

SwiftUI and AppKit power the Mac interface. Netflix handles sign-in, profiles, the catalogue and protected playback in a single WebKit view.

<p align="center">
  <img src="docs/images/welcome.png" width="43%" alt="Velvet’s welcome panel with Home, local search and browsing during playback">
  &nbsp;
  <img src="docs/images/playback.png" width="53%" alt="Playback Information showing the measured 3840 × 2160 Dolby Vision stream at 17.68 Mbps">
</p>

<p align="center"><sub>Native SwiftUI previews. Playback Information uses readings from the <a href="PLAYBACK.md#packaged-release">Cinema Mode test</a>.</sub></p>

## Build and run

You’ll need **macOS 14 or later** and Xcode with **Swift 6.2 or later**. Velvet has no third-party package dependencies. Watching requires an active Netflix membership.

```sh
git clone https://github.com/Flexxkii/Velvet.git
cd Velvet
./build.sh
open build/Velvet.app
```

Sign in on the Netflix page inside Velvet and choose a profile. Start an episode, then press <kbd>⌘0</kbd> to browse Home with the video still playing. Click the video to return.

Velvet ships as source. The build script creates a sandboxed app with an ad hoc signature for local use. It isn’t notarized. See [Contributing](CONTRIBUTING.md) to run tests or make a DMG and ZIP.

## While you watch

| Feature | Default shortcut | What it does |
| --- | :---: | --- |
| Universal Search | <kbd>⌘K</kbd> | Find a saved title, a note, a collection or a command from the keyboard. |
| Scene bookmarks | <kbd>⌘B</kbd> | Save the current timestamp with a name, note and folder. |
| Smart Replay | <kbd>⇧⌘R</kbd> | Replay 15 seconds with temporary subtitles when a matching track is available. |
| Mini Player | <kbd>⇧⌘M</kbd> | Float the video above other windows and snap it to a corner. |
| Cinema Mode | <kbd>⇧⌘C</kbd> | Choose a screen, hide idle controls and dim your other displays. |
| Playback Information | <kbd>⌘I</kbd> | Inspect resolution, bitrate, codec and dropped frames as readings become available. |

Press <kbd>⌘/</kbd> to show keyboard shortcuts. The [user guide](docs/guide.md) covers Up Next, per-profile libraries, audio preferences, sleep timers and App Lock.

### Can it play in 4K?

In the [1.0 playback test](PLAYBACK.md#packaged-release), Netflix delivered **3840 × 2160 Dolby Vision** in the main window, on Home, in Mini Player and in Cinema Mode on the test Mac. Quality varies with your plan, title, connection and display. [Check your own stream](docs/guide.md#checking-stream-quality) to see what Netflix is delivering.

### What stays on my Mac?

Velvet keeps its library, bookmarks, notes and preferences locally. **Private Viewing** pauses automatic local history and recent searches. Netflix can still record activity. Signing out clears Velvet’s local profile records, so [export your library](docs/guide.md#profile-data) first if you want to keep it.

## Contributing

[Report a bug](https://github.com/Flexxkii/Velvet/issues/new?template=bug.yml) or read the [contribution guide](CONTRIBUTING.md) for a map of the code and the test commands. Please keep account details and raw Netflix diagnostics out of public issues.

[MIT license](LICENSE) © 2026 Teodor Anthony. Velvet is an unofficial app with no affiliation to or endorsement from Netflix.
