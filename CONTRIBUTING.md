# Contributing to Velvet

## Report a problem

[Open an issue](https://github.com/Flexxkii/Velvet/issues/new?template=bug.yml) with your macOS version, the version in **Velvet → About Velvet**, and the steps that reproduce the problem. Include what you expected and what happened. For playback issues, say which window mode you used and whether the same action works in **Browse Netflix**.

Keep account details, cookies, profile names, library exports and screenshots of the Netflix diagnostics overlay out of public issues. For stream problems, **Playback Information → Copy** provides the measurements without the title or viewing position.

## Find the right code

| Area | Start here |
| --- | --- |
| App, menus and windows | [VelvetApp.swift](Sources/Velvet/VelvetApp.swift) and [WindowControls.swift](Sources/Velvet/WindowControls.swift) |
| WebKit and player state | [Browser.swift](Sources/Velvet/Browser.swift) and [PlaybackSession.swift](Sources/Velvet/PlaybackSession.swift) |
| Netflix links, page readers and playback measurements | [Sources/Playback](Sources/Playback) |
| Library and per-profile settings | [LibraryData.swift](Sources/Velvet/LibraryData.swift) and [ViewerPreferences.swift](Sources/Velvet/ViewerPreferences.swift) |
| Bundle, sandbox and icon | [Packaging](Packaging) |

Open [Package.swift](Package.swift) in Xcode 27. The package uses Swift tools 6.2, but the Swift 6.3.3 compiler in Xcode 26.6 crashed while compiling Velvet in release mode. If you see a `SmallVector unable to grow` error, check `xcodebuild -version` and `swift --version` in Terminal and select Xcode 27 in **Xcode → Settings → Locations → Command Line Tools**.

## Test a change

Run these commands from the repository root.

```sh
swift test -c release --no-parallel
./build.sh
```

The [Playback tests](Tests/PlaybackTests) and [app tests](Tests/VelvetTests) run without a Netflix account. Use `--no-parallel` as CI does so that AppKit and WebKit tests with short deadlines don’t compete for the main thread.

For changes to a page reader, use a small synthetic example and include a case where Netflix omits or changes the expected control. Keep real account data and page dumps out of fixtures.

For interface changes, open `build/Velvet.app` and check the affected view. For playback changes, describe the modes you tried and which parts you could verify. See the [user guide](docs/guide.md#checking-stream-quality) for measurement steps.

**Local data** · Builds use the same bundle identifier as the installed app. Export any library you want to keep before testing sign-out or data removal. Signing out clears Velvet’s local profile records.

## Open a pull request

Fork the repository, make a focused change on a branch and open a pull request against `main`. Explain the user-visible difference and include your test results. A cropped preview with personal details removed helps reviewers check visual changes.

## Package a local build

Packaging requires Python 3.11 or later with `venv`, librsvg and the macOS command line tools. After `./build.sh`, run `./package.sh` to create a versioned DMG and ZIP in `build/`. The script installs [pinned packages](Packaging/requirements.txt) from PyPI into a temporary virtual environment and checks their hashes.

Edit [Background.svg](Packaging/Background.svg) for the installer artwork and [dmg.py](Packaging/dmg.py) for the Finder layout. Packaging combines standard and Retina artwork, mounts the DMG read-only and checks the icon positions, background and Applications link. It also extracts the ZIP, verifies both app signatures, compares both copies with the original and prints SHA-256 checksums. The local signature is ad hoc. These builds are unnotarized.

To regenerate [AppIcon.icns](Packaging/AppIcon.icns) from [AppIcon.svg](Packaging/AppIcon.svg), install librsvg and run `./Packaging/icon.sh` on macOS.
