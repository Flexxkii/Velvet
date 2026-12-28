# Velvet user guide

[Overview and installation](../README.md) · [Keyboard shortcuts](#keyboard-shortcuts) · [Stream quality](#checking-stream-quality) · [Privacy](#privacy-and-limitations)

## First launch

The first launch presents a welcome panel. **Velvet → About Velvet** shows the installed version and build. In **Settings (⌘,)**, type one or more keywords to narrow the sidebar to matching categories.

Sign in on the Netflix page inside Velvet and choose a profile. The app remembers the WebKit session across launches.

After upgrading, **What’s New** introduces the release once. Choose **Help → What’s New in Velvet** to see it again. In **Settings → General → Appearance**, choose **OLED** for black backgrounds in Velvet’s interface. System, Dark and Light remain available. Netflix controls the appearance of its web pages and video.

## Software updates

By default, Velvet checks the latest stable GitHub release once per launch. Turn off **Settings → General → Check for updates at launch** to skip this request. **Velvet → Check for Updates…** works either way. Automatic checks stay quiet when no update is available or the network is down. The manual check shows errors and offers a retry.

Velvet requests a small signed file from GitHub without Netflix cookies, profile information or viewing history. It verifies the signature with a public key included in the app. A new release must have both a higher version and a higher build number. Choose **Download** to fetch the Apple silicon DMG. Velvet checks the file size and SHA-256 digest against the signed file before offering to save it. **Save and Open** saves a copy in your chosen folder. For installation, Velvet verifies and opens a separate copy in a private temporary folder. If the disk image doesn’t open automatically, Finder selects that private copy.

Quit Velvet. In Finder, drag the new app into Applications, choose Replace and eject the disk image. The update signature is separate from Apple notarization. These builds are ad hoc signed and unnotarized. For the first upgrade from 1.0, use the [release download](https://github.com/Flexxkii/Velvet/releases/latest).

## Home and search

### Home (⌘0)

Resume your latest unfinished title from the artwork, or browse Up Next, Favourites, Recently Watched, saved scenes and collections. Empty sections stay hidden. Use **Customize Home** to hide sections, drag to reorder them, change card size or show recommendations in a grid. Home opens by default once Netflix identifies the active profile. Upgrades keep a previously chosen launch screen or automatic resume. To open Browse Netflix (⌘1) on launch, use **Settings → General**.

### Discover on Home

Browse horizontal rows from the catalogue Netflix has rendered for the signed-in profile. The category menu opens For You, Series, Films or New & Popular in the same web view. Hover over artwork or use the card menu to play, favourite or queue a title. Opening a catalogue card shows a native detail sheet with the available backdrop, synopsis, rating, year, season count or runtime, format labels and episodes. A direct watch card starts playback. **Show in Netflix** opens the full listing. Format labels describe the listing. Verify the playing stream with ⌘I.

Rows, languages and season controls depend on Netflix’s current layout. The app reads rendered links and controls, so only loaded rows appear. Opening Home from the player keeps the video in the bottom corner. Play or pause, shrink or expand it, or click the video to return. You can browse the most recently loaded rows and save or queue titles. Previously seen details and scroll positions stay in memory for the active profile. **Load Catalogue**, **Show in Netflix**, a new Netflix search, or starting a different title leaves the current video. The same WebKit view handles all of them. **Browse Netflix** remains available at all times.

### Browsing

Choose **Customize Sidebar** beside the magnifying glass at the top of the sidebar. Hide destinations such as Games or Languages, or drag sections to reorder them. The arrows also move sections. **Restore Defaults** brings every item back. This layout applies to all profiles on this Mac. Hidden destinations remain in **Go** and their shortcuts still work.

The sidebar shows the current section and its keyboard shortcut. When it’s open, Velvet hides the matching Netflix tabs and search controls. Notifications, profiles and catalogue filters remain available. Collapse the sidebar to restore the full Netflix header. By default the sidebar closes when a title starts and returns to its previous position when you leave the player.

### Search (⌘F)

Typing matches local titles, collections, bookmarks and notes. Choose **Search Netflix** or press Return with no selection to submit a query. Use Down and the arrow keys to select a card, Return to open it and Escape to clear your selection. The poster grid combines library matches and the rendered Netflix results. Filter by format and available genres. Cards without a verified format stay in All. Opening a title can supply additional metadata. A listing opens native details over the grid. A direct watch link plays the title.

During playback, typing also searches the current profile’s Discover rows already loaded on Home. Choose **+ Up Next** under a result to queue it without leaving your video. Return with no selection highlights the first result. Choose **Search Netflix…** and confirm to leave the video and search the full catalogue. The list of loaded titles stays in memory for this session.

### Universal Search (⌘K)

Click the magnifying glass beside Velvet or press ⌘K. Search titles, favourites, queues, collections, bookmarks, folders, notes and commands. Filter by films, episodes or bookmarks. Episode classification uses the episode menu and available title labels. Right-click a title to save or queue it. Use ↑ and ↓ to select, Return to run and Escape to close. Search text stays local until you choose **Search Netflix**. When no saved item matches, click that action or select it with an arrow key and press Return. Pressing Return alone keeps the search local. Right-click a recent search to remove it or clear the current profile’s suggestions.

## Library and queue

### Library

Open a sidebar section or use the Go menu. The native library shares its window with the embedded video. Back returns to the previous native section after starting a title there. Search and sort within a section, switch between the grid and list, or use a title’s context menu to add it to Favourites or a custom collection. Create collections in the sidebar and edit or delete them from their header. My List still opens Netflix’s own list.

Continue Watching groups recognizable episodes by series and keeps the latest one. Opening a season in title details or the player’s episode list can supply episode counts and the next available episode for Watch Next. **Remove from Continue Watching** hides the entry while preserving its position. Restore it from Recently Watched. Completed titles can be hidden there or through Customize Home. Home leaves the featured title out of its Recently Watched row. The app keeps the latest 20 movies or episodes per recognized profile, including their progress, time remaining and available artwork. Use the row menu to remove an entry. The sidebar’s Resume shortcut and the [Dock menu](https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationdockmenu%28_%3A%29) resume the latest unfinished title. Netflix supplies the initial resume position. The app can correct a restart at the beginning if the saved position is buffered in the same video. **Settings → General → Resume the last title on launch** is off by default.

### Up Next

Queue films and episodes from the library, the player’s Save Title menu or **Up Next → Add Link** with a Netflix watch URL. Right-click a visible Netflix watch link or use the toolbar’s **Add to Up Next** to scan the visible catalogue. For a details-only card, queue it from native Home. The app reopens the listing and looks for a current Play or Resume control. A catalogue ID never becomes a watch ID by substitution. You can also use **Episodes (⌘E)** to queue a specific episode. Without a watch link, the app opens the original player and checks the season, number and title in the episode menu again. A missing or ambiguous match leaves the episode queued.

Use **Play Next** and **Play Last** to move an item, drag to reorder the unfiltered queue, or use Move Up and Move Down. Undo the latest removal from Up Next. When all durations are available, the estimate includes remaining time and projected finish. Otherwise it reports known time and missing durations. A title leaves the queue when Velvet confirms playback. If Netflix shows a trailer, opens a different episode or does not provide enough information to verify a selection, the entry stays queued. Private Viewing also keeps it queued. Near the end, one card offers the next queue item and Netflix’s next episode when available. Choose either, cancel the Velvet countdown, or use **Watch Credits** when Netflix exposes that control. With **Autoplay Up Next** enabled the queue takes priority. The postplay card or end of the video starts a five-second countdown for enabled automation. A paused or inactive player cannot advance the queue. End-of-episode sleep and the last minute of a sleep timer take priority. Netflix’s own autoplay can still act first.

### Bookmarks (⌘B)

Save a scene during playback or while paused. The time is captured when the sheet opens. Name it or accept the timestamp. Add notes and a folder if you like. Search across titles, names, notes and folders in Bookmarks. Find scenes in **Library → Bookmarks** or with ⌘K and use the row menu to edit or delete them. Choose **Undo** or press **⌘Z** in Bookmarks to restore the most recently deleted scene, notes and folder before leaving the section or changing another bookmark. The app checks the title and duration before using Netflix’s timeline or an already buffered segment. If Netflix cannot seek, the app displays the saved time for manual navigation.

## Episodes, audio and subtitles

### Episodes (⌘E)

Inspect the player’s available episodes, current selection, and any visible descriptions. Use the season controls when Netflix offers them. Choose an episode, Previous or Next, or open the player’s own list with **Show in Netflix**. The sheet closes on selection or when paused playback resumes.

### Watching preferences

In **Settings → Watching**, enter your preferred audio and subtitle languages as Netflix labels them. Blank fields leave Netflix’s selection alone. The app attempts a matching choice once per title on the recognized profile. Manual changes take priority. Press ⇧⌘A to pick from the tracks Netflix exposes, apply your choices or remember them for a recognized series. The app confirms changes only after reading back the selected options. Watching settings include original audio priority and fallback languages. Press ⇧⌘S to toggle subtitles when the selection is identifiable. Unavailable or ambiguous choices may require the Netflix menu.

### Smart Replay (⇧⌘R)

Go back 15 seconds by default. Change the interval in **Settings → Playback** or save an override for a series in **Audio & Subtitles**. If subtitles are off and the app can identify a suitable track, it turns them on for that segment. Press Smart Replay again during the segment to repeat it. Restoration follows playback time, including pauses. A manual selection takes precedence. Existing captions stay on. If Netflix’s selection cannot be verified, check Audio & Subtitles. Set separate 5, 10, 15 or 30 second skips in **Settings → Playback** for native transport controls.

### Subtitles

In **Settings → Watching**, enable subtitles while muted or customize text size, color and background. Unmuting restores the previous track unless you changed it. Styling applies to supported text captions only. Image captions and subtitles drawn inside video remain unchanged.

## Playback and window controls

### Menu bar

Choose **While playing** or **While a title is open** in **Settings → General → Menu bar controller**. Open it from the menu bar or press ⇧⌘U when enabled. The optional controller shows artwork, progress, time left, available quality and the next queued title. It can pause, resume, skip, mute, adjust volume and switch to Mini Player. The default is Off.

### Optional automation

Settings → Watching also has independent switches for intros, recaps and next episodes, all off by default. Intro and recap actions give you three seconds to cancel. A confirmed next episode uses the same five-second card as the queue. A sleep timer set to the end of the episode prevents Velvet from advancing. Netflix’s own autoplay setting still applies.

### Mini Player

During a title, press ⇧⌘M or choose **Playback → Enter Mini Player**. The same player shrinks into a resizable floating window. Move the pointer over the video or pause to show the floating controls. Hover over the speaker to change volume, or use the timeline when timing information is available. Double-click the video to return to the main window. Use Smart Replay or open Audio & Subtitles inside Mini Player. The episode list restores the main window. Mini Player settings offer compact or expanded controls, separate window and control opacity, snap distance and corner inset. Automatic entry when switching apps is optional and stays off during Private Viewing or when inactive windows are concealed. Choose a size or corner, skip, play, pause, open Playback Information or exit. The window follows the video aspect ratio and snaps near a corner when released. Choose Small, Medium or Large in **Settings → Mini Player** or resize manually. The app remembers the sizes and positions of both windows separately and restores the browsing sidebar on launch. Switch directly between Mini Player, Cinema Mode and macOS full screen. Velvet waits for each window transition to finish before resizing again. Exit Netflix’s own video full screen to use native window controls.

### Immersive playback

With the sidebar closed, the toolbar and window buttons hide after 2.5 seconds of playback. Move the pointer to the top edge, pause, or press ⌘I to bring them back. Choose a delay from 1 to 10 seconds in **Settings → Interface**, or toggle **Playback → Immersive Playback**. The pointer hides when idle over the active player. Interface settings also offer a clock with estimated finish time and momentary volume and seek feedback.

### Cinema Mode (⇧⌘C)

Enter from the standard window, Mini Player or macOS full screen. A full-screen window on the selected screen can stay in its existing Space when exiting Cinema. Choose the Desk or Movie preset for each display. Movie blacks out secondary displays while playing. You can also keep the cursor visible and suppress routine Velvet notices and overlays. In **Settings → Interface**, enable automatic macOS full screen and choose the current display or a preferred connected display. If that display is unavailable, choose the current screen, the largest usable desktop or the screen with the most potential HDR headroom. The optional fade respects Reduce Motion. Set secondary-screen dim strength or exempt a screen. Choose **Time and quality** for a compact overlay. Cinema Mode hides the sidebar and idle controls. Select automatic exit when leaving the player or when a title ends, or exit manually. The app restores the previous window when automatic full screen ends. Choose which title, progress and quality fields appear on pointer movement. Each connected display has its own exit behavior, idle delay and optional secondary display dimming. Dimming clears when you pause, switch apps or press Esc. HDR headroom describes the display’s capabilities. Check the playing stream separately with ⌘I.

### Playback controls

The window title follows the movie or episode when Netflix supplies it. With **Show in Now Playing** enabled, Velvet supplies title, timeline and available artwork to macOS. General settings let you disable artwork, turn [media keys](https://developer.apple.com/documentation/MediaPlayer/MPRemoteCommandCenter) off, keep play and pause, or add seeking with skip or track keys. macOS chooses the active media app. Use **Playback → Play or Pause** to control Velvet directly. Minimizing the window [pauses WebKit playback](https://developer.apple.com/documentation/webkit/wkwebview/pauseallmediaplayback%28completionhandler%3A%29) by default. Resume manually after restoring the window. Both options are in **Settings → General**. In **Settings → Playback**, pause on lock and keeping the display awake during playback default to on. Pause when headphones disconnect is optional. Detection depends on the lock notifications and the audio device type macOS reports. A wireless speaker can resemble a headset.

If Velvet stays open after you close the player window, it can unload an idle Netflix page after five minutes, or sooner if your Mac needs memory. Reopening then loads Netflix again and checks the active profile. Minimizing the window keeps the page loaded.

### Sleep timer

During a title, open **Playback → Sleep Timer** and select 15, 30, 45, 60 or 90 minutes, or the end of the current episode. Reopen this menu to check the remaining time, choose **Add 15 Minutes** or cancel. Each extension adds to the time left. End of Current Episode stays tied to the episode. The timer pauses by default. Optional quit applies to a countdown or confirmed end of playback. If Netflix advances during the credits without an explicit end, the app tries to pause the next episode and stays open. Manually switching titles near the credits can also trigger this pause.

### Recovery

When a confirmed Netflix startup percentage remains frozen for 15 seconds, Velvet can retry once after a cancellable five-second countdown. Turn this off in **Settings → Playback**. Manual pauses, sign-in or unknown controls require attention. A loading view shows available artwork and progress. The app watches for a blank catalogue, stuck navigation or an unresponsive player for 20 seconds. If the player hasn’t started after 25 seconds or its playback position stops advancing for 18 seconds during play or buffering, Velvet can offer **Retry**. If playback is still paused at startup, try **Play** without reloading. An unfamiliar layout prompts you to check Netflix’s controls. **Retry** reloads the current page and attempts to return to the last observed position for the same video. Dismiss the suggestion to continue waiting. In **Settings → Playback** you can enable automatic recovery with one to three attempts per title. A five-second countdown lets you cancel. The app defers retries while offline, locked or minimized. It can retry failed loads after reconnecting and request playback after waking if the title was playing before sleep. An intentional pause or lock takes priority. A stalled startup or sign-in may need your attention. Check for a macOS Keychain prompt and respond directly in macOS. Velvet cannot determine whether a prompt is present. Netflix dialogs may also need a response. A normal pause after playback starts does not trigger a retry. The detector cannot identify frozen pictures when the video clock continues advancing.

## Keyboard shortcuts

Change six playback and privacy shortcuts in **Settings → Interface**. The editor checks for conflicts and offers a reset. Press ⌘/ for the current assignments. The defaults are listed below.

| Shortcut | Action |
| --- | --- |
| Space | Play or pause the focused video |
| ← and → | Seek backward or forward 10 seconds |
| ↓ and ↑ | Adjust video volume |
| M | Toggle mute |
| F | Toggle Netflix full screen |
| ⌘K | Universal Search |
| ⌘0 | Native Home |
| ⇧⌘R | Smart Replay |
| ⇧⌘P | Toggle Private Viewing |
| ⇧⌘U | Open or close the enabled menu bar controller |
| ⌘B | Save the current scene |
| ⌘E | Browse episodes |
| ⇧⌘A | Open Audio & Subtitles |
| ⇧⌘S | Toggle subtitles |
| ⌘L | Open a Netflix watch or title link without tracking parameters |
| ⌘/ | Show keyboard shortcuts |
| ⌘F | Open Search. During playback, Return selects a match before opening it. |
| ⌘1 through ⌘7 | Browse Netflix, Series, Films, New & Popular, Games, Languages and My List |
| ⌘[ and ⌘] | Back and forward |
| ⌘R | Reload the current page |
| ⇧⌘M | Enter or exit Mini Player |
| ⇧⌘C | Toggle Cinema Mode |
| ⌘M | Minimize the window |
| ⇧⌘T | Toggle Keep on Top |
| ⇧⌘I | Toggle Immersive Playback |
| ⌘I | Open or close Playback Information during a title |
| ⌘, | Open Settings |

The green window button puts the whole Velvet window in macOS full screen. Netflix’s own full-screen button moves just the player to a separate Space.

While the player is fullscreen, press **⌘0** or choose **Browse Netflix** in the original window. Velvet loads a separate catalogue only when you ask to browse. Previews stay silent. Choosing another title asks for confirmation before replacing the video.

Velvet unloads the catalogue after a minute out of view, or sooner if your Mac needs memory. Press **⌘0** to reload the last catalogue page. The scroll position and Back history reset. A pending title confirmation keeps the page open.

Press **⌘E** or click **Episodes** to see the current series when Netflix offers a list. If the list is read-only while the player is in another Space, choose **Show in Netflix** to make your selection in the player.

Use **Return to Player** to go back to the video in its own Space. **Exit Full Screen** brings that same player back into the window. To switch profiles, exit full screen first.

## Checking stream quality

1. Choose **Playback → Play Test Episode – Our Planet II** or search for the series and play [Chapter 1, World on the Move](https://www.netflix.com/watch/81236554). Allow playback quality to increase.
2. Press **⌘I** to see video dimensions and playback state. To see the video codec, bitrate, HDR support and frame counts, close the panel, focus the windowed player, press **Control + Option + Shift + D** to open Netflix’s diagnostics, then press **⌘I**.
3. Check that the state is **Playing**. The resolution comes from Netflix’s playing bitrate line when available and otherwise from the video element. Dolby Vision is shown only when the video codec identifies it. HDR support by itself cannot establish a Dolby Vision stream.
4. **Live** shows current readings. **Session** shows playback health, time to first playback and 4K, resolution changes, average and peak video bitrate, and rebuffer estimates. Time to 4K starts at first playback and excludes observed pauses and seeks. Bitrates use only available playing samples. **Trends** shows width, bitrate, rebuffering and frame drops over 1, 5 or 15 minutes. Hover or drag across a chart to inspect individual samples. Click to hold a reading and choose **Live** to resume following the player. **Events** shows changes in bitrate and resolution and compares samples across window transitions. Session shows the cumulative frame counter and separates measured drops around seeks from ordinary playback. Startup and unobserved intervals can make the cumulative and sampled counts differ. Time in 4K and confirmed Dolby Vision counts short, uninterrupted intervals with matching evidence at both ends. Each percentage uses the time with that measurement available. Dolby Vision requires a visible codec reading. HDR support describes capability. **Compare** displays the current session alongside the previous anonymous summary. Stability reports the percentage of passed checks after ten observations. In **Settings → Advanced**, enable an optional quality overlay or in-player alerts for sustained resolution drops. Missing measurements leave gaps. **Copy** includes just the current measurements. **Export** saves a tab-separated session report. Including the previous anonymous summary requires explicit selection. Both exclude titles, viewing positions and identifiers.
5. Close the panel and use the Netflix shortcut again to hide the diagnostics. Netflix can change its shortcut and English field names, so unavailable measurements are omitted.

## Privacy and limitations

Sign out in Netflix’s account menu. The app uses a separate WebKit session and the default user agent. It restricts main-window navigation to HTTPS Netflix domains. The header adjustment uses a removable stylesheet for known catalogue controls. If Netflix changes its layout, some links may reappear.

### App Lock

Turn on authentication in **Settings → Advanced**. Velvet uses [macOS device owner authentication](https://developer.apple.com/documentation/LocalAuthentication/LAPolicy/deviceOwnerAuthentication) for enabling, disabling and unlocking the app. It locks on launch, window close, Mac lock and after the chosen idle period while paused or browsing. You can also choose **Velvet → Lock Velvet**. Locking pauses and conceals the web view, closes personal controls and clears the app’s Now Playing entry. This is a local interface lock. It does not encrypt the library or sign you out of Netflix.

Velvet checks App Lock in the macOS login Keychain before opening the Netflix session. If you enabled App Lock in an older version, your next successful unlock saves that setting in Keychain. After an update, macOS may ask you to authorize Keychain access again. If Velvet can’t read the setting, unlock your login keychain and try again. A missing or damaged enrollment requires authentication to repair. Managed settings take priority.

### Profile privacy

Choose whether a recognized profile starts in Private Viewing, hides the whole window when inactive, or saves searches. Turning off searches for that profile clears its saved suggestions. The global search switch has priority.

### Private Viewing (⇧⌘P)

Pause automatic local history, recent searches and queue advancement for this launch. Velvet clears its Now Playing entry, redacts the menu bar and hides personal library views when inactive. The video itself can stay visible. Manual saves still change the library. You can turn Private Viewing on automatically when this Mac locks in **Settings → Advanced**. Netflix still receives requests and may record viewing and searches. This mode does not sign you out or clear WebKit data.

### Profile data

Velvet stores watch paths, titles, positions, durations, permitted Netflix artwork URLs, bookmarks and notes, saved titles, queues, collections, submitted searches and language choices in local preferences. **Switch Profile** reveals the Netflix menu. Netflix handles switching and any PIN. Home layout, skip and replay intervals, subtitle style, autoplay choices and Cinema presets follow recognized profiles. Automatic full screen, App Lock and history controls apply to all profiles. **Settings → Watching** can conceal episode summaries and thumbnails in native episode lists.

The lookup key uses a hash of the visible profile name. When Netflix exposes a duplicate name with distinct avatar paths, local avatar digests help separate the libraries. An unresolved duplicate or conflicting profile labels keep local data hidden until Velvet can identify the viewer. Changing an avatar may result in a separate local library. The app imports the saved 0.5 title automatically. If identification fails, visit Browse Netflix after choosing a profile. Use unique names if Netflix does not expose enough information to distinguish two profiles.

**Settings → Advanced → Library & privacy** exports and imports the active profile’s library as readable JSON. Files include history, bookmarks, notes, folders, queue, favourites and collections. They exclude language settings, profile keys, cookies and login details. Import validates the file, retains current entries on conflict and skips incoming history when history is off. Local backups are optional and hold one previous library per profile before edits or a change of title. Restore replaces that profile’s library and saves the current copy for undo. Exported files remain where you saved them.

Imports support files up to 8 MiB, 20 recent titles, 100 collections and 1,000 entries each in bookmarks, Up Next, favourites or any one collection. The overall limit is 5,000 entries, counting each collection and each item in it. The limits apply to the incoming file and the merged library. If a limit is exceeded, Velvet leaves your library unchanged. You can still export an older library that exceeds the entry limits or restore it from a local backup. Reduce its size before relying on a JSON export for reimport.

If Velvet cannot read a local library or its privacy choices, it hides personal data and pauses automatic recording. In **Settings → Advanced → Library & privacy**, choose **Retry** to read the data again. **Reset Damaged Data** asks before resetting individual records or an unreadable file for all profiles. Resetting privacy choices restores the defaults, including saved searches. Check the settings before continuing. Velvet keeps a local recovery copy until you clear the affected data or sign out. A full-file copy can contain several profiles and requires clearing the data for all profiles. If Velvet cannot read its profile identity records, **Erase All Local Viewer Data** also clears those records and all other profiles’ local data.

**Settings → Advanced → Clear Local History** clears automatic viewing records for all profiles on this Mac. Turning history off has the same effect. Both actions clear local backups. Manual library entries and language preferences remain available independently. **Erase All Local Viewer Data** clears those too. When Velvet detects Netflix’s sign-out or sign-in page it clears all local profile records, including bookmarks and language choices, to prevent another account with the same profile name from inheriting them. No local removal edits Netflix’s account history.

On watch pages, Velvet checks the title, timeline and visible video state once per second. The quality badge and information panel also read dimensions and selected visible playback measurements. Quality history stays in memory. Only the previous anonymous summary is retained for comparison when the session changes. Brief stalls between samples may go undetected. The app saves no raw diagnostics. Avoid sharing the full Netflix overlay because it can contain device and session identifiers.

The app reports the stream’s dimensions and format. The display scales the video to fit. Panel brightness and HDR tone mapping require separate measurements. Availability can vary by title, display, account and service behavior. See [Netflix’s Mac requirements](https://help.netflix.com/en/node/55764).
