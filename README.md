# WindowSnap

A menu-bar window snapper for macOS, inspired by PowerToys FancyZones and BentoBox and tuned
for super-ultrawide (32:9) monitors. You define **layouts** made of **zones**. Drag a window
while holding a key to see the zones, then drop it to snap. Keyboard shortcuts move windows
between zones, across displays, or stretch them over several zones.

> **Status: early and unreleased (0.3.0).** It has been tested by hand by one person, on one
> Mac with a 32:9 display and the built-in display, mostly with automated (synthetic) input.
> There are no prebuilt downloads: you build it from source. Read
> [Known limitations](#known-limitations) and [docs/testing.md](docs/testing.md) first.

- Free-form zone editor with grid snapping, split, duplicate, undo, ratio-based generators
  (`1:2:1`, `2:3:2`, …), stacked columns, and overlapping zones
- A layout per display, remembered by display UUID; switch from the menu bar or with a shortcut
- Drag snapping with multi-zone spanning (span key, or hover near a shared edge)
- Optional restore of a window's previous size when you drag it out of a zone
- Configurable gaps between zones and at the display edges
- No third-party dependencies and no network code: AppKit, SwiftUI, Accessibility, Carbon
  hotkeys and a narrowly scoped keyboard event tap. See [Privacy](#privacy).

## Requirements

- **macOS 13 Ventura or later** (the declared minimum). Only macOS 26.7.1 on Apple Silicon has
  been tested; macOS 13–15 and Intel Macs have not.
- **Xcode Command Line Tools** with Swift 5.9 or later. Full Xcode is not needed. Last compiled
  with Swift 6.2.3.
- **Accessibility permission**, granted on first launch.

## Build

```bash
git clone https://github.com/K9Brew/WindowSnap.git
cd WindowSnap
bash scripts/build-app.sh
```

The script compiles with `swiftc` and produces `build/WindowSnap.app`, an ad-hoc-signed
menu-bar app with no Dock icon. It has been run once, on 2026-12-17, in a clean copy of this
repository on macOS 26.7.1 (Apple Silicon) with Swift 6.2.3 and only the Command Line Tools.
It exited with code 0, and the bundle passed `codesign --verify --strict`. That bundle has not
been launched: the interactive testing so far used bundles built with the same `swiftc`
commands run by hand. If the script fails, use [Building by hand](#building-by-hand).

| Variable        | Default            | Purpose                                                   |
|-----------------|--------------------|-----------------------------------------------------------|
| `CONFIG`        | `release`          | `debug` for an unoptimized build with symbols             |
| `SIGN_IDENTITY` | `-` (ad-hoc)       | A code-signing identity; see the Accessibility note below |
| `BUNDLE_ID`     | `local.WindowSnap` | Bundle identifier                                         |
| `VERSION`       | `0.3.0`            | `CFBundleShortVersionString`                              |
| `BUILD_NUMBER`  | the current time   | `CFBundleVersion`                                         |

### Building by hand

These are the commands used for the tested builds (Apple Silicon, optimized), run from the
project folder:

```bash
OUT=build/obj
SDK="$(xcrun --sdk macosx --show-sdk-path)"
mkdir -p "$OUT"

swiftc -swift-version 5 -target arm64-apple-macos13.0 -sdk "$SDK" -O -wmo -parse-as-library \
  -module-name WindowSnapCore -emit-module -emit-module-path "$OUT/WindowSnapCore.swiftmodule" \
  -emit-library -static -o "$OUT/libWindowSnapCore.a" Sources/WindowSnapCore/*.swift

swiftc -swift-version 5 -target arm64-apple-macos13.0 -sdk "$SDK" -O -wmo \
  -module-name WindowSnap -I "$OUT" -L "$OUT" -lWindowSnapCore \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework ServiceManagement \
  Sources/WindowSnap/*.swift Sources/WindowSnap/Editor/*.swift -o "$OUT/WindowSnap"
```

Then assemble the bundle:

1. Create `WindowSnap.app/Contents/MacOS/` and copy `$OUT/WindowSnap` into it.
2. Write `WindowSnap.app/Contents/Info.plist` with the keys that `scripts/build-app.sh` writes,
   and check it with `plutil -lint`.
3. Sign and verify:

   ```bash
   codesign --force --sign - --identifier local.WindowSnap WindowSnap.app
   codesign --verify --strict WindowSnap.app
   ```

### Swift Package Manager and Xcode

`Package.swift` describes the same three targets: the `WindowSnapCore` library, the app and
the unit tests. With only the Command Line Tools installed, `swift test` failed to compile
(details in [docs/testing.md](docs/testing.md)). `swift build` and opening the package in
Xcode have not been tried.

## Launch

```bash
open build/WindowSnap.app
```

An icon appears in the menu bar. Optionally copy the app to `/Applications` (or
`~/Applications`) first so it has a stable home, which also suits **Launch at login**.

### Accessibility permission (first launch)

WindowSnap moves other apps' windows through the Accessibility API, so macOS has to allow it:

1. On first launch, macOS asks to allow WindowSnap, and WindowSnap opens a setup window.
2. Click **Open System Settings**, then go to **Privacy & Security › Accessibility** and turn
   on **WindowSnap**. If it's missing, click **+** and pick the `WindowSnap.app` you built.
3. The setup window and the menu-bar icon update by themselves within a couple of seconds.
   No restart is needed.

**After rebuilding:** an ad-hoc signature changes with every build, and macOS ties the
permission to the exact build. If WindowSnap is listed and switched on but snapping does
nothing (the menu-bar icon shows ⚠), select it in that list, remove it with **–**, and add
it again. To avoid this, sign with a stable identity if you have one
(`security find-identity -v -p codesigning`):

```bash
SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" bash scripts/build-app.sh
```

## Using it

### Drag to snap

| Action | Default |
|---|---|
| Show zones | Start dragging a window, then hold **⇧ Shift** |
| Snap | Release the mouse over a highlighted zone |
| Span several zones | Also hold **⌃ Control**: the selection stretches from the zone where you pressed it to the current zone |
| Span two neighbours quickly | Hover within 20 pt of the edge they share |
| Cancel for this drag | **Esc** (or let go of Shift before releasing) |

The overlay shows each zone's number and the exact window size. With **Show zones on all
displays** on, other displays show their layouts too. Settings › Dragging also offers
"always show zones while dragging", a right-click toggle, and the unsnap-restore option. In
"always show" mode the modifier works the other way round, as in FancyZones: holding Shift
hides the zones, and releasing while it is held leaves the window where you dropped it.

How a drag is recognised:

- **At mouse-down.** WindowSnap takes the clicked window from the click event and reads its
  starting frame from the window server straight away. It doesn't wait on the window's own
  app, which may be busy, for example activating after the click.
- **While the button is held.** It compares the window server's frame with that starting frame:
  - on every drag event, modifier change, right-click and Esc
  - on a timer: every 25 ms for the first 2.5 s of the press, then every 250 ms
- **Once the window has moved.** It looks the window up through Accessibility, which it needs
  in order to snap it. A change of size instead of position is treated as a resize, and the
  zones stay hidden.

A right-click or Esc made before the drag is recognised still counts. Settings › Dragging ›
Diagnostics shows what happened in the last three drags.

### Keyboard shortcuts

The base chord is **⌃⌥⌘** by default; you can change it to ⌃⌥, ⌥⌘ or ⌃⌘ in Settings › Keyboard.

| Shortcut | Action |
|---|---|
| ⌃⌥⌘ 1 … 9 | Snap the focused window to zone 1–9 |
| ⌃⌥⌘ ← → ↑ ↓ | Move to the neighbouring zone; past the last zone it continues on the next display, else wraps around |
| ⇧⌃⌥⌘ ← → ↑ ↓ | Extend the window into the adjacent zone (stays rectangular) |
| ⌃⌥⌘ ↩ | Span all zones |
| ⌃⌥⌘ 0 | Restore the size and position from before snapping |
| ⌃⌥⌘ ] / [ | Next / previous layout on the display under the mouse |
| ⌃⌥⌘ / | Show zones |

If another app already owns a shortcut, Settings › Keyboard lists which ones couldn't be
registered. The reason is also written to the system log as an OSStatus code.

#### How shortcuts are caught

1. **System hotkeys (always on).** WindowSnap registers each shortcut with Carbon's
   `RegisterEventHotKey`, which needs no permission. In testing, this path handled injected
   digit shortcuts but not injected arrows; those reached the focused app instead. The likely
   reason is the function-key and keypad flags, which injected arrows may lack; that is not
   confirmed. Real keys: one physical ⌃⌥⌘ ← has been tried, with the event tap on, and it
   worked. The other arrows and the tap-off case are untested.
2. **Keyboard event tap (on by default; Settings › Keyboard › "Also catch shortcuts with a
   keyboard event tap").** This runs only while shortcuts are enabled and Accessibility is
   granted. It sees key-down events only: no key-up, mouse or modifier-only events.
   - **Check 1:** it reads each key-down's ⇧⌃⌥⌘ flags. If they are not exactly the shortcut
     chord (⌃⌥⌘, or ⇧⌃⌥⌘ for the extend arrows), the event passes through untouched. That
     covers all ordinary typing.
   - **Check 2:** for the rest, it reads the key code. Only if that isn't a shortcut key does
     it also read the event's character, to recognize arrows sent as arrow characters. If
     the key isn't a shortcut key, the event passes through.
   - **Consumed:** only a key that matches a shortcut WindowSnap registered itself. A
     shortcut another app owns is never taken over.
   - **Repeats:** the shortcut's action runs once per key press. Auto-repeats of a handled
     shortcut are consumed without repeating the action.
   - **Both paths firing:** if both paths fire for the same press within 0.3 s, the action
     runs once.

**Diagnostics** (Settings › Keyboard › Diagnostics) shows two lines:

- **Last shortcut handled:** the shortcut's name, the path that caught it, and the time.
- **Last ⌃⌥⌘ key seen:** the key code, whether the fn and keypad flags were set, the key's
  character code (for example U+F703 for →), the raw flags, and which shortcut it matched,
  if any.

Each line keeps only the most recent value, in memory only. Only shortcut-key presses with
the exact chord held are described.

### Layouts and the editor

Menu bar › **Edit Layouts…** opens the editor:

- **Left:** every layout, with a thumbnail and the displays using it. Use **+** for a blank
  layout, a copy of a built-in one, or to restore deleted built-ins. Drag rows to reorder;
  that order is what ⌃⌥⌘ ] / [ cycles through.
- **Canvas:** drawn to the real shape of the chosen display. Drag on empty space to draw a
  zone. Drag a zone to move it. Drag the selected zone's edges or corners to resize. Hold
  **⌥** to ignore the grid.
- **Toolbar:** Add Zone, Split left/right or top/bottom, Duplicate, Delete (⌘⌫),
  Undo/Redo (⌘Z / ⇧⌘Z). **Generate…** builds columns, rows, grids, or columns with stacks
  from ratios such as `1:2:1`. **Renumber** sorts zone numbers left→right or top→bottom.
  The grid size defaults to 24 × 12.
- **Bottom row:** exact X / Y / W / H in percent for the selected zone, plus the **Gap**
  between zones and the **Edge** margin, in points.
- **Use on Display** assigns the layout. **Preview** shows it on screen for two seconds.
  Edits save and apply immediately.

You can also switch a display's layout from the menu bar. Where zones overlap, the smallest
zone under the cursor wins, so a small zone placed on top of a large one stays reachable.

Built-in layouts: Priority Center 1·2·1 (the default on 32:9 displays), Thirds, Quarters,
Wide Center 1·3·1, Center + Side Stacks, Focus Left 2·1·1, Focus Right 1·1·2, Grid 3×2,
Grid 4×2, Halves (the default below 21:9), and Grid 2×2. Displays around 21:9 default to Thirds.

### macOS's own tiling

macOS 15 and later also tile windows: dragging to a screen edge, or holding ⌥ while
dragging. WindowSnap avoids ⌥ by default. If the two still compete, turn off **Drag windows
to screen edges to tile** and/or **Hold ⌥ key while dragging windows to tile** in System
Settings › Desktop & Dock.

## Configuration file

Everything is stored in `~/Library/Application Support/WindowSnap/config.json`; the menu
bar's **Open Config Folder** reveals it. Zones are fractions of the display's usable area
(origin top-left), so a layout works at any resolution. You can edit the file by hand and
then use **Reload Config from Disk**. Missing or unknown values fall back to defaults. An
unreadable file is set aside as `config.json.broken-<timestamp>` and defaults are loaded.

## Privacy

- **Network:** WindowSnap has no network code and sends nothing anywhere.
- **On disk:** the configuration file above: your layouts, settings, which layout each
  display uses (keyed by display UUID), and the bundle identifiers of apps you choose to
  ignore. No window titles, window contents or keystrokes. macOS also keeps the positions of
  WindowSnap's own windows in the app's standard preferences file in `~/Library/Preferences`.
- **In memory only, cleared when WindowSnap quits:** the keyboard and drag diagnostics, and
  each snapped window's previous frame (for restore). Drag diagnostics record timings, the
  outcome and the window server's window number, with no app names or window titles.
- **System log:** three error cases write one line each to the macOS system log: a shortcut
  that couldn't be registered (its name and OSStatus code), a keyboard event tap that
  couldn't be created, and a configuration file that couldn't be saved (the system's error
  description).
- **Keyboard:** the event tap only reads what [How shortcuts are caught](#how-shortcuts-are-caught)
  describes, and consumes only WindowSnap's own shortcuts.
- **Permissions:** Accessibility. **Launch at login** uses the system's login-item service
  (`SMAppService`) only when you turn it on.

## Known limitations

- **Little testing so far.** One Mac, one 32:9 display plus the built-in display, mostly
  synthetic input. Of the physical arrow shortcuts, only ⌃⌥⌘ ← has been tried, once. See
  [docs/testing.md](docs/testing.md) for what has and hasn't been tested.
- **Quick drags.** In 0.2.0, quick drags sometimes showed no zones and didn't snap (1 of 5
  quick trials on one path, plus one quick drag across displays). 0.3.0 changed how drags are
  recognised and snapped 5 of 5 quick trials, a sample too small to show the problem is gone.
  If a drag misses, Settings › Dragging › Diagnostics shows where it went wrong.
- **No prebuilt release.** Builds are ad-hoc signed, not notarized, and need Accessibility to
  be granted again after each rebuild unless you sign with a stable identity.
- **Undocumented API.** WindowSnap uses `_AXUIElementGetWindow` to match an Accessibility
  window to its window-server number. A future macOS release could change or remove it.
- **Apps that size in steps** (Terminal, some editors) or enforce a minimum size may land a
  little short of their zone.
- **Tests and the Command Line Tools.** `swift test` doesn't work with only the Command Line
  Tools installed, and the test runner needs macOS 14 or later; see
  [docs/testing.md](docs/testing.md).

## Tests

The unit tests cover the `WindowSnapCore` library: zone geometry, templates, drag hit
testing, keyboard navigation, configuration handling, drag recognition and zone activation.
They use Swift Testing. All 36 passed in the last run (2026-12-17; macOS 26.7.1, Swift 6.2.3,
Command Line Tools only). How to run them, and the manual test record, are in
[docs/testing.md](docs/testing.md).

## Troubleshooting

- **Nothing snaps, and the menu-bar icon shows ⚠:** Accessibility isn't granted, or it's stale
  after a rebuild. See [Accessibility permission](#accessibility-permission-first-launch).
- **A window lands a little short of its zone:** some apps size in steps (Terminal, some
  editors) or enforce a minimum size. WindowSnap still remembers which zone the window is in.
- **One app misbehaves:** Settings › General › Ignored apps excludes it from snapping.
- **Shortcuts don't fire:** check Settings › Keyboard for conflicts, or pick a different chord.
  Then press the shortcut and read Settings › Keyboard › Diagnostics:
  - **Nothing appears:** the key never reached WindowSnap.
  - **"no shortcut with these modifiers":** the modifiers don't match the chord.
  - **"Last shortcut handled" updates but the window doesn't move:** the shortcut fired and
    the problem is the window or the layout.
- **A drag didn't snap:** read Settings › Dragging › Diagnostics right afterwards. It records
  how the press ended, for example "released before the window moved".
- **`codesign` fails on a bundle in an iCloud Drive folder:** iCloud can add a
  `com.apple.FinderInfo` extended attribute to new folders, and `codesign` refuses to sign a
  bundle that has one. Remove it with `xattr -d com.apple.FinderInfo <bundle>` and sign again,
  or build outside synced folders. A `.nosync` folder suffix did not prevent this in testing,
  and iCloud may add the attribute again later.

## Project layout

```
Package.swift                      SwiftPM manifest (library + app + tests)
scripts/build-app.sh               swiftc build + .app bundling + signing
Sources/WindowSnapCore/            Pure model and geometry (unit-tested)
  Geometry.swift                   NormRect, gap math, rect helpers
  Models.swift                     Zone, ZoneLayout, AppSettings, AppConfig (tolerant decoding)
  LayoutPresets.swift              Templates, built-in layouts, zone ordering
  ZoneSelection.swift              Drag hit testing, spanning, keyboard navigation
  ConfigStore.swift                JSON load/save
  DragDetection.swift              Drag recognition and zone-activation rules
Sources/WindowSnap/                The menu-bar app
  AppDelegate.swift, main.swift    Startup, permissions, hotkey wiring
  AXWindow.swift                   Accessibility window lookup and moving
  WindowServer.swift               Window-server window lookup (no app round trip)
  DragSnapController.swift         Global mouse monitoring and drag snapping
  DragDiagnostics.swift            Memory-only record of recent drags
  SnapEngine.swift                 Snapping and keyboard actions, snap history
  Overlay.swift                    Zone overlay windows
  HotKeys.swift                    Carbon hotkeys, keyboard event tap, shortcut map
  StatusMenuController.swift       Menu-bar menu
  Displays.swift                   Display list and coordinate conversion
  SettingsView.swift               Settings and Accessibility setup windows
  WindowPresenter.swift            Window management, launch at login
  Editor/                          Layout editor (SwiftUI)
Tests/WindowSnapCoreTests/         Swift Testing unit tests
docs/testing.md                    How to run the tests; manual test record
CHANGELOG.md                       Changes by version
LICENSE                            MIT License
```

## Acknowledgements

Inspired by FancyZones in Microsoft PowerToys and by BentoBox. WindowSnap is an independent project, written from
scratch, and is not affiliated with or endorsed by either. The code was written with the help
of an AI coding assistant (Claude Code); all interactive testing was done by hand.

## License

WindowSnap is released under the [MIT License](LICENSE). Copyright (c) 2026 K9Brew.
