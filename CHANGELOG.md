# Changelog

## Unreleased

- Jetty Menu app search now finds names such as Straße when you type part
  of the name using ss, including in multi-word searches.

- Renamed to Jetty Prime to set it apart from Jetty Pro, an unrelated app. The
  app file is still Jetty.app, so your dock layout and settings carry over and
  updates arrive as before.
- Choose what clicks do in Settings ▸ General. Apps have their own action for
  click, ⌥-click, ⇧-click, ⌘-click and ⌥⌘-click: show all windows or only the
  front one, reopen (an app with no open windows opens one, as in the macOS
  Dock), hide, hide the previous app or all other apps, show in Finder, or quit.
  Folders have click, ⇧-click and ⌘-click: open in Finder, show in Finder, show
  contents, or do nothing. Plain and ⌘ clicks work as before. New: ⌥-click
  hides the app you were in and ⌥⌘-click hides all other apps, as in the macOS
  Dock, and ⇧-click on a folder shows its contents.
- An app's tile bounces while the app opens, as in the macOS Dock, and hidden
  apps can dim. Turn either off or on in Settings ▸ Appearance ▸ Indicators &
  labels. With Reduce Motion on, the tile pulses instead of bouncing.
- Turning Show name on hover on or off now resizes the dock right away, so the
  label is no longer clipped until something else changes.
- New items in Settings ▸ Items ▸ Add: spacers (one tile long, or half a tile)
  and shortcuts from the Shortcuts app. Clicking a shortcut tile runs it and
  ⌘-click opens it in Shortcuts. Shortcuts run through Apple's `shortcuts`
  command-line tool, so Jetty Prime asks for no Automation permission. A
  shortcut tile bounces while it runs, and an error from the shortcut shows in
  an alert. Turn off Show divider lines in Settings ▸ Appearance to keep a
  divider's gap without its line. Right-click a divider or spacer to remove it.
  If you go back to an older version, a dock with shortcuts or spacers opens
  read-only there, so those items aren't lost.
- Drop a disk, USB stick, disk image or network share on the Trash tile to
  eject it, as in the macOS Dock. If it can't be ejected, for example because
  an app is using it, an alert says why.
- Spring-loaded folders: hold a dragged file over a folder tile and the folder
  opens in Finder, so you can drop the file inside. This follows the
  spring-loading setting in System Settings ▸ Accessibility ▸ Pointer Control.
- Never show the Trash as full, in Settings ▸ Appearance ▸ Trash, keeps the
  empty can whatever is in the Trash.
- Hold Shift while moving the pointer to the edge to keep the dock hidden, for
  example while selecting text near the edge. Turn this off in Settings ▸
  General.
- Minimized windows can show in the dock (Settings ▸ Permissions ▸ Minimized
  windows), each as a tile before the Trash, as in the macOS Dock. Click one to
  restore it, ⌥-click to restore all of that app's windows and ⌥⌘-click to
  restore every one. It needs Accessibility; with Screen Recording too, the
  tile shows a picture of the window. Jetty Prime doesn't intercept ⌘M, so
  macOS still animates minimizing toward its hidden Dock.
- Handoff items can show in the dock (Settings ▸ Permissions ▸ From the macOS
  Dock): when you're using an app on your iPhone, iPad or another Mac, its tile
  appears near the end of the dock, and clicking it picks up where you left off.
- An app's own Dock menu items, such as Safari's New Window or Music's playback
  controls, can appear at the top of its tile's menu (Settings ▸ Permissions ▸
  From the macOS Dock). Both need Accessibility, because only the macOS Dock
  knows them; reading an app's menu briefly shows the macOS Dock's menu.
- Reserve space for the dock (Settings ▸ General ▸ System Dock), so windows
  stay clear of it as they do of the macOS Dock. macOS doesn't let apps reserve
  space, so Jetty Prime shows the macOS Dock on the same edge as the dock on
  your main display, sized like your icons, and covers it. It works with the
  dock at the bottom, left or right, and that dock then stays shown. Turning it
  off, Restore System Dock and quitting put back your Dock's own position,
  size and magnification.
- Hide the dock during Game Mode (Settings ▸ General ▸ Behavior). macOS
  doesn't tell apps when Game Mode is on, so Jetty Prime hides the dock while
  a game fills a display, which is when macOS turns Game Mode on, and shows
  it again when you leave the game. The toggle shortcut still shows it.
- Hide All Docks in the menu-bar menu keeps every dock hidden, even at the
  screen edge, until you choose Toggle Dock or press the toggle shortcut. The
  Shortcuts app gets Hide All Docks, Show All Docks and Toggle Docks actions.
- Running apps that aren't pinned can be sorted by the order you opened them
  or by name (Settings ▸ General). Leave an app out with Don't Show When
  Running in its tile's menu, or pick apps in Settings; apps you pin always
  show.
- Show Jetty Prime's icon in the Dock with Settings ▸ General ▸ App. It then
  also shows in the app switcher and among your dock's running apps, and has a
  menu bar while it's active; clicking its icon opens Settings. Shortcuts
  actions show, hide or toggle the icon. It's off by default, as before.
- Save your dock's items to a file with Settings ▸ Items ▸ Layout ▸ Export…,
  and load them on another Mac or user account with Import…. Files and folders
  in your home folder are found in the new home folder. Placement and
  appearance aren't included; appearance has its own preset export.
- Theme import also reads Invoque themes, and reads Zap themes through Livery
  0.2.0's shared theme reader. A Zap theme with a wrong-typed field, or one
  carrying only less common Zap keys, now imports instead of failing. A Zap or
  Invoque theme's selection colour becomes the indicator colour, and Invoque's
  adaptive accent sets accent glow.
- A hotkey press that arrives just as its shortcut is changed or turned off no
  longer fires the old action (Keycap 0.1.1).
- When GitHub's rate limit stops a Check for Updates, the alert says when to
  try again instead of showing a bare HTTP 403 (Updraft 0.2.0).
- Adopted Livery for panel theming. Stripe decorations no longer show a faint
  hairline between bands, the Memphis and Synthwave corner styles are now
  available, Reduce Transparency turns the dock and menu backgrounds opaque
  (solid and gradient fills included) and they follow the setting live, and the
  gradient angle dial gains keyboard focus, arrow keys and VoiceOver
  adjustment.
- Adopted Keycap for global hotkeys. The dock-toggle and Jetty-Menu shortcuts
  now both fire when set together (the old Carbon handler let one swallow the
  other). Shift-only or system-reserved shortcuts such as ⌘Q, ⌘Space and ⇧⌘4
  are refused while recording, and one saved by an older Jetty is no longer
  registered: Settings says so and asks for a new one. A function key now works
  without a modifier, any Escape cancels recording, and key names follow the
  current keyboard layout.
- Adopted Updraft for update checks. Downloads are verified (HTTPS on a GitHub
  host for the initial URL, every redirect and the final response, an exact size
  check, and SHA-256 when the release provides a digest) and carry the quarantine
  attribute so Gatekeeper evaluates them on first open; a skipped version stays
  skipped when the release is re-tagged; clicking Check for Updates during a
  background check is queued and reported instead of dropped; assets for
  another OS or with an unknown extension are never offered; a failed download
  shows an alert offering the release page instead of opening it silently; the
  release page opened is always this repository's GitHub page; and the daily
  check runs at 90% of the interval so a punctual timer no longer skips a day.
