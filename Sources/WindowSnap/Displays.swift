import AppKit
import ApplicationServices
import WindowSnapCore

/// A connected display. Frames use global Quartz coordinates (origin at the top-left of the
/// primary display, y growing downward), the same space the Accessibility API uses.
struct DisplayInfo: Identifiable, Equatable {
    /// Stable identifier (the display's UUID), used to remember per-display layouts.
    let key: String
    let displayID: CGDirectDisplayID
    let name: String
    let frame: CGRect
    let visibleFrame: CGRect
    let isPrimary: Bool

    var id: String { key }

    var aspectRatio: Double {
        frame.height > 0 ? Double(frame.width / frame.height) : 16.0 / 9.0
    }

    var sizeDescription: String {
        "\(Int(frame.width.rounded())) × \(Int(frame.height.rounded()))"
    }
}

enum Displays {
    /// Height of the primary display, the pivot between Cocoa (bottom-left origin) and
    /// Quartz (top-left origin) global coordinates.
    static var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    static func quartz(from cocoa: NSRect) -> CGRect {
        CGRect(x: cocoa.minX, y: primaryHeight - cocoa.maxY, width: cocoa.width, height: cocoa.height)
    }

    static func cocoa(from quartz: CGRect) -> NSRect {
        NSRect(x: quartz.minX, y: primaryHeight - quartz.maxY, width: quartz.width, height: quartz.height)
    }

    static func quartz(from point: NSPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    /// Current mouse position in Quartz coordinates.
    static var mouseLocation: CGPoint {
        quartz(from: NSEvent.mouseLocation)
    }

    static func current() -> [DisplayInfo] {
        NSScreen.screens.enumerated().map { index, screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let displayID = CGDirectDisplayID(number?.uint32Value ?? 0)
            return DisplayInfo(key: stableKey(for: displayID),
                               displayID: displayID,
                               name: screen.localizedName,
                               frame: quartz(from: screen.frame),
                               visibleFrame: quartz(from: screen.visibleFrame),
                               isPrimary: index == 0)
        }
    }

    /// The display's UUID survives reboots and reconnection; fall back to vendor/model/serial.
    static func stableKey(for displayID: CGDirectDisplayID) -> String {
        if let unmanaged = CGDisplayCreateUUIDFromDisplayID(displayID) {
            let uuid = unmanaged.takeRetainedValue()
            if let string = CFUUIDCreateString(nil, uuid) {
                return string as String
            }
        }
        return "display-\(CGDisplayVendorNumber(displayID))-\(CGDisplayModelNumber(displayID))-\(CGDisplaySerialNumber(displayID))"
    }

    /// The display under `point`, or the nearest one.
    static func display(containing point: CGPoint, in displays: [DisplayInfo]) -> DisplayInfo? {
        if let hit = displays.first(where: { $0.frame.contains(point) }) {
            return hit
        }
        return displays.min { $0.frame.distance(to: point) < $1.frame.distance(to: point) }
    }

    /// The display holding most of `rect`, or the one nearest its center.
    static func display(for rect: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        let best = displays.max { $0.frame.overlapArea(with: rect) < $1.frame.overlapArea(with: rect) }
        if let best, best.frame.overlapArea(with: rect) > 0 {
            return best
        }
        return display(containing: rect.center, in: displays)
    }

    /// The neighbouring display in `direction`, if any.
    static func display(from origin: DisplayInfo, direction: Direction, in displays: [DisplayInfo]) -> DisplayInfo? {
        let others = displays.filter { $0.key != origin.key }
        guard !others.isEmpty else { return nil }
        let index = ZoneNavigator.neighbor(of: origin.frame, direction: direction, frames: others.map(\.frame))
        return index.map { others[$0] }
    }
}
