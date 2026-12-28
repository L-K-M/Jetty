# AGENTS.md

Guidance for AI coding agents working in the **Jetty** repository.

## How it works (and what it can't do)

macOS doesn't let *any* app truly replace or remove the Dock — it's a protected system
process that also runs Mission Control and window minimizing. So Jetty does what every
reliable third-party dock does: it **hides** Apple's Dock (auto-hide + a long reveal
delay) and runs its own **alongside** it, using only public APIs (no SIP changes, no
code injection). One click in **Settings → General → Restore System Dock** puts the
real Dock back. See [`PLAN.md`](PLAN.md) for the full feasibility analysis.

By default Jetty floats over content instead of reserving space, so maximized windows
aren't pushed aside. That is why it auto-hides and needs no Accessibility permission
to run. **Reserve space** (opt-in) changes that the only way macOS allows: Jetty keeps
the macOS Dock shown, on the same edge and at a matching size, under its own dock, so
macOS itself keeps windows clear of it.

## What Jetty Is

Jetty is a fast, native, **auto-hiding dock for macOS Tahoe (26)** that stands in for
the system Dock — with free-form positioning (any edge × leading/center/trailing ×
offset/inset, per display), deep visual control (native Liquid Glass + shareable
presets), and built-in extras (a family of live info tiles — clock, battery, weather,
world clock, Pomodoro, CPU/RAM, now-playing — folder-stack popovers, and a
Start-menu-style **Jetty Menu** / command bar with app search, calculator,
unit/currency conversion, and power commands). It is the third app in the L-K-M family alongside
**Zap** (app switcher) and **MacDring** (edge-tab launcher) and reuses their house
style. See `PLAN.md` for the full design and the feasibility analysis; `REVIEW.md`
for the current status and open backlog; `README.md` for the user view.
Jetty is macOS-only today; the Ubuntu/Linux port research and its work plan live in
`docs/linux-port.md` and `docs/linux-port-plan.md`.

## Naming

The app's public name is **Jetty Prime**. It was renamed from Jetty to set it apart
from Jetty Pro, an unrelated Mac dock app; the README says so up front. Use "Jetty
Prime" in everything users read: UI strings, menu items, window titles, permission
prompt texts, `CFBundleDisplayName`, the update alerts (`appName` in `AppDelegate`'s
`UpdateChecker`), release titles, and the user-facing docs (README, PRIVACY, SECURITY,
the third-party notices).

"Jetty" stays the short name everywhere else, on purpose: `Jetty.app` and its
`PRODUCT_NAME`, the bundle ID `ch.lkmc.Jetty`, the Swift module and scheme, the
`~/Library/Application Support/Jetty` folder, the `L-K-M/Jetty` repo, the release
asset names (`Jetty-<version>-macos-universal.*`), the `.jetty` theme format and log
prefixes. Renaming the bundle ID or the data folder would cut existing users off from
their settings and permission grants, so don't. The **Jetty Menu** keeps its name as a
feature.

## The one load-bearing design decision

By default Jetty does **not** reserve screen space, and it **never** moves other apps'
windows. It is **hidden by default** and floats its dock **over** content on reveal
(pointer at the edge, or a hotkey). There is no public API to shrink
`NSScreen.visibleFrame`, and the window-nudging workaround other docks use is fragile
and needs Accessibility, so the **core dock stays permission-free**. Don't introduce a
window-nudging dependency anywhere.

Reserved space is the one opt-in exception, and it goes through the macOS Dock. With
**Reserve space** on, Jetty shows the macOS Dock (auto-hide off, magnification off) on
the Jetty dock's edge with a matching tile size, and keeps the Jetty dock shown over an
opaque band that covers it. macOS then keeps windows out of that area as it does for its
own Dock. It needs no permission, works on one display at a time (the one the macOS
Dock is on) and only on the bottom, left or right edge, and every Dock default it
changes is restored (see Critical Constraints).

## Tech Stack

- **Language:** Swift (Swift 5 language mode — `SWIFT_VERSION = 5.0`).
- **UI:** SwiftUI for the dock, Jetty Menu, and Settings; AppKit for windowing
  (`NSPanel`, `NSStatusItem`, `NSVisualEffectView`, and `NSGlassEffectView` on macOS 26).
- **System APIs:** `NSWorkspace`/`NSRunningApplication` (apps — no permission),
  `CGDisplayCreateUUIDFromDisplayID` (stable display identity), global **mouse**
  monitor + Carbon `RegisterEventHotKey` (reveal triggers — no Accessibility),
  AppleEvents/`NSAppleScript` (Jetty Menu power commands), `SMAppService` (launch at
  login). The system Dock is hidden via the `com.apple.dock` `autohide`/
  `autohide-delay` defaults + `killall Dock` (reversible, no SIP).
- **Persistence:** a Codable `DockDocument` as JSON in
  `~/Library/Application Support/Jetty/dock.json`; app-wide settings in `UserDefaults`.
- **Min target:** macOS 13 (Liquid Glass gated `@available(macOS 26, *)` with an
  `NSVisualEffectView` fallback). **Build with Xcode 26** for Liquid Glass.
- **App type:** menu-bar agent (`LSUIElement = true`, `.accessory` policy, no Dock
  icon of its own unless the user turns on **Show Dock icon**), **non-sandboxed**,
  Developer ID + notarization (no App Store).

## Build & Run

The Xcode project uses **file-system-synchronized groups**, so new files under
`Jetty/` or `JettyTests/` are picked up automatically — no `project.pbxproj` edits.
(The one exception so far: the Objective-C MediaRemote bridge needed a
`SWIFT_OBJC_BRIDGING_HEADER` build setting on the app target; pure-Swift files need none.)

```bash
# Build
xcodebuild -project Jetty.xcodeproj -scheme Jetty -configuration Debug build

# Run unit tests (pure logic: layout, tile merge, magnification, clock, search, prefs)
xcodebuild -project Jetty.xcodeproj -scheme Jetty -destination 'platform=macOS' test
```

`scripts/build.sh` / `scripts/release.sh` are thin stubs over the shared
`lkm-build` / `lkm-release` engine (the `release-tool` repo). Prefer building/running
from Xcode during development so the panels, reveal, and Dock-hide behave in a real
GUI session.

## Module Layout

Mirrors `PLAN.md §11`:

- `Model/` — Codable model (`DockDocument`, `DockItem`, `DockAnchor`, `DockEdge`/
  `DockAlignment`, `AppearancePreset`), `Preferences` and the UI enums, and the pure
  `RunningAppsFilter` (exclude list and order for running-only tiles). The colour
  storage format (`RGBA8`, `#RRGGBB[AA]`) comes from LiveryCore and its
  `NSColor`/`Color` bridge from LiveryKit.
- `Store/` — `DockStore` (JSON load/save, atomic/debounced, `.bak`), `BookmarkResolver`
  (bookmarks are Darwin-only; it falls back to the stored absolute path elsewhere),
  and the pure `LayoutFile` (the items export/import format).
- `Screens/` — `DisplayRegistry` (UUID mapping), the pure `DockLayout` math, the
  pure `ReservedSpace` geometry (which display shows the macOS Dock, its strip, the
  dock's layout area), and `LayerShellPlacement` (that math expressed as Wayland
  layer-shell anchors/margins; unused on macOS, see `docs/linux-port-plan.md` §JP-03).
- `Apps/` — `RunningAppsModel` (NSWorkspace running apps) over the portable
  `RunningAppInfo` value type, `TrashLocations` (Finder's Trash on Darwin, the XDG
  trash elsewhere), `AppLauncher`, `ShortcutsCLI` (lists and runs shortcuts through
  `/usr/bin/shortcuts`, so Shortcuts tiles need no Automation permission), the pure
  `TrashDrop` (what a Trash drop trashes or ejects) with `VolumeEjector` (macOS), and
  `TrashMonitor` (DispatchSource watch so the Trash tile reflects empty/full live),
  and `GameModeMonitor` over the pure `GameModeHeuristic` (Hide during Game Mode).
- `SystemDock/` — `SystemDockController` (hide, or show for Reserve space, then
  re-assert and restore the real Dock; Foundation-only, so it's tested on Linux with
  scratch defaults) with the pure `SystemDockStep` (what to do with it on launch,
  display and settings changes), `ReservedSpaceBand` (the panel that covers the macOS Dock's
  strip), and the opt-in `SystemDockReader` (Handoff and Dock menu items from the
  Dock's Accessibility tree) with `HandoffItemsMonitor` and the pure
  `DockMenuImport`; the portable `HandoffItemInfo` lives in `Apps/`.
- `Dock/` — `DockController` (the brain), `DockPanelController` (per-display
  auto-hiding panel), the pure `DockTileMerge` (tile/slot merge) plus `DockModel`
  (the observable wrapper that adds cached icon resolution), the `DockTile`/
  `DockSlot` value types, `DockView`/`DockTileView`,
  `MagnificationCurve` (pure), `EdgeHoverMonitor`.
- `Widgets/` — the live info tiles: `ClockWidgetView` (+ pure `ClockFormatter`),
  `BatteryWidgetView`, `WeatherWidgetView` (+ `WeatherService`), `WorldClockWidgetView`,
  `PomodoroWidgetView` (+ `PomodoroTimer`), `SystemMonitorWidgetView` (+ `SystemStats`),
  `NowPlayingWidgetView` (+ `NowPlayingService`). Keep the formatters/parsers pure.
- `Stacks/` — the folder-stack popover: pure `FolderStack` (ordering/geometry/content)
  + `FolderStackController` (the floating panel).
- `Menu/` — the Jetty Menu / command bar (`JettyMenuController`/`View`/`Model`,
  `AppIndex`, `RecentAppsStore`, and the pure `AppSearch`, `ExpressionEvaluator`,
  `UnitConverter`, `CurrencyService`, `MenuCommand`, `PowerCommands`).
- `Settings/` — the SwiftUI settings panes (General/Appearance/Items/Displays/Widgets/
  Menu/Permissions/About) + window controller.
- `MediaRemote/` — the isolated Objective-C MediaRemote bridge (`MediaRemoteBridge`)
  behind `Jetty-Bridging-Header.h`, used only by the opt-in now-playing tile.
- `Windows/` — the opt-in window peek: `AppWindows` (CGWindowList listing + AX
  raise/minimize/restore, minimized-window listing, ScreenCaptureKit pictures),
  `WindowPeek` + `WindowPeekController` (the hover popover panel), and
  `MinimizedWindowsModel` (the opt-in minimized-window tiles: AX listing, an
  `AXObserver` per app, a 20 s re-read; the portable `MinimizedWindowInfo` in
  `Apps/` feeds `DockTileMerge`). The default window-name mode is permission-free;
  live thumbnails and minimized-window pictures need Screen Recording; raising,
  minimizing, restoring and listing minimized windows need Accessibility.
- `Intents/` — App Intents for the Shortcuts app (Hide/Show/Toggle Docks and
  Show/Hide/Toggle Dock Icon), run inside the app, so no Automation permission.
  Darwin-only, excluded from the Linux package.
- `Common/` — `ActivationPolicy`, `LRUImageCache`/`IconCache`, `TileAccent`
  (dominant-color glow) and `Poof`. The panel background (Liquid Glass with its
  fallback) and the retro decorations come from LiveryKit.

## Conventions

- Follow the Swift API Design Guidelines; one type per file; `// MARK:` sections.
- Avoid force-unwraps outside tests.
- Keep the logic backbone **pure** (no global state, no windowing) so it stays
  unit-testable: `DockLayout`, `MagnificationCurve`, `ClockFormatter`, `AppSearch`,
  `DockTileMerge.makeSlots`/`makeTiles` (its one impure need, the Trash-URL check,
  is an injected parameter), `PowerCommand` mapping, `ExpressionEvaluator`,
  `UnitConverter`, `CurrencyService` parsing, `MenuCommand.match`, `FolderStack`
  geometry/ordering, `SystemStats`/`WeatherService` formatting, `HotkeyBinding`,
  and `NowPlayingService.parse`.

## Dependencies

Four first-party SwiftPM packages, recorded in
`Jetty.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`:

- [`PictKit`](https://github.com/L-K-M/Pict) — the shared icon store and
  resolution ladder that Zap, Top Drawer and the Pict editor also use. Jetty
  **reads** it and writes nothing to it: all editing lives in Pict, which needs
  no permissions and can be sandboxed. Tracks the `main` branch, so a package
  resolve can pull new commits; the other three are version-pinned.
- [`LiveryKit`](https://github.com/L-K-M/Livery) — the shared panel theming:
  hex colour parsing, WCAG contrast, decoration styles and materials, and the
  background, decoration, CRT, boing-ball and angle-dial views. Pinned by tag
  (up to next minor).
- [`KeycapKit`](https://github.com/L-K-M/Keycap) — the shared global hotkeys:
  Carbon registration, the key-combo model and display strings, the shortcut
  recorder and the Accessibility-permission helper. Pinned by tag (up to next
  minor).
- [`UpdraftKit`](https://github.com/L-K-M/Updraft) — the shared GitHub-Releases
  update check: semantic-version parsing, the release client and downloader
  (`UpdraftCore`), and the `UpdateChecker` that schedules checks, remembers the
  user's choices and presents the alerts. Pinned by tag (up to next minor).

Icon precedence in `DockModel.icon(for:)`, top rung first:

1. the item's own `customIconPath` — existing behaviour, still wins
2. the shared store — an icon set in Pict, Zap or Top Drawer
3. the bundle's own un-masked artwork
4. `NSWorkspace.icon(forFile:)`

Rung 1 staying on top is what makes this invisible on upgrade, and it is also a
feature: two tiles pointing at one app are allowed to differ.

## Licensing

- This repository has no LICENSE yet; do not add license claims for the
  project's own code (README, `NSHumanReadableCopyright`, About pane).
- Before adding a dependency or a bundled asset (icons, fonts, images, data),
  confirm its license allows redistribution in Jetty.app.
- `Jetty/Resources/Third-Party-Notices.txt` is maintained by hand and ships in
  `Contents/Resources`. Give every SwiftPM pin and bundled third-party asset an
  entry with its verbatim license text and a `Source:` line, and keep it in step
  with `ICON-CREDITS.md`. CI fails when a `Package.resolved` pin has no
  `Source:` line there, and CI and the release fail when the file is missing
  from the built app.
- Open-Meteo's CC BY 4.0 terms ask for a linked credit next to the weather
  data: keep `WeatherService.attribution` in the tile's tooltip and context
  menu, the Weather settings and the About pane.

## Critical Constraints

- **No scary permissions for the core dock.** Apps/launch/icons use `NSWorkspace`;
  reveal uses a global **mouse** monitor (allowed) + Carbon hotkeys. **Never** add a
  *global key* monitor or a `CGEventTap` to the core path — that needs Accessibility
  and breaks the no-permission promise. Opt-in features may ask for their own
  permission: window peek and minimized windows (Accessibility, plus Screen Recording
  for thumbnails), and reading the macOS Dock for Handoff and Dock menu items
  (Accessibility). Each does nothing until it is switched on and falls back quietly
  while its permission is missing.
- **Dock/menu panels must stay non-activating** (`NSPanel` with `.nonactivatingPanel`).
  Clicking a tile must never steal focus from the user's frontmost app. (The Jetty
  Menu is the one exception — it briefly activates to focus its search field and
  hands activation back on close.)
- **Never move other apps' windows**, and reserve screen space only through the macOS
  Dock, as an opt-in. Otherwise Jetty floats over content and auto-hides. (See "the
  one load-bearing design decision" above.)
- **Never kill/inject the system Dock as a strategy.** Hide it with the `autohide` +
  long `autohide-delay` defaults trick; `killall Dock` only once to apply; always
  offer **Restore System Dock**; re-assert on launch/wake (Tahoe glitches auto-hide).
  Reserve space changes `autohide`, `orientation`, `tilesize` and `magnification` the
  same way: capture the user's values first, and restore every one of them on Restore
  System Dock, on quit, and when the option is turned off.
- **Reading the macOS Dock** (Handoff items, Dock menu items) goes through
  Accessibility on the Dock process, whose element structure Apple doesn't document.
  Keep it in `SystemDock/SystemDockReader.swift`, opt-in and fail-closed: when an
  element or attribute isn't there, show nothing rather than guess.
- **Game Mode has no public API.** Jetty infers it from public data (the frontmost
  app's App Store category is a game and one of its windows covers a whole display)
  and says so where the option is offered.
- **Stable restore:** persist a dock's placement as a display **UUID** + edge +
  alignment + offset/inset — never raw pixels. All placement goes through
  `DockLayout` against `NSScreen.visibleFrame`.
- **Show on every Space / over fullscreen:** keep `collectionBehavior` =
  `[.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]` on the panels.
- **Liquid Glass is macOS 26 only.** Gate it `@available(macOS 26, *)` and fall back
  to `NSVisualEffectView`; honor Reduce Transparency.
- **Keep `LSUIElement = true`**; **Settings** temporarily goes `.regular` and reverts
  to `.accessory` on close (shared `ActivationPolicy` guard). The opt-in **Show Dock
  icon** switches to `.regular` at launch and keeps it; while it is on, closing
  Settings must not revert to `.accessory`. The **Jetty Menu** does
  *not* switch activation policy — it uses a key, non-activating panel and briefly
  activates the app to focus its search field, handing activation back on close (no
  Dock-icon flash). Don't "fix" the menu to toggle `.regular`.

## Testing Notes

- Unit-test the pure logic: `DockLayout` geometry, `DockTileMerge.makeSlots`/`makeTiles`,
  `MagnificationCurve`, `ClockFormatter`, `AppSearch`, `PowerCommand` mapping,
  `ExpressionEvaluator`, `UnitConverter`, `CurrencyService`, `MenuCommand`,
  `FolderStack`, `SystemStats`/`WeatherService`, `NowPlayingService.parse`,
  `HotkeyBinding`, the click slots and `AppClickAction` plans, `ShortcutsCLI`
  parsing, `TrashDrop` plans, `SpringLoading` settings, `RunningAppsFilter`,
  minimized-window and Handoff placement in `DockTileMerge`, `DockMenuImport`,
  `LayoutFile` home-folder moves, `GameModeHeuristic`, `ReservedSpace` geometry,
  `SystemDockController` capture and restore (scratch defaults, counted restarts),
  the `SystemDockStep` decision,
  Codable +
  forward-compat, `Preferences` clamping and the
  `AppearancePreset` round-trip. The shared packages test their own code.
- `AppDelegate.applicationDidFinishLaunching` is guarded by `isRunningTests`, so the
  test host doesn't spin up panels or hide the Dock.
- Window placement, multi-monitor, reveal/auto-hide, Dock-hide, Liquid Glass,
  drag-and-drop, and the power commands need a **real GUI session** and are verified
  manually.

## Do / Don't

- **Do** update `PLAN.md` when the design changes, keep `REVIEW.md`'s status/backlog
  current, and keep `README.md` in sync.
- **Do** assume Developer ID + notarization (not the App Store) — the sandbox can't
  grant the Accessibility access the later window features need.
- **Don't** add heavy dependencies; prefer system frameworks.
- **Don't** persist absolute window frames, move other apps' windows, reserve screen
  space other than through the macOS Dock, or let a dock/menu panel activate the app
  (except the Jetty Menu's deliberate focus hand-off).
- **Don't** reach for private APIs in the core. The one private-API use that has
  shipped — the **MediaRemote** bridge behind the **opt-in** now-playing tile — is
  isolated under `MediaRemote/`, `dlopen`-based, and **fails closed** (returns nil →
  plain music glyph) when unavailable; keep any future private-API use the same way
  (isolated, opt-in, fail-closed). `_AXUIElementGetWindow` has shipped the same way
  (resolved with `dlsym` in `Windows/AppWindows.swift`, used by window peek and
  minimized windows). `AXStatusLabel` and any other undocumented attribute of the
  macOS Dock stay inside `SystemDockReader`.

## Mac checks on GitHub

GitHub has few Mac machines, so its Mac jobs run only for releases and when
started by hand: `gh workflow run ci.yml --ref <branch>`. On pull requests
they are skipped. After changing code that only a Mac can build, run the build
and the tests on a Mac before merging, or start the job by hand and wait for
it.

<!-- shared-rules:start -->

## Working practices

- Follow explicit task instructions over the default workflow below.
- Writing the code is not finishing the task. A task is finished when
  its changes are merged to main through a PR that passed CI and review,
  or when the user explicitly accepts a different end state.
- Start every task on current code. Fetch first, then cut the task
  branch from origin/main — never from a stale local branch or an old
  checkout. To continue existing work, rebase or merge the latest
  origin/main into it before editing. Never overwrite existing work to
  update.
- Resolve ambiguity before making consequential changes. State low-risk
  assumptions; ask when scope, safety, or expected behavior is unclear.
- Keep changes focused. Do not modify unrelated code, formatting, or comments.
- Prefer surgical edits over whole-file rewrites when the result is equivalent.
- Stage only intended files. Inspect the diff before committing.

## Communication

- Be concise, factual, and direct. Preserve necessary context and uncertainty.
- Avoid praise, motivational filler, emojis, and em dashes in new prose.
- Address the reader directly in user-facing copy.
- Report what was verified and what remains unverified. Never imply that an
  unavailable check passed.

## Code design

- Prefer early returns and shallow nesting. Separate logical blocks with
  blank lines.
- Use descriptive constants or enums for meaningful or repeated values.
  Use existing standard definitions for protocol/specification constants.
  Keep obvious, one-off values inline.
- Use enums for behavioral modes that would otherwise require ambiguous
  boolean arguments.
- Default members to private. Widen visibility only for required consumers,
  and review the change as an API design decision.
- Follow the repository's declared dependency boundaries. UI and controllers
  must use application services rather than directly accessing databases,
  subprocesses, sockets, or other low-level mechanisms.
- Encapsulate low-level mechanics behind domain-oriented interfaces.
- Reuse genuinely shared logic. Avoid speculative abstractions and layers
  that only forward calls.
- Prefer pure functions for business rules and immutable data where practical.
  Isolate side effects; document non-obvious state ownership or synchronization.
- Explain non-obvious intent, constraints, and tradeoffs in comments.
  Do not narrate obvious code. Add examples or diagrams when they clarify it.

## Validation and errors

- Validate untrusted input at entry points. Where practical, represent valid
  states in types and enforce persistent invariants in database schemas.
- Represent absence and failure explicitly.
- Use assertions for internal programming invariants, not external-input
  validation or required runtime error handling.
- Prefer explicit, actionable errors over silent failure or undocumented
  fallback. Document intentional recovery behavior.
- Never report a skipped or failed operation as successful.

## Bug fixes

1. Identify the root cause and define an observable success criterion.
2. Add a regression test and observe the relevant failure before fixing it.
3. Implement the fix and observe the test passing.
4. Check surrounding behavior for regressions and architectural consistency.

If an automated regression test is impractical, document the reproduction
and verification procedure. State any inability to reproduce the failure.

## Verification

- Run relevant tests and lint after changes.
- Choose coverage by affected behavior and risk, not patch size.
- Use integration or end-to-end tests for critical workflows and boundaries;
  test isolated business rules at the lowest effective level.
- Run broader suites for cross-cutting or high-risk changes, and the full
  required release checks before releasing.
- Validate the requested command, options, platform, and configuration.
  Unrelated green CI is not proof that the reported problem is fixed.
- Recheck after the final edit. Distinguish local checks from CI results.

## Commit messages

- Use a capitalized, imperative subject without a final period.
- Target 50 characters; never exceed 72.
- Separate the subject and body with one blank line.
- Wrap body text at 72 characters.
- Explain what changed and why. Leave implementation mechanics to the code.

## Implementation and review

Unless explicitly instructed otherwise:

1. Work on a focused branch cut from the latest origin/main and open a PR
   against main before reporting the task as done.
2. Inspect CI results and completed review feedback for the latest commit.
   A successful reviewer job does not mean the review found no problems.
3. Address important findings or explain why they do not apply. Handle minor
   findings according to the stopping rules below.
4. Evaluate each fix in the surrounding project, add regression coverage,
   and rerun affected checks before pushing.
5. Repeat until a stopping criterion is met.
6. Merge without asking again once the stopping criterion is met, required
   checks pass on the latest commit, and no unresolved blockers or required
   human review requests remain.

### Reviewer context limits

The automated PR reviewer does not see the user's original prompt or
conversation. It may suggest changes that go against or beyond what the
user asked for. Do not implement such suggestions. Note each conflict and
report it to the user at the end of the thread.

### Automated review stopping rules

Judge findings by verified impact, not the reviewer's severity label.
Important findings concern correctness, security, data loss, broken builds,
or materially degraded behavior/performance.

Track completed review rounds and consecutive rounds without important
findings. Reruns of the same revision and integration failures do not count.

- No applicable actionable feedback: finish immediately.
- First minor-only round: optionally fix worthwhile, low-risk findings.
  Do not manufacture another push merely to obtain another review.
- Two consecutive rounds without important findings: stop responding to
  automated nitpicks, even if actionable minor suggestions remain.
  Defer worthwhile leftovers rather than continuing the cycle.
- A confirmed important finding resets the minor-only streak. Address it
  and verify the fix before continuing.

After ten completed rounds, enter stabilization:

- Stop optional cleanup, refactoring, and nitpick fixes.
- One completed review without confirmed important findings is sufficient
  to finish, even if minor suggestions remain.
- Continue only for confirmed important defects. If resolving them stalls,
  report the blockers rather than continuing indefinitely.

These limits end optional automated-feedback work. They do not waive
confirmed blockers, unresolved human review requests, or required checks.

### Reviewer integration failures

After two consecutive reviewer-integration failures, stop and report the
review gap. Do not treat failures as approval. An explicit user instruction
may waive review; report that waiver rather than claiming review passed.

## Ending a task

- A task ends with its changes merged to main — not with code written,
  and not with a PR merely opened. An open PR is work in progress:
  monitor CI on the latest commit, address review findings per the
  stopping rules, and merge once the criteria are met.
- Never finish with uncommitted changes or unpushed commits in the
  worktree. Commit, push, and open or update the PR first.
- If a step is impossible (missing push access, CI failure, reviewer
  outage), report the exact blocker instead. Never present unreviewed or
  unmerged work as finished.
- Before finishing, confirm: the requested behavior is implemented
  without unrelated changes; relevant checks pass on the latest code;
  important review findings are addressed or rejected with reasons;
  deferred suggestions, remaining risks, and validation gaps are
  disclosed.
- The final response states where the work stands: branch, PR, CI
  status, review rounds completed, and whether it is merged.

<!-- shared-rules:end -->

