import AppKit

/// Window facts from the window server (Quartz). These don't involve the window's own app, so
/// they come back immediately, even while that app is busy (activating after a click, for
/// example), and they show where the window really is during a drag. Accessibility reads, by
/// contrast, are answered by the app itself and can take up to the messaging timeout.
enum WindowServer {
    struct Window {
        let id: CGWindowID
        let pid: pid_t
        /// 0 for normal app windows; menus, the Dock, the desktop, etc. use other layers.
        let layer: Int
        /// Global Quartz coordinates (top-left origin), the same space Accessibility uses.
        let bounds: CGRect
    }

    /// The window with this ID, whether or not it is on screen.
    static func window(id: CGWindowID) -> Window? {
        guard id != 0,
              let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
              let info = list.first else { return nil }
        return window(from: info)
    }

    /// The frontmost on-screen window containing a point, ignoring WindowSnap's own windows.
    static func window(at point: CGPoint) -> Window? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return nil }
        let ownPID = getpid()
        for info in list {
            guard let window = window(from: info), window.pid != ownPID,
                  window.bounds.contains(point) else { continue }
            return window
        }
        return nil
    }

    private static func window(from info: [String: Any]) -> Window? {
        guard let id = info[kCGWindowNumber as String] as? CGWindowID,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return nil }
        return Window(id: id, pid: pid, layer: info[kCGWindowLayer as String] as? Int ?? 0, bounds: bounds)
    }

    /// The current pointer position in Quartz coordinates.
    static var pointerLocation: CGPoint {
        CGEvent(source: nil)?.location ?? Displays.mouseLocation
    }
}

extension NSEvent {
    /// For a mouse event: the press position in Quartz coordinates, as recorded in the event.
    var quartzLocation: CGPoint? { cgEvent?.location }

    /// For a mouse event: the window under the pointer when the event happened, as recorded by
    /// the window server in the event itself. Prefers the window that could handle the event, so
    /// click-through windows such as WindowSnap's own overlay are skipped.
    var windowUnderPointer: CGWindowID? {
        guard let event = cgEvent else { return nil }
        for field in [CGEventField.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
                      .mouseEventWindowUnderMousePointer] {
            let value = event.getIntegerValueField(field)
            if value > 0, value <= Int64(UInt32.max) { return CGWindowID(value) }
        }
        return nil
    }
}
