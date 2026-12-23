<p align="center"><img src="docs/icon.png" width="128" alt=""></p>
<h1 align="center">Tissue Manager</h1>

A scrolling window manager for macOS. Your windows sit side by side on one long strip, and you swipe along it with three fingers. Swipe up or down to change workspace.

![Swiping along the strip, down to the next workspace and out to the overview](docs/gliding.gif)

Four fingers up opens the overview, where you can drag windows into a new order, stack them, or move them to another workspace. There's also a drop-down terminal.

Animations run at 120 Hz. They move pictures of your windows, so a slow app doesn't hold them up. The app is 6 MB, and it uses no measurable CPU while you're not touching the Mac.

![The Layout page in Settings](docs/settings.png)

## Install

You need macOS 26 or later on Apple silicon.

1. Download the disk image from [Releases](../../releases) and drag Tissue Manager to Applications.
2. Open it. Apple hasn't notarized the app, so macOS blocks it the first time. Go to System Settings, Privacy & Security, scroll down and click **Open Anyway**.
3. Allow the two permissions the tour asks for. Accessibility lets it move windows. Screen Recording lets it draw the animations, and the pictures never leave memory. No window moves until you press Continue.

It checks for updates once a day. An update only installs if it's signed with the same certificate as the version you have.

To quit, use the menu bar icon, or open the app again and quit from Settings. If you can't get to either, run `killall TissueManager` in Terminal.

macOS has three-finger swipes of its own. The tour tells you if they clash and opens the right settings page.

Quitting puts every window back on screen.

## Shortcuts

These are the defaults. You can change all of them in Settings.

| Keys | |
|---|---|
| ⌃⌥ ← → | Focus the window to the left or right |
| ⌃⌥ ↑ ↓ | Focus within a stack, then the next workspace |
| ⌃⌥ 1 to 9 | Go to a workspace |
| ⌃⌥ [ ] | Previous or next workspace |
| ⌃⌥⇧ 1 to 9 | Send the window to a workspace |
| ⌃⌥⇧ ↑ | Send the window one workspace up |
| ⌃⌥ R | Next width: 25, 50, 75 or 100% |
| ⌃⌥ C | Centre the window |
| ⌃⌥ T | Float the window, or put it back |
| ⌃⌥ O | Overview |
| ⌃⌥ ` | Terminal |

The terminal takes its colours and font from `~/.config/ghostty/config` if you have one.

## Performance

Measured in December 2026 on an M5 Pro MacBook Pro with 64 GB of memory and macOS 27.2.1. 100% CPU means one core.

| | CPU | Memory |
|---|---|---|
| Nobody touching the Mac | 0% | 19 to 30 MB |
| Everyday use | 2.6% | 30 MB |
| Switching workspace every second | 3.9% | 26 MB |
| Overview open | 0% | 38 MB |

Memory peaks at about 195 MB for a moment, because a swipe holds full-size pictures of the windows it moves.

A frame at 120 Hz has 8.3 ms. I timed 1,127 frames of swipes, resizes, drags and the overview on test windows. The median gap between frames was 8.3 ms, 8 frames came late, and the worst took 28 ms.

The idle and everyday rows are from version 1.1. The rest was measured on builds shortly before 1.0.

## Good to know

- Only the main display is managed. Windows on other displays are left alone until you drag them over.
- Stay on one macOS desktop and let Tissue Manager's workspaces do the rest. It steps aside for full-screen apps.
- A playing video pauses for the third of a second a swipe takes.
- Like most window managers it relies on private macOS calls, so a macOS update can break it.

## Build

You need Xcode 26 or later.

    ./build.sh             # build/Tissue Manager.app
    ./build.sh --install   # also copies it to /Applications
    ./build.sh --dmg       # also makes a disk image

macOS ties permissions to the app's signature. Put the name of a code signing certificate in a file called `.signing` and they last across builds. A self-signed one from Keychain Access will do.

`xcrun swift test` runs the tests. To try a build on a single app and leave every other window alone:

    TISSUE_ONLY=Finder "build/Tissue Manager.app/Contents/MacOS/TissueManager"

## Status bars

A status bar can show your workspaces by connecting to the Unix socket at `~/Library/Application Support/Tissue Manager/bar.sock`. It gets a line of JSON right away, and another whenever something changes:

    {"active":2,"workspaces":[{"number":1,"windows":0}],"apps":[{"bundle":"com.apple.Safari","window":1234,"focused":true}]}

It can send back `workspace 3` or `focus 1234`, each on its own line. When Tissue Manager starts it posts the distributed notification `org.anikodev.TissueManager.ready`, so a bar never has to poll.

## How it works

Moving other apps' windows 120 times a second means waiting for those apps. So while anything moves, `Stage` covers the screen with pictures of the windows and the GPU slides those, borders attached. The real windows are placed once, underneath. At rest the cover is gone and nothing runs.

`World` is the layout as plain data. `Manager` turns keys, fingers and app events into changes to it. `AppAX` talks to each app on a thread of its own.

## Thanks

The terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT). The scrolling layout is inspired by [niri](https://github.com/YaLTeR/niri). [yabai](https://github.com/koekeishiya/yabai) worked out how to focus a single window.

Tissue Manager is [MIT licensed](LICENSE).
