# Testing WindowSnap

This guide covers the unit tests, how to run them, the check of the build script, the manual
tests done so far, and what hasn't been tested yet.

## Unit tests

The unit tests cover only the `WindowSnapCore` library, which uses Foundation and
CoreGraphics. There are 36 tests in 7 suites, written with Swift Testing:

- zone geometry
- templates and presets
- drag hit testing
- keyboard navigation
- configuration
- drag detection
- drag activation

They touch no windows, Accessibility, display state or network. The configuration round-trip
test writes `config.json` into a new `WindowSnapTests-<UUID>` folder under `$TMPDIR` and
deletes that folder afterwards. Your real configuration is never read or written.

### Results so far

| Date | Source | Environment | Result |
|---|---|---|---|
| 2026-12-16 | 0.2.0 | macOS 26.7.1, Apple Silicon, Swift 6.2.3, Command Line Tools only | 26 of 26 passed |
| 2026-12-16 | 0.3.0 (current) | The same | 36 of 36 passed |
| 2026-12-17 | 0.3.0 (current), from a clean copy of this repository's files | The same | 36 of 36 passed, exit code 0 |

### `swift test` with only the Command Line Tools

It fails at compile time with `no such module 'Testing'`:

- **Search path.** In the build plan SwiftPM 6.2.3 generated, the folder that holds
  `Testing.framework` (`/Library/Developer/CommandLineTools/Library/Developer/Frameworks`) was
  passed to the test compile with `-I` and `-L`, but not with `-F`. The compiler looks inside
  a framework only for folders passed with `-F`.
- **Runtime path.** The test link had no runtime path (rpath) to that folder either.

Passing both through, for example with `-Xswiftc -F -Xswiftc <folder>` and
`-Xlinker -rpath -Xlinker <folder>`, hasn't been tried. Nor has `swift test` with full Xcode.

### Running the tests with `swiftc`

The recorded runs used the commands below. Between runs, only the output folder and the way
the runner file was written differed. They compile the core library
and the tests with the settings SwiftPM uses for a debug test build and add the missing `-F`
search path and runtime path. They then link a small runner that makes the same call as
SwiftPM's generated test runner. Nothing is written inside the project.

The test executable needs **macOS 14 or later**, because the installed `Testing.framework` is
built for macOS 14.0; the linker warns about this. The app itself still targets macOS 13.

Run from the project folder:

```bash
OUT="${TMPDIR:-/tmp}/windowsnap-tests"     # any folder outside the project
CLT=/Library/Developer/CommandLineTools
FW=$CLT/Library/Developer/Frameworks
SDK="$(xcrun --sdk macosx --show-sdk-path)"
COMMON=(-swift-version 5 -target arm64-apple-macos13.0 -sdk "$SDK" -Onone -g -enable-testing \
        -DSWIFT_PACKAGE -DDEBUG -module-cache-path "$OUT/ModuleCache")
mkdir -p "$OUT/runner"
```

1. **Compile the core library.**

   ```bash
   swiftc "${COMMON[@]}" -parse-as-library -module-name WindowSnapCore -emit-module \
     -emit-module-path "$OUT/WindowSnapCore.swiftmodule" -emit-library -static \
     -o "$OUT/libWindowSnapCore.a" Sources/WindowSnapCore/*.swift
   ```

2. **Write the runner.**

   ```bash
   cat > "$OUT/runner/main.swift" <<'EOF'
   // Test entry point: the same call SwiftPM's generated runner makes for Swift Testing.
   import Testing

   await Testing.__swiftPMEntryPoint() as Never
   EOF
   ```

3. **Compile and link the tests and the runner** into one executable. Apple's `TestingMacros`
   compiler plugin expands `@Test`, `@Suite` and `#expect`.

   ```bash
   swiftc "${COMMON[@]}" -module-name WindowSnapCoreTests -I "$OUT" -L "$OUT" -lWindowSnapCore \
     -F "$FW" -framework Testing -Xlinker -rpath -Xlinker "$FW" \
     -plugin-path $CLT/usr/lib/swift/host/plugins/testing -Xfrontend -disable-cross-import-overlays \
     Tests/WindowSnapCoreTests/*.swift "$OUT/runner/main.swift" -o "$OUT/WindowSnapCoreTests"
   ```

4. **Run the tests.** The run exits with code 0 only if every test passes.

   ```bash
   "$OUT/WindowSnapCoreTests"
   ```

`-disable-cross-import-overlays` is needed because the Command Line Tools ship the
Testing–Foundation cross-import overlay without its module interface. The tests don't use
that overlay. `Package.swift` sets the same flag for the test target.

## Build script check

`scripts/build-app.sh` was run once on 2026-12-17, in a clean copy of this repository's files
outside any iCloud-synced folder, on macOS 26.7.1 (Apple Silicon) with Swift 6.2.3 and only
the Command Line Tools:

- **Result:** exit code 0, with no compiler warnings. `codesign` reported that it was replacing
  an existing signature. That is expected: on Apple Silicon the linker already signs the
  binary ad hoc.
- **Output:** only inside `build/`: the bundle `build/WindowSnap.app`, and intermediate files
  in `build/obj/`.
- **The bundle:** identifier `local.WindowSnap`, version 0.3.0, arm64 only, ad-hoc signed.
  `plutil -lint` and `codesign --verify --strict` both passed.

This checks the build only. The app it produced has not been launched, so none of the manual
results below come from it.

## Manual testing

### Setup of the recorded tests

- **Mac:** one Mac running macOS 26.7.1 on Apple Silicon.
- **Builds:** one bundle per version, compiled with the commands in README › "Building by
  hand" and assembled by hand.
- **Displays:** a 32:9 external display with the Grid 4×2 layout (zones 1–4 on the top row,
  5–8 on the bottom row), and the built-in display with Halves.
- **Shortcuts:** the default ⌃⌥⌘ chord, with next-display and wrap-around on.
- **Input:** most key presses and drags were synthetic, injected by an automation tool rather
  than made by hand. The results say when input was physical.
- **Windows:** almost all tests used Finder windows.

### Results, 2026-12-16

**0.1.0**

| Test | Result |
|---|---|
| ⌃⌥⌘ 1…9 (synthetic) | Pass |
| ⇧-drag to show zones, ⌃ to span several zones | Pass |
| ⌃⌥⌘ ← and ↓, ⇧⌃⌥⌘ ← (synthetic) | **Fail**: the window didn't move, and no failed registrations were listed. In a terminal app, ⌃⌥⌘ → arrived as typed input |
| "Always show zones while dragging" mode | As designed: zones shown without ⇧; holding ⇧ hid them and the drop didn't snap |
| Very fast drags | **Intermittent**: the zones sometimes didn't appear. Slower drags worked |
| Quit and reopen | Layout assignment and Accessibility kept |
| Editor: generate a 3×3 grid, assign it, ⌃⌥⌘ 9 | Pass: the window went to the bottom-right cell |
| Editor: delete a zone, draw a new one, renumber left→right | Pass |

**0.2.0**

| Test | Result |
|---|---|
| ⌃⌥⌘ ← → ↓ ↑ from zone 4, event tap on (synthetic) | Pass: 4 → 3 → 4 → 8 → 4. In a separate ⌃⌥⌘ ← check, Diagnostics said "via event tap" |
| ⇧⌃⌥⌘ ← from zone 4 (synthetic) | Pass: spans zones 3–4 |
| ⌃⌥⌘ → with the event tap off (synthetic) | **Fail**, as in 0.1.0 |
| ⌃⌥⌘ 4 with the event tap off (synthetic) | Pass. Diagnostics said "via system hotkey" |
| **Physical** ⌃⌥⌘ ← (one trial, event tap on) | Pass. Which path handled it wasn't recorded |
| Edge-span, right-click toggle, restore-on-drag, ⌃⌥⌘ 0 | Pass |
| Snapping across displays, both directions | Pass |
| ⇧ held before the press, or pressed just after the drag began | Pass |
| Quick synthetic ⇧-drags from zone 4 to zone 3, 248–318 ms each | **1 miss in 5**: no zones, and the window was left where it was dropped. Which app was active beforehand didn't explain the miss |
| Quick drag across displays | **Missed once**: the window moved but no zones appeared. A slower retry worked |
| Right-click early in a drag, toggle on | **Ignored** |

**0.3.0 (current source)**

| Test | Result |
|---|---|
| Quick synthetic ⇧-drags from zone 4 to zone 3, about 240–280 ms each | 5 of 5 snapped |
| Right-click immediately after mouse-down, toggle on, no ⇧ | Pass, one trial. Diagnostics counted the right-click before the drag was recognised |
| Esc after the zones appeared, or right after mouse-down | No snap, as designed |
| ⇧ held while resizing a window by its edge | No zones seen, as designed |
| Slower ⇧-drag across displays, both directions | Pass |

**About the quick-drag misses.** A review of the 0.2.0 code found that a drag's starting
frame was read through the clicked app, which can be slow to answer right after a click. A
quick drag could finish before that read, so the move was never seen. 0.3.0 reads the frame
from the window server instead; see [CHANGELOG.md](../CHANGELOG.md). This mechanism fits the
misses, but it isn't proven to be their cause. The 0.3.0 sample is also too small to show the
misses are gone: at 0.2.0's observed rate of 1 in 5, five snaps in a row would still happen
about one time in three.

### Not yet tested

- **Physical arrow keys** other than one ⌃⌥⌘ ←, any physical arrow with the event tap off, and
  which path handles physical arrows.
- **Injected arrows' flags:** whether they lack the fn and keypad flags. The "Last ⌃⌥⌘ key
  seen" line in Diagnostics would show this; it hasn't been recorded.
- **In 0.3.0:** more quick drags with Diagnostics read after each, a quick drag across
  displays, ⌃ spanning, edge-span, restore-on-drag, a text-selection drag inside a window, and
  physical mouse drags.
- **A long press on the title bar** before moving, in any build.
- **Keyboard moves past the edge:** wrap-around, and moving onto another display with arrows.
- **Extending past the layout edge.** Expected to beep and leave the window in place.
- **Other setups:** other macOS versions, Intel Macs, other display arrangements, and a wider
  range of apps.

### Checklist for a new build

- [ ] Grant Accessibility; the menu-bar icon shows no ⚠.
- [ ] ⌃⌥⌘ 1…9, ⌃⌥⌘ arrows, ⇧⌃⌥⌘ arrows, ⌃⌥⌘ ↩, ⌃⌥⌘ 0. Settings › Keyboard › Diagnostics shows
      which path handled each.
- [ ] ⇧-drag to a zone, ⌃ to span, hover near a shared edge to span, Esc to cancel.
- [ ] Quick drags; read Settings › Dragging › Diagnostics after each, especially after a miss.
- [ ] Drags across displays, slow and quick.
- [ ] Right-click toggle (turn it on first) and restore-on-drag.
- [ ] Resizing a window by its edge and selecting text by dragging: no zones, no snap.
- [ ] Editor: draw, split, generate, renumber and assign a layout. Quit and reopen: the
      assignment is kept.

### Reporting a problem

Include your macOS version, Mac model family (Apple Silicon or Intel), display arrangement,
and the text from Settings › Dragging › Diagnostics or Settings › Keyboard › Diagnostics.
Diagnostics hold timings, outcomes, key codes for shortcut presses and window-server window
numbers. They contain no app names or window titles.
