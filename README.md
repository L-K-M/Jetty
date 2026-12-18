# Jetty Prime

> [!IMPORTANT]
> LLM disclosure: This codebase was written with substantial help from large language models: AI coding agents working from the [`AGENTS.md`](AGENTS.md) brief in this repo.

> [!IMPORTANT]
> This is not [Jetty Pro](https://hypercritical.co/jetty-pro/).

A more feature-rich Dock for macOS.

**Latest release:** v<!-- version -->2.0.0<!-- /version --> · [Download](https://github.com/L-K-M/Jetty/releases/latest)

![screenshot.png](screenshot.png)

If you like this, also look at **[Zap](https://github.com/L-K-M/Zap)**
(a ⌘-Tab switcher) and **[Top Drawer](https://github.com/L-K-M/TopDrawer)** (an edge-tab
launcher). Set an app's icon once in **[Pict](https://github.com/L-K-M/Pict)** and Jetty Prime,
Zap, and Top Drawer all draw it.

## Features

- **Position it anywhere.** Any **edge** (bottom / top / left / right) × any
  **alignment** (leading / center / trailing) × a fine offset and an edge inset, **per
  display**.
- **Live info tiles** — date/time, weather, and more.
- **Click actions.** Choose what a click, ⌥-click, ⇧-click, ⌘-click or ⌥⌘-click
  does to an app (show all windows, reopen as the macOS Dock does, hide, hide the
  other apps, show in Finder, quit, and more) and what clicks do to a folder.
- **Make it yours** — rename a pinned item or give it a custom icon (and with
  **[Pict](https://github.com/L-K-M/Pict)** installed, change an *app's* icon
  everywhere — the same icon then shows in [Zap](https://github.com/L-K-M/Zap) and
  [Top Drawer](https://github.com/L-K-M/TopDrawer) too), optional retro
  flourishes (corner decorations + CRT scanlines), and **customizable global
  shortcuts** (General ▸ Shortcuts).
- **The Jetty Menu** — a launcher and **command bar**: instant
  app search (type to filter, ↑/↓, ⏎) and recents, an inline **calculator**,
  **unit & currency conversion** (`10 km in miles`, `100 usd to eur`), and **power commands** (Sleep,
  Lock Screen, Log Out, Restart, Shut Down, Empty Trash).
- **Shortcuts, spacers and dividers.** Pin a shortcut from the Shortcuts app and click
  it to run it, with no Automation permission. Space tiles out with full or half-size
  spacers, and hide divider lines if you only want the gap.
- **Trash tile** — click to open, drop files to delete, drop a disk to eject it. Add
  more than one if you like.
- **Spring-loaded folders.** Hold a dragged file over a folder tile and the folder opens
  in Finder, following your spring-loading setting.
- **Or reserves its space.** Turn on Reserve space and windows stay clear of the dock,
  as they do of the macOS Dock (bottom, left or right edge of your main display).
- **Stays out of the way.** Hold Shift at the screen edge to keep the dock hidden, or
  choose Hide All Docks in the menu bar to keep it hidden until you want it back.
  Shortcuts actions can hide, show and toggle the docks, and the dock can stay hidden
  while you play a game full screen (Game Mode).
- **Minimized windows** (opt-in) get their own tiles, with a picture of each window,
  as in the macOS Dock.
- **Handoff and Dock menus** (opt-in). Continue what you were doing on your iPhone,
  iPad or another Mac from a tile in the dock, and find an app's own Dock menu items
  (Safari's New Window, Music's playback controls) in its tile's menu.
- **Running apps your way.** Sort the running apps you haven't pinned by the order you
  opened them or by name, and leave out the ones you never want to see.
- **A Dock icon if you want one.** Jetty Prime runs from the menu bar; turn on its
  Dock icon to find it in ⌘-Tab and among your running apps (General ▸ App).
- **Take your dock with you.** Export the dock's items to a file and import them on
  another Mac or user account (Settings ▸ Items ▸ Layout).
- **Multi-monitor** aware.

### Getting the real Dock back

The clean way is **Settings → General → Restore System Dock** (or the menu-bar item's
**Restore System Dock**), which Jetty Prime also does automatically when you quit it normally.
If Jetty Prime was force-quit, crashed, or was deleted *while* it had the Dock hidden, the
system Dock can stay hidden because its reveal delay is still set very high. Restore it
by hand with one line in Terminal:

```bash
defaults delete com.apple.dock autohide-delay; defaults delete com.apple.dock autohide-time-modifier; killall Dock
```

(Re-launching Jetty Prime and using **Restore System Dock** does the same thing.) If
**Reserve space** was on, the macOS Dock instead stays shown at Jetty Prime's edge and
size; re-launching Jetty Prime and using Restore puts back your own position and size,
or set them again in System Settings ▸ Desktop & Dock.

## Build & Run

Requires **Xcode 26** (for Liquid Glass) and **macOS 13+** (Liquid Glass renders on
macOS 26; older systems get a blurred fallback).

```bash
# Build
xcodebuild -project Jetty.xcodeproj -scheme Jetty -configuration Debug build

# Release build
xcodebuild -project Jetty.xcodeproj -scheme Jetty -configuration Release build

# Run unit tests
xcodebuild -project Jetty.xcodeproj -scheme Jetty -destination 'platform=macOS' test
```

`scripts/build.sh` does a convenient incremental Release build via the shared
`lkm-build` engine (`scripts/build.sh --clean` for a clean rebuild).

## Usage

1. Launch Jetty Prime — it appears as a dock glyph in the menu bar and hides the system
   Dock (on by default; turn it off any time in **Settings → General → Hide the
   macOS Dock**, or with **Restore System Dock**).
2. Push the pointer to the bottom of the screen to reveal the dock, or open
   **Jetty Prime Settings…** from the menu-bar item to choose an edge, alignment, and look.
3. Open the **Jetty Menu** from its dock tile, the menu-bar item, or ⌃⌥⌘Space (the
   shortcuts are customizable in General ▸ Shortcuts) to search apps, convert units and
   currencies, do quick math, and run power commands.

## Permissions

The **core dock needs none.** The Jetty Menu's power commands and the Dark Mode quick
toggle ask for **Automation** the first time (to tell System Events to sleep / restart /
toggle appearance). The optional **now-playing** tile (which you add yourself; it is not
in the default dock) reads the system's current track via Apple's private MediaRemote
framework — it stays local, is never transmitted, and fails closed (shows a plain music
glyph) if the framework is unavailable. **Hover window previews** (opt-in) show an app's
windows when you hover its tile: the default **Window names** mode needs nothing;
**Live thumbnails** ask for **Screen Recording**, and click-to-raise / minimize a
specific window asks for **Accessibility**. **Minimized windows** (opt-in) need
Accessibility to find the windows, and Screen Recording for their pictures. **Handoff
items** and apps' **Dock menu items** (opt-in) need Accessibility too, because Jetty Prime
reads them from the macOS Dock. Accessibility also enables best-effort Not
Responding badges; Force Quit itself needs no permission. Jetty Prime works fully without either.

## Distribution

Developer ID-signed + notarized, non-sandboxed (no Mac App Store — the sandbox can't
grant the access the window features need). CI publishes an **unsigned** build for each
tag; Gatekeeper will warn on first launch (`xattr -dr com.apple.quarantine /Applications/Jetty.app`).

## License

Jetty.app bundles the [PictKit](https://github.com/L-K-M/Pict),
[LiveryKit](https://github.com/L-K-M/Livery),
[UpdraftKit](https://github.com/L-K-M/Updraft) and
[KeycapKit](https://github.com/L-K-M/Keycap) libraries (Unlicense) and trash
icon artwork from other projects: the Haiku icons (Open Tracker License), the
Tango icons (public domain) and the KARSIORI Pixel pack (CC0). These keep their
own licenses. Their notices ship in
`Jetty.app/Contents/Resources` as `Third-Party-Notices.txt`, which
**Settings → About → Third-Party Notices** opens.
[`ICON-CREDITS.md`](ICON-CREDITS.md) records where each trash style comes from.
The weather tile shows data from [Open-Meteo.com](https://open-meteo.com/),
licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
