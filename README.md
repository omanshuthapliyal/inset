# Inset

Keep a video in the corner of your full-screen work.

Inset is a tiny native floating YouTube player for macOS. It stays on top of full-screen apps like VS Code, Xcode and your terminal, follows you across every Space, and never steals focus from what you are working on.

Browser Picture-in-Picture windows disappear when you switch to another app's full-screen Space. Inset doesn't.

## Why I built this

I like having a talk, lecture or tutorial playing while I develop, and I work with my editor in full screen. Browser Picture-in-Picture vanishes the moment you switch to a full-screen Space, so the video was never where I needed it. The popular apps that solve this were paywalled, and the free ones I found were heavy Electron wrappers or long abandoned. I really wanted the capability, so I built a small native one that does exactly this, and made it free and open source.

<p align="center">
  <img src="docs/screenshots/player.png" width="640" alt="The Inset player showing a video, with its hover bar: drag handle, S, M and L size buttons, opacity slider, link, ghost mode and close buttons">
  <br>
  <sub>Hovering shows the controls bar; it fades out after 1.5 seconds. The window resizes from any edge and stays 16:9.</sub>
</p>

## Contents

- [Why I built this](#why-i-built-this)
- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Usage](#usage)
  - [Opening videos](#opening-videos)
  - [The player window](#the-player-window)
  - [Command line](#command-line)
  - [URL scheme](#url-scheme)
  - [Keyboard shortcuts](#keyboard-shortcuts)
  - [Menu bar and settings](#menu-bar-and-settings)
  - [Scripting examples](#scripting-examples)
- [Troubleshooting](#troubleshooting)
- [Uninstalling](#uninstalling)
- [How it works](#how-it-works)
- [Building releases](#building-releases)
- [Project layout](#project-layout)
- [License](#license)

## Features

- **Stays above full-screen apps** and on every Space, without taking keyboard focus.
- **Tiny and native.** About 1 MB universal app, 780 KB download. Pure AppKit and WebKit with zero dependencies, compared with the 150 to 250 MB of Electron alternatives.
- **Scriptable.** An `inset` command line tool and an `inset://` URL scheme control the running player: play, pause, seek, speed, volume, queue, window size and position, and `status --json`.
- **Resumes where you left off** in every video.
- **Queue and playlists.** Line up videos with `inset add`, or open a YouTube playlist link.
- **Global hotkeys** that work from any app and need no Accessibility permission, plus media keys and Control Center.
- **Stays out of the way.** Opacity control, ghost mode (clicks pass through to the app underneath), corner snapping, and an optional mode where the player slides away from your cursor.
- **Auto-pause** while another app is using your microphone or camera (you joined a call), and when the screen locks or the Mac sleeps.
- **No permissions to grant.** No Screen Recording, Accessibility, microphone or camera prompts.

## Requirements

- macOS 13 Ventura or later
- Apple Silicon or Intel Mac

## Installation

### Option 1: Homebrew (recommended)

```sh
brew tap omanshuthapliyal/inset https://github.com/omanshuthapliyal/inset
brew install --cask omanshuthapliyal/inset/inset
```

The first command adds this repository as a Homebrew tap (it holds the cask in `Casks/`); you only run it once. Homebrew does not load casks from third-party taps until you trust them, and installing by the full name `omanshuthapliyal/inset/inset` trusts just this cask. The second command installs `Inset.app` into `/Applications` and the `inset` command line tool, and clears the download quarantine so macOS lets the unnotarized app open. Update with `brew upgrade --cask inset`.

### Option 2: Download the app

1. Download `Inset-<version>.dmg` from the [latest release](https://github.com/omanshuthapliyal/inset/releases/latest).
2. Open the DMG and drag **Inset** onto the **Applications** folder.
3. Launch Inset from Applications. It runs in the menu bar; there is no Dock icon.

   Releases are not notarized yet, so the first launch may be blocked with a message that Apple could not verify the app. Either right-click Inset in Applications and choose **Open**, or run:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Inset.app
   ```

4. Optional: add the `inset` command line tool to your PATH.

   ```sh
   # Apple Silicon with Homebrew installed (no sudo needed)
   ln -sf /Applications/Inset.app/Contents/MacOS/Inset /opt/homebrew/bin/inset

   # Otherwise
   sudo ln -sf /Applications/Inset.app/Contents/MacOS/Inset /usr/local/bin/inset
   ```

### Option 3: Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). Xcode itself is not required.

```sh
git clone https://github.com/omanshuthapliyal/inset.git
cd inset
./build.sh
```

`build.sh` compiles with `swiftc`, installs `/Applications/Inset.app`, and links the `inset` command into `/opt/homebrew/bin` (or `/usr/local/bin`, asking for your password if that folder needs it).

| Command | What it does |
|---|---|
| `./build.sh` | Build for this Mac, install, link the CLI |
| `./build.sh --no-install` | Build only, into `./build` |
| `./build.sh --universal` | Build for both Apple Silicon and Intel |
| `scripts/package.sh` | Universal DMG in `./dist` |

## Quick start

```sh
inset 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'
```

Or copy a YouTube link anywhere and press **Control+Option+Command+V**.

Hover over the player to show its controls. Click the menu bar icon for everything else.

## Usage

### Opening videos

Any of these work, from the command line, the clipboard, or the URL field in the player:

| Input | Example |
|---|---|
| Watch link | `https://www.youtube.com/watch?v=dQw4w9WgXcQ` |
| Short link | `youtu.be/dQw4w9WgXcQ` |
| Shorts | `https://youtube.com/shorts/dQw4w9WgXcQ` |
| Embed or live | `https://www.youtube.com/embed/dQw4w9WgXcQ`, `.../live/<id>` |
| Playlist | `https://www.youtube.com/playlist?list=PL...` |
| Video in a playlist | `https://www.youtube.com/watch?v=<id>&list=PL...` |
| Raw video ID | `dQw4w9WgXcQ` |

Links without `https://` are fine, and mobile (`m.youtube.com`) links work too.

**Timestamps.** `t=` and `start=` are honored in any of these forms: `t=90`, `t=90s`, `t=1m30s`, `t=1h2m3s`, `#t=1:30`.

**Resume.** Reopening a video continues from where you stopped (once you are more than 15 seconds in). An explicit timestamp in the link wins over the saved position, and `--from-start` ignores both:

```sh
inset dQw4w9WgXcQ --from-start
```

There are three ways to load a video while Inset is running:

- Run `inset <link>` again. It replaces the current video in the existing window.
- Copy a link and press **Control+Option+Command+V**, or click the player and press **Command+V**.
- Click the link button in the hover bar (or press **Control+Option+Command+L**) and type or paste a link.

### The player window

Move the mouse over the player to show the hover bar. It hides again after 1.5 seconds without movement.

| Control | What it does |
|---|---|
| Grip (left) | Drag to move the window. Any empty part of the bar also drags. |
| S / M / L | Resize to 320x180, 480x270 or 640x360 |
| Opacity slider | 20% to 100% |
| Link button | Opens the URL field, prefilled from the clipboard if it holds a YouTube link |
| Cursor button | Turns on ghost mode |
| X | Hides the player and pauses. Inset keeps running in the menu bar, so hotkeys still work. |

- **Resizing.** Drag any edge or corner, or the grip in the bottom-right corner. The window always keeps a 16:9 shape.
- **Ghost mode.** Clicks pass straight through the player to the app underneath. Turn it off from the menu bar icon or with **Control+Option+Command+G**.
- **Dodge cursor** (off by default, in Settings). The player slides to the other side of the screen when the pointer reaches it. Hold **Option** to interact with it normally.
- **Hiding.** Hiding the player pauses the video, and showing it resumes it.
- **Remembered between launches:** window position, size and opacity.

When a video can't be played (for example, its owner has disabled embedding), Inset shows the reason with buttons to open it on YouTube, skip to the next queued video, or dismiss. If something is queued, it skips automatically after a few seconds.

<p align="center">
  <img src="docs/screenshots/embed-blocked.png" width="480" alt="Inset explaining that the owner of a video does not allow it to be played outside YouTube, with Open on YouTube and Dismiss buttons">
</p>

### Command line

```
inset <link>                     Play a video or playlist now
inset <command> [arguments] [--json]
```

Commands go to the running player. `play`, `add` and `show` start Inset if it is not running; other commands report that it isn't.

**Playback**

| Command | Example | Description |
|---|---|---|
| `play [link] [--from-start]` | `inset play` | Play a link, or resume the current video |
| `pause` | `inset pause` | Pause |
| `toggle` | `inset toggle` | Play or pause |
| `seek <time>` | `inset seek +30`, `inset seek -10`, `inset seek 1:30` | Relative with `+` or `-`, otherwise absolute. Seconds, `m:ss`, or `1m30s` |
| `speed <rate>` | `inset speed 1.5` | 0.25 to 2 |
| `volume <0-100>` | `inset volume 40` | Set volume (also unmutes) |
| `mute`, `unmute` | `inset mute` | |
| `next` | `inset next` | Next in the playlist, then the queue |
| `prev` | `inset prev` | Restart the video, or go back if you're in the first 3 seconds |

**Queue**

| Command | Example | Description |
|---|---|---|
| `add <link>` | `inset add youtu.be/dQw4w9WgXcQ` | Add to the end of the queue (plays now if nothing is loaded) |
| `queue` | `inset queue` | List queued videos |
| `clear` | `inset clear` | Empty the queue |

When a video ends, the next queued one starts automatically.

**Window**

| Command | Example | Description |
|---|---|---|
| `show`, `hide` | `inset hide` | Hide pauses; show resumes |
| `size <s\|m\|l\|width>` | `inset size l`, `inset size 800` | Resize, keeping 16:9 |
| `snap <tl\|tr\|bl\|br>` | `inset snap br` | Move to a screen corner |
| `opacity <20-100>` | `inset opacity 60` | Also accepts `0.6` or `60%` |
| `ghost [on\|off\|toggle]` | `inset ghost on` | Click-through mode |
| `browser` | `inset browser` | Pause and open the video in your browser at the current time |

**Info and lifecycle**

| Command | Description |
|---|---|
| `status` | What's playing, position, speed, volume, queue length |
| `status --json` | The same as JSON, for scripts |
| `quit` | Quit Inset (the close button, Esc and Command+W only hide it) |
| `--version`, `--help` | |

Example `status --json` output:

```json
{"author":"jawed","callActive":false,"duration":19,"ghost":false,"muted":false,"opacity":1,
 "position":4.9,"queue":[],"rate":1,"running":true,"size":[480,270],"state":"playing",
 "title":"Me at the zoo","url":"https://www.youtube.com/watch?v=jNQXAC9IVRw&t=4s",
 "videoId":"jNQXAC9IVRw","visible":true,"volume":100}
```

`state` is one of `idle`, `unstarted`, `buffering`, `playing`, `paused`, `ended`, `cued` or `error`. When it is `error`, `error` and `errorCode` explain why. With a playlist, `playlistIndex` and `playlistLength` are included.

**Exit codes:** `0` success, `1` the command failed, `2` the input is not a YouTube link, `3` Inset is not running.

### URL scheme

Every command is also available as an `inset://` link, for launchers and tools that can open URLs:

```sh
open 'inset://play?url=https://youtu.be/dQw4w9WgXcQ'
open 'inset://add?url=https://youtu.be/dQw4w9WgXcQ'
open 'inset://seek?to=+30'
open 'inset://speed?value=1.5'
open 'inset://pause'
```

The format is `inset://<command>?url=...` or `?value=...` (or `?to=...`). Add `&fromStart=1` to `play` to ignore the saved position.

### Keyboard shortcuts

**Global hotkeys** work from any app. They all use **Control+Option+Command** and can be turned off in Settings.

| Key | Action | Key | Action |
|---|---|---|---|
| P | Play / pause | H | Show / hide |
| Left / Right | Back / forward 10 seconds | G | Ghost mode on / off |
| [ / ] | Previous / next | Up / Down | Opacity +10% / -10% |
| V | Play the link on the clipboard | = / - | Bigger / smaller (15%) |
| A | Queue the link on the clipboard | 1 / 2 / 3 / 4 | Snap top-left / top-right / bottom-left / bottom-right |
| L | Enter a link | O | Open in browser at the current time |

**When the player has focus** (click it once):

| Keys | Action |
|---|---|
| Command+V | Play the link on the clipboard |
| Command+L | Enter a link |
| Command+= / Command+- | Bigger / smaller (15%) |
| Command+Up / Command+Down | Opacity +10% / -10% |
| Command+W or Esc | Hide and pause (Control+Option+Command+H or `inset show` brings it back) |
| Command+Q | Quit |

**Media keys** (play/pause, next, previous) and the **Now Playing** controls in Control Center also work, including scrubbing.

### Menu bar and settings

The menu bar icon shows the current video and offers play/pause, next, open in browser, loading from the clipboard, the queue, size, corner snapping, opacity, ghost mode and Settings. The icon changes while ghost mode is on.

| Setting | Default | Description |
|---|---|---|
| Resume Where I Left Off | On | Save and restore the position for each video |
| Pause During Calls | On | When another app starts using the microphone or camera while a video plays, pause it and resume when the call ends. Videos you start during a call play normally. Siri and Dictation don't count as calls. |
| Pause When Screen Locks | On | Pause on lock, resume on unlock (sleep always pauses) |
| Dodge Cursor | Off | Player slides away from the pointer; hold Option to use it |
| Global Hotkeys | On | Turn off if they clash with another app |
| Open at Login | Off | Start Inset when you log in |

**Settings > Hotkey Reference** lists every hotkey.

### Scripting examples

Play whatever link is on the clipboard:

```sh
inset "$(pbpaste)"
```

Pause if something is playing (for a "focus mode" script):

```sh
[ "$(inset status --json | python3 -c 'import json,sys; print(json.load(sys.stdin).get("state"))')" = playing ] && inset pause
```

A [Raycast](https://www.raycast.com) script command, saved as `inset-clipboard.sh` in your script commands folder:

```bash
#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title Play Clipboard in Inset
# @raycast.mode silent
/opt/homebrew/bin/inset "$(pbpaste)"
```

In the Shortcuts app, use the **Open URLs** action with an `inset://` link, or **Run Shell Script** with any `inset` command.

## Troubleshooting

**"The owner of this video does not allow it to be played outside YouTube" (error 101 or 150).** The uploader has disabled embedding, so the video only plays on youtube.com. The overlay's button, `inset browser`, or Control+Option+Command+O opens it there at the current time.

**Status briefly says "paused" right after a video starts.** YouTube is probably showing an ad inside the player. Playback continues on its own.

**macOS says the app can't be opened or is damaged.** The build isn't notarized. See step 3 of [Installation](#option-2-download-the-app).

**A hotkey does nothing.** Inset has to be running for its hotkeys to work: check for the icon in the menu bar. Start it with `inset show` or from Spotlight, and turn on Settings > Open at Login to keep it available. If it is running, another app may already own that key combination. Turn Global Hotkeys off and on in Settings, or check Console for a message from Inset about hotkeys that could not be registered.

**`inset: command not found`.** Link the CLI as in step 4 of [Installation](#option-2-download-the-app), then open a new terminal.

**Open at Login doesn't stick.** Add Inset manually in System Settings > General > Login Items.

**Debug log.** Turn it on, restart Inset, and read the log:

```sh
defaults write com.omanshuthapliyal.inset debugLog -bool YES
inset quit; inset show
tail -f ~/Library/Logs/Inset-debug.log
```

## Uninstalling

Installed with Homebrew:

```sh
brew uninstall --cask inset          # app and CLI
brew uninstall --cask --zap inset    # also settings, resume positions and caches
brew untap omanshuthapliyal/inset    # optional: remove the tap
```

Installed from the DMG or source:

```sh
inset quit
rm -rf /Applications/Inset.app
rm -f /opt/homebrew/bin/inset          # or: sudo rm -f /usr/local/bin/inset
defaults delete com.omanshuthapliyal.inset
rm -rf ~/Library/WebKit/com.omanshuthapliyal.inset ~/Library/Caches/com.omanshuthapliyal.inset \
       ~/Library/HTTPStorages/com.omanshuthapliyal.inset*
```

## How it works

- **Full-screen Spaces.** The player is an `NSPanel` with `[.borderless, .resizable, .nonactivatingPanel]` at `.screenSaver` window level and `[.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]` collection behavior.
- **No Error 153.** The player page is loaded with `loadHTMLString(_:baseURL:)` using `https://localhost` as its origin, and embeds the video in an iframe with `referrerpolicy="strict-origin-when-cross-origin"`, so YouTube receives a valid referrer.
- **Control.** YouTube's IFrame Player API attaches to that same iframe and reports state to native code through a `WKScriptMessageHandler`.
- **CLI.** It talks to the running app with distributed notifications carrying JSON requests and replies.
- **Hotkeys.** Carbon `RegisterEventHotKey`, which needs no permission and keeps the key combination from reaching the app underneath.
- **Call detection.** The CoreAudio process list (`kAudioProcessPropertyIsRunningInput`) and the CoreMediaIO "device is running somewhere" flag. Reading these needs no permission and does not turn on the recording indicator.

## Building releases

```sh
scripts/package.sh
```

This builds a universal app and writes `dist/Inset-<version>.dmg`.

**Notarized builds** need an Apple Developer ID:

```sh
xcrun notarytool store-credentials inset --apple-id you@example.com --team-id TEAMID
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=inset \
  GITHUB_REPO=omanshuthapliyal/inset scripts/package.sh
```

**Releasing a new version:**

1. Bump `VERSION`, commit, and push a matching tag. The release workflow builds the DMG and attaches it to a new GitHub release:

   ```sh
   git tag -a v1.2.0 -m "Inset 1.2.0" && git push origin main v1.2.0
   ```

   If the job never starts ("The job was not acquired by Runner"), rerun it from **Actions > release > Run workflow** with the tag, or upload `dist/Inset-<version>.dmg` from `scripts/package.sh` to the release by hand.

2. Point the Homebrew cask at the published DMG. The script downloads it, writes `Casks/inset.rb` with its checksum, and commits:

   ```sh
   scripts/update-tap.sh --push
   ```

The bundle ID and app names are set once, at the top of `build.sh`.

## Project layout

```
Sources/main.swift              CLI: argument parsing, talking to the running app, launching it
Sources/IPC.swift               Request and reply messaging, JSON writer
Sources/Commands.swift          Command set shared by the CLI, URL scheme and menus
Sources/AppDelegate.swift       Menu bar menu, hotkey bindings, wiring
Sources/PlayerController.swift  Panel, WebKit bridge, queue, resume, sizing, ghost and dodge modes
Sources/HUD.swift               Hover bar, URL field, error overlay, resize grip
Sources/YouTube.swift           Link, playlist and timestamp parsing; player page and JS bridge
Sources/Playback.swift          Settings, playback state, resume store, debug log
Sources/NowPlaying.swift        Control Center and media keys
Sources/Hotkeys.swift           Global hotkeys
Sources/AutoPause.swift         Lock, sleep and call detection
scripts/make-icon.swift         Renders the app icon
scripts/package.sh              Universal DMG, optional notarization
scripts/update-tap.sh           Updates the Homebrew cask from a published release
Casks/inset.rb                  Homebrew cask (this repo is also the Homebrew tap)
build.sh                        Build, sign, install; generates build/obj/BuildConfig.swift
```

## License

MIT. See [LICENSE](LICENSE).

Inset is not affiliated with YouTube or Google.

Screenshot: *Big Buck Bunny* (c) Blender Foundation, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), [peach.blender.org](https://peach.blender.org).
