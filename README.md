<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="FreePad icon">
</p>

<h1 align="center">FreePad</h1>

<p align="center">
  <b>The Launchpad that macOS 26 took away — rebuilt natively with SwiftUI and Liquid Glass.</b>
</p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/badge/download-DMG-2f6bff?style=flat-square" alt="Download DMG"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-000000?style=flat-square&logo=apple" alt="macOS 26+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT License">
</p>

<p align="center">
  <img src="docs/screenshots/desktop.png" alt="FreePad app grid on the desktop, with the Dock" width="900">
</p>

## Why

macOS 26 Tahoe replaced Launchpad with the *Apps* view in Spotlight. FreePad brings back the full-screen,
paged app grid you can arrange by hand — folders, drag and drop, pinch to open — with the new Liquid Glass look
and 120 Hz animations.

## Features

- **Paged grid** with configurable rows and columns, inertial scrolling with rubber-banding,
  ←/→, ⌘←/⌘→ and clickable page dots.
- **Instant search** — just start typing. Arrow keys move the selection, ↩ opens, ⎋ clears or closes.
- **Drag to reorder**, flip pages by holding an icon at the edge, and **drop an app onto another to create a folder**,
  auto-named from the apps' category.
- **Folders** that morph open from their icon, can be renamed and reordered, have their own pages,
  and let you drag apps back out.
- **Edit mode** (hold ⌥ or long-press): App Store and third-party apps show a ✕ to move them to the Trash,
  optionally with their `~/Library` data.
- **Drag apps to the Dock**, or add/remove them from the context menu.
- **Always in sync** — newly installed or deleted apps appear and disappear automatically.
- **Liquid Glass** search field, page dots, folders and buttons. Choose regular or clear glass and a tint.
- **Live blurred backdrop** of what's behind, or a blurred wallpaper (including dynamic `.heic` wallpapers).
- Respects *Reduce Motion* and *Reduce Transparency*. Available in English and Spanish.

<p align="center">
  <img src="docs/screenshots/folder.png" alt="Folder open" width="440">
  &nbsp;
  <img src="docs/screenshots/search.png" alt="Search" width="440">
</p>

## Opening FreePad

| Trigger | How |
| --- | --- |
| **Dock icon** | Click to open or close, like the original. |
| **Global hotkey** | ⌥⌘L by default — change it in Settings (⌘,). |
| **Trackpad pinch** | Pinch in with 4–5 fingers to open, spread to close. |
| **Esc** | Closes FreePad (or a folder / edit mode first). |

### No clash with the system *Apps* gesture

macOS 26 opens *Apps* with the same 4–5 finger pinch. On first launch FreePad offers to turn the system gesture
off, so only FreePad opens. It saves your previous trackpad settings and gives them back if you choose
**Restore** in Settings or turn off FreePad's own pinch. No extra permission is needed.

## Installation

1. Download **`FreePad-x.y.z.dmg`** from the [latest release](../../releases/latest).
2. Open it and drag **FreePad** into **Applications**.
3. FreePad is not notarized, so the first launch is blocked by Gatekeeper.
   Open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**.
   Alternatively, from Terminal:
   ```sh
   xattr -dr com.apple.quarantine /Applications/FreePad.app
   ```
4. Optional: drag FreePad to your Dock and enable **Open at Login** in Settings.

### Permissions

| Permission | Why | Required? |
| --- | --- | --- |
| **Accessibility** | *Show the Dock when FreePad opens*: reveal the Dock while FreePad is open (when the Dock auto-hides), and restore other apps' window frames afterwards. | Only for *Show the Dock* |

Without it, everything else works and the Dock is left alone.

## Building from source

Requirements: macOS 26+, **Xcode 26** or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
sudo xcode-select -s /Applications/Xcode.app
sudo xcodebuild -runFirstLaunch   # once per Xcode install, or open Xcode once

make run       # generate the project, build Release and launch
make test      # unit tests (layout engine, pinch recognizer)
make install   # copy to /Applications (needed for "Open at Login")
make dmg       # build dist/FreePad-<version>.dmg
```

Open in Xcode with `make project && open FreePad.xcodeproj`.

`make build` signs with the first *Apple Development* certificate in your keychain if there is one
(so the Accessibility grant survives rebuilds) and falls back to ad-hoc signing. `make dmg` always does a clean ad-hoc-signed build with FreePad's own icon.

Prefer the system *Apps* icon on your own Mac? `make install ICON=apps` copies it from
`/System/Applications/Apps.app` at build time. It is Apple's artwork, so it is never committed or shipped in the DMG
(`make-dmg.sh` refuses such a build).

## How it works

- A single non-activating `NSPanel` is created at launch and reused, so opening is instant.
- Icons are pre-rendered off the main thread to 256 px `CGImage`s and cached on disk per appearance
  (light / dark / tinted icons of macOS 26 are kept apart).
- The pager is driven by its own spring on a `CADisplayLink`, interpolating trackpad scroll events between frames,
  so paging, dragging and folder animations run at the display's refresh rate (120 Hz on ProMotion).
- The app icon is an [Icon Composer](https://developer.apple.com/icon-composer/) `.icon`, so the Dock renders it
  with Liquid Glass in light, dark and tinted modes.

### Data

| What | Where |
| --- | --- |
| Layout | `~/Library/Application Support/FreePad/layout.json` |
| Icon cache | `~/Library/Caches/io.github.litusuwu.FreePad/icons` |
| Settings | `io.github.litusuwu.FreePad` user defaults |

### Not App Store material

FreePad is not sandboxed: the 4–5 finger pinch uses the private `MultitouchSupport` framework
(if it ever breaks, only the pinch is disabled), Dock integration uses private `CoreDock` calls,
and moving apps to the Trash needs access outside a sandbox.

## Project layout

```
Sources/App        launch, model, overlay controller, debug hooks
Sources/Catalog    app scanning and icon cache
Sources/Layout     pages and folders, persistence
Sources/UI         SwiftUI views, pager, grid metrics
Sources/Edit       drag and drop, folders, removal
Sources/Input      global hotkey (Carbon) and pinch (MultitouchSupport)
Sources/Window     overlay panel, menu-bar cover, Dock visibility, backdrop
Sources/Settings   settings model and window
Sources/Resources  app icon (.icon) and localizations (.xcstrings)
Tests              unit tests
scripts            DMG packaging
```

## License

[MIT](LICENSE). FreePad is an independent project and is not affiliated with or endorsed by Apple Inc.
Launchpad, macOS and Liquid Glass are trademarks of Apple Inc.
