# Changelog

Nothing has been released yet. The versions below were local test builds, all made on
2026-12-16; this repository holds the 0.3.0 source. Test results are in
[docs/testing.md](docs/testing.md).

## 0.3.0 (current source, unreleased)

- **Drag recognition reworked.**
  - At mouse-down, the clicked window is taken from the click event, and its starting frame is
    read from the window server without waiting for the window's app to answer.
  - Movement is checked against the window server on a timer and on every modifier change,
    right-click and Esc, as well as on drag events.
  - A drag is dropped only after three unreadable frames in a row, not one.
  - The Accessibility lookup needed to snap happens once the window has moved, and is retried
    while the app is busy.
  - Right-clicks and Esc count from the moment of the press.
- **Drag diagnostics:** Settings › Dragging › Diagnostics shows the last three drags, kept in
  memory only.
- **Tests:** 10 new unit tests for drag detection and zone activation (36 in total).

## 0.2.0

- **Keyboard event tap,** on by default: a second path for catching shortcuts, limited to the
  configured shortcuts. It makes injected arrow shortcuts work.
- **Keyboard diagnostics:** Settings › Keyboard › Diagnostics shows the last shortcut handled
  and the last key seen with the shortcut chord held.
- **Logging:** shortcuts that can't be registered are written to the system log with their
  OSStatus code.
- **Drag detection** no longer gives up after 400 pt of pointer travel, slows its checks after
  2.5 s, and checks once more at mouse-up.

## 0.1.0

- **First test build:** layouts and zones, the layout editor, drag snapping with spanning,
  keyboard shortcuts, a layout per display, and the JSON configuration file.
