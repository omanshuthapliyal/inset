# Inset

Keep a video in the corner of your full-screen work.

Inset is a tiny native floating YouTube player for macOS that stays on top of full-screen apps. An inset is a small picture placed inside a larger one; here the larger one is your editor.

Browser Picture-in-Picture windows disappear when you switch to a full-screen VS Code, Xcode or terminal Space. Inset doesn't: it is a borderless panel at screen-saver level that joins every Space, including full-screen ones, without taking focus away from the app you're working in.

- **Tiny.** About 1 MB universal app and a 780 KB DMG, compared with the 150 to 250 MB of the Electron alternatives. Pure AppKit + WebKit, zero dependencies, no Xcode project.
- **Scriptable.** `inset <url>`, plus `pause`, `seek`, `speed`, `add`, `status --json` and more for the running instance. Works from scripts, Raycast, Alfred, Shortcuts or an AI agent.
- **Remembers where you were.** Reopening a video resumes at your last position.
- **Stays out of the way.** System-wide hotkeys (no Accessibility permission), media keys and Control Center, ghost mode (clicks pass through), dodge-the-cursor mode, and auto-pause when you join a call or lock the screen.
- **No permissions.** Nothing to approve: no Screen Recording, Accessibility, microphone or camera prompts.

## Install

**Homebrew** (once a release is published):

    brew install --cask <tap>/inset

**DMG**: download from Releases and drag Inset to Applications. Builds are not notarized yet. If macOS blocks the first launch, run `xattr -dr com.apple.quarantine /Applications/Inset.app` or right-click the app and choose Open.

**From source** (requires the Xcode command line tools):

    ./build.sh               # compile, install /Applications/Inset.app, link the inset CLI into /opt/homebrew/bin (or /usr/local/bin)
    ./build.sh --no-install  # build only, into ./build
    scripts/package.sh       # universal DMG in ./dist and a Homebrew cask

## Use

    inset 'https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s'
    inset youtu.be/dQw4w9WgXcQ
    inset 'https://www.youtube.com/playlist?list=PL...'
    inset add 'https://youtu.be/...'     # queue it up
    inset pause | toggle | next | prev
    inset seek +30 | seek -10 | seek 1:30
    inset speed 1.5 | volume 40 | mute
    inset size l | snap br | opacity 60 | ghost toggle
    inset browser                        # hand off to your browser at the current time
    inset status                         # or: inset status --json

Accepted inputs: `watch?v=`, `youtu.be/`, `shorts/`, `embed/`, `live/` and `playlist?list=` links, or a raw 11-character video ID. `t=` and `start=` timestamps are honored (`90`, `90s`, `1m30s`, `1:30`). An explicit timestamp overrides the saved resume position; `--from-start` ignores both.

Commands go to the running instance. `play`, `add` and `show` start Inset if it isn't running. Exit codes: 0 ok, 1 command failed, 2 bad input, 3 not running.

Everything is also available as a URL, for tools that can open links:

    open 'inset://play?url=https://youtu.be/dQw4w9WgXcQ'
    open 'inset://seek?to=+30'
    open 'inset://pause'

### Controls

Hover the player to show the top bar: drag handle, S/M/L size presets, opacity slider, URL entry, ghost mode and close. Drag the edges or the bottom-right grip to resize; the aspect ratio stays at 16:9.

**Global hotkeys** (Control + Option + Command, work from any app):

| Key        | Action                     | Key      | Action                 |
|------------|----------------------------|----------|------------------------|
| P          | Play / pause               | H        | Show / hide (pauses)   |
| Left/Right | Back / forward 10 s        | G        | Ghost mode on / off    |
| [ / ]      | Previous / next            | Up/Down  | Opacity +/- 10%        |
| V          | Play URL from clipboard    | = / -    | Bigger / smaller       |
| A          | Queue URL from clipboard   | 1 to 4   | Snap to a corner       |
| L          | Enter a URL                | O        | Open in browser        |

**When the player has focus** (click it once): Cmd+V plays the clipboard URL, Cmd+L opens URL entry, Cmd+= and Cmd+- resize, Cmd+Up and Cmd+Down change opacity, Cmd+W or Esc quits.

Media keys and the Now Playing widget in Control Center also control playback.

### Settings (menu bar icon > Settings)

- Resume where I left off (on)
- Pause during calls: pauses while another app is using the microphone or camera, then resumes (on)
- Pause when the screen locks (on)
- Dodge cursor: the player slides away from the pointer; hold Option to interact with it (off)
- Global hotkeys (on)
- Open at login

## How it works

- **Full-screen Spaces.** An `NSPanel` with `[.borderless, .resizable, .nonactivatingPanel]` at `.screenSaver` level and `[.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]` collection behavior.
- **No Error 153.** The player page is loaded with `loadHTMLString(_:baseURL: https://localhost)` and embeds the video in an iframe with `referrerpolicy="strict-origin-when-cross-origin"`, so YouTube receives a valid referrer.
- **Control.** YouTube's IFrame Player API attaches to that same iframe and reports state to native code through a `WKScriptMessageHandler`.
- **Hotkeys.** Carbon `RegisterEventHotKey`, which needs no permission and keeps the key combo from reaching the app underneath.
- **Call detection.** The CoreAudio process list (`kAudioProcessPropertyIsRunningInput`) and the CoreMediaIO "running somewhere" flag. Reading these needs no permission and does not turn on the recording indicator.

## Notarized releases

With an Apple Developer ID:

    xcrun notarytool store-credentials inset --apple-id you@example.com --team-id TEAMID
    SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=inset \
      GITHUB_REPO=you/inset scripts/package.sh

Pushing a `vX.Y.Z` tag that matches `VERSION` builds the DMG in GitHub Actions and attaches it to a release.

## Layout

    Sources/main.swift              CLI: argument parsing, talking to the running app, launching it
    Sources/IPC.swift               Request/reply over distributed notifications, JSON writer
    Sources/Commands.swift          Command vocabulary shared by the CLI, URL scheme and menus
    Sources/AppDelegate.swift       Menu bar menu, hotkey bindings, wiring
    Sources/PlayerController.swift  Panel, WebKit bridge, queue, resume, sizing, ghost and dodge modes
    Sources/HUD.swift               Hover bar, URL bar, error overlay, resize grip
    Sources/YouTube.swift           URL, playlist and timestamp parsing; player page and JS bridge
    Sources/Playback.swift          Settings, playback state, resume store
    Sources/NowPlaying.swift        Control Center and media keys
    Sources/Hotkeys.swift           Global hotkeys
    Sources/AutoPause.swift         Lock, sleep and call detection
    build/obj/BuildConfig.swift     Generated by build.sh: bundle ID and names (edit them in build.sh)
    scripts/make-icon.swift         Renders the app icon
    scripts/package.sh              Universal DMG, optional notarization, Homebrew cask

## Troubleshooting

- **"The owner of this video does not allow it..." (error 101 or 150).** The uploader has disabled embedding, so the video only plays on youtube.com. `inset browser` or the overlay's button opens it there at the current time.
- **Status briefly says "paused" right after a video starts.** YouTube is probably showing an ad inside the embed; it continues by itself.
- **Debug log.** `defaults write com.omanshuthapliyal.inset debugLog -bool YES`, restart Inset, and read `~/Library/Logs/Inset-debug.log`.

## License

MIT. Inset is not affiliated with YouTube or Google.
