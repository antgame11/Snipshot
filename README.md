<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Snipshot icon">
</p>

<h1 align="center">Snipshot</h1>

<p align="center">Screenshots, screen recording and sharing for macOS, based on ShareX.</p>

Snipshot is based on [ShareX](https://github.com/ShareX/ShareX) 22.5.0. It isn't a port of ShareX,
since a macOS port already exists: it is a macOS-centric clone, written natively in Swift. Its
commands and settings follow ShareX's source, and its look is the Mac's, with system windows,
toolbars, menus, forms and symbols, and Liquid Glass on macOS 26 and later.

Snipshot is unofficial. The ShareX team did not make it and does not endorse or support it.

## Features

- **Capture:** full screen, window, monitor, region, transparent region, last region, a preset region
  or window, with an optional cursor and delay.
- **Region capture:** window picking, magnifier and pixel information; rectangle, ellipse and freehand
  regions; quick capture or resizing before taking; several regions at once.
- **Drawing while capturing:** ShareX's nineteen tools and their settings, rotating shapes, undo and
  redo, copy and paste, and a toolbar you can rearrange, resize or make compact.
- **Screen recording:** to video or GIF using macOS's own capture and encoders, with system sound and
  microphone.
- **After capture and upload:** save, copy, run actions, upload, shorten and share, with ShareX's
  destinations, custom uploaders (`.sxcu`) and watch folders.
- **Library:** thumbnails or a list in the main window, History, Image history and Stats.
- **A Mac app:** menu bar menu, global hotkeys, a glass notification after each capture, light and
  dark appearance. Closing the windows leaves it in the menu bar, out of the Dock.

Most upload destinations need your own account or API keys; none are included. Uploading is tested
against stand-in servers, not the live services.

## Requirements

- macOS 14 or later. Liquid Glass appears on macOS 26 and later.
- To build: Xcode or Apple's Command Line Tools with the macOS 26 SDK or newer.

Developed and tested on macOS 27 on Apple silicon.

## Build and install

```bash
./scripts/build-app.sh
```

```bash
cp -R dist/Snipshot.app /Applications/
```

The build is for the processor of the Mac it runs on and is signed ad hoc, not notarized. A copy
built on another Mac is stopped by Gatekeeper until it is allowed in System Settings.

### Permissions

The first capture asks for **Screen & System Audio Recording**. Turn Snipshot on in System Settings,
then quit and reopen it. Recording your voice also asks for **Microphone**. Because the app is signed
ad hoc, macOS may ask again after a rebuild.

## Default hotkeys

| Hotkey      | Action                             |
| ----------- | ---------------------------------- |
| ⌃⌥4 or ⌃F13 | Capture region                     |
| ⌃⌥3 or F13  | Capture entire screen              |
| ⌃⌥5 or ⌥F13 | Capture active window              |
| ⌃⌥6         | Start or stop screen recording     |
| ⌃⌥7         | Start or stop GIF recording        |

While choosing a region: Space takes everything, `` ` `` the current monitor, Return confirms, Delete
removes a region, Esc cancels, the arrows nudge the pointer, Shift keeps a square, Control or ⌘ moves
the selection while it is drawn, and the wheel zooms the magnifier.

## Differences from ShareX

- Not included: the standalone image, photo and pixel editors, scrolling capture, the Tools menu and
  its tools, and translations.
- Screenshots go to `~/Pictures/Snipshot/Screenshots`.
- Ctrl shortcuts are ⌘ shortcuts (Control also works while drawing). In toolbar shortcuts Ctrl is
  Control, Alt is Option and Meta is ⌘.
- Window capture takes the window by itself, with transparent corners, even when it is covered.
- Deleting a file moves it to the Trash.
- The sidebar and menu bar menu are shorter than ShareX's.

## Development

| Path                      | What is there                                                          |
| ------------------------- | ---------------------------------------------------------------------- |
| `Sources/SnipshotCore`    | Logic without a user interface: capture geometry, drawing, uploading, recording, settings |
| `Sources/Snipshot`        | The app: AppKit, with SwiftUI settings forms                           |
| `Tests/SnipshotCoreTests` | Tests of the core                                                      |
| `Resources`               | Icons, sounds and the compiled accent color                            |
| `scripts`                 | Building, testing, and drawing the app icon and accent color           |

Run the tests:

```bash
./scripts/test.sh
```

Check the interface. This draws it to PNG files with sample data and checks its controls, without
touching your files, settings or clipboard. It briefly needs a logged in desktop, and the build
workflow does not run it.

```bash
swift run Snipshot --snapshot snapshots
```

After changing `scripts/make-icon.swift`, run `swift scripts/make-icon.swift`. After changing
`Accent/Assets.xcassets`, run `./scripts/make-accent.sh`, which needs Xcode.

SwiftUI's `@State` needs a compiler plug-in that the Command Line Tools leave out, so views use
`@StateObject` instead.

## License

[GNU General Public License v3](LICENSE.txt). See [NOTICE.md](NOTICE.md) for what comes from ShareX.
