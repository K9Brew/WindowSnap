import AppKit
import WindowSnapCore

/// Performs snaps and the keyboard actions, and remembers what it snapped so that
/// "restore" and directional moves know a window's zones and its pre-snap frame.
final class SnapEngine {
    struct SnapRecord {
        var displayKey: String
        var layoutID: UUID
        var zoneIDs: [UUID]
        /// Frame WindowSnap applied (as read back from the window).
        var appliedFrame: CGRect
        /// Frame before the window was first snapped; used by restore / unsnap.
        var originalFrame: CGRect
    }

    private let model: AppModel
    private let overlay: OverlayController
    private var records: [WindowKey: SnapRecord] = [:]

    init(model: AppModel, overlay: OverlayController) {
        self.model = model
        self.overlay = overlay
    }

    // MARK: - Snapping

    /// Snaps `window` to the union of `indices` in `layout` on `display`.
    /// - Parameter originalFrame: the frame to restore later, if the caller knows a better one
    ///   than the window's current frame (e.g. its frame before a drag started).
    func snap(_ window: AXWindow, display: DisplayInfo, layout: ZoneLayout, indices: [Int], originalFrame: CGRect? = nil) {
        guard let union = ZoneHitTester.boundingBox(of: indices, zones: layout.zones) else { return }
        let target = ZoneMath.windowFrame(for: union,
                                          in: display.visibleFrame,
                                          spacing: layout.spacing,
                                          edgeMargin: layout.edgeMargin)
        let current = window.frame
        let original = validRecord(for: window, currentFrame: current)?.originalFrame
            ?? originalFrame ?? current ?? target

        window.setFrame(target)

        let applied = window.frame ?? target
        records[window.key] = SnapRecord(displayKey: display.key,
                                         layoutID: layout.id,
                                         zoneIDs: indices.compactMap { layout.zones.indices.contains($0) ? layout.zones[$0].id : nil },
                                         appliedFrame: applied,
                                         originalFrame: original)
        pruneRecords()
    }

    /// The record for `window` if the window is still where WindowSnap put it.
    func validRecord(for window: AXWindow, currentFrame: CGRect?) -> SnapRecord? {
        guard let record = records[window.key], let frame = currentFrame else { return nil }
        guard frame.isApproximatelyEqual(to: record.appliedFrame, tolerance: 6) else {
            return nil
        }
        return record
    }

    func forget(_ window: AXWindow) {
        records[window.key] = nil
    }

    private func pruneRecords() {
        guard records.count > 400 else { return }
        // Drop records of apps that have quit.
        let running = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        records = records.filter { running.contains($0.key.pid) }
    }

    // MARK: - Keyboard actions

    private struct Context {
        let window: AXWindow
        let frame: CGRect
        let display: DisplayInfo
        let layout: ZoneLayout
        let frames: [CGRect]
    }

    private func focusedContext() -> Context? {
        guard model.accessibilityTrusted else {
            NotificationCenter.default.post(name: .windowSnapNeedsAccessibility, object: nil)
            return nil
        }
        guard !model.settings.snappingPaused,
              let window = AXWindow.focused(),
              window.isSnappable,
              !isExcluded(window),
              let frame = window.frame else { return nil }
        if model.displays.isEmpty { model.refreshDisplays() }
        guard let display = Displays.display(for: frame, in: model.displays) else { return nil }
        let layout = model.layout(for: display)
        return Context(window: window, frame: frame, display: display, layout: layout,
                       frames: ZoneMath.rawFrames(for: layout.zones, in: display.visibleFrame))
    }

    func isExcluded(_ window: AXWindow) -> Bool {
        guard let bundleID = window.bundleIdentifier else { return false }
        return model.settings.excludedBundleIDs.contains(bundleID)
    }

    /// The zones the window occupies: WindowSnap's own record if still accurate, else inferred.
    private func currentZones(_ ctx: Context) -> [Int] {
        if let record = validRecord(for: ctx.window, currentFrame: ctx.frame),
           record.displayKey == ctx.display.key, record.layoutID == ctx.layout.id {
            let indices = record.zoneIDs.compactMap { id in ctx.layout.zones.firstIndex { $0.id == id } }
            if !indices.isEmpty { return indices.sorted() }
        }
        return ZoneNavigator.occupiedZones(windowFrame: ctx.frame, frames: ctx.frames)
    }

    /// Shortcut: snap to zone `number` (1-based) of the window's display.
    func snapFocused(toZone number: Int) {
        guard let ctx = focusedContext() else { return beep() }
        let index = number - 1
        guard ctx.layout.zones.indices.contains(index) else {
            overlay.flash(displayKeys: [ctx.display.key])
            return beep()
        }
        snap(ctx.window, display: ctx.display, layout: ctx.layout, indices: [index])
    }

    /// Shortcut: move to the neighbouring zone, continuing onto the next display or wrapping.
    func moveFocused(_ direction: Direction) {
        guard let ctx = focusedContext() else { return beep() }
        guard !ctx.layout.zones.isEmpty else { return beep() }
        let current = currentZones(ctx)

        guard let box = ZoneHitTester.boundingBox(of: current, frames: ctx.frames) else {
            // Not in a zone yet: snap to the zone under the window's center first.
            if let index = ZoneNavigator.zoneNearest(to: ctx.frame.center, frames: ctx.frames) {
                snap(ctx.window, display: ctx.display, layout: ctx.layout, indices: [index])
            }
            return
        }

        if let next = ZoneNavigator.neighbor(of: box, direction: direction, frames: ctx.frames, excluding: Set(current)) {
            snap(ctx.window, display: ctx.display, layout: ctx.layout, indices: [next])
            return
        }

        let reference = NormRect.normalized(box, in: ctx.display.visibleFrame)
        let settings = model.settings
        if settings.moveAcrossDisplays,
           let other = Displays.display(from: ctx.display, direction: direction, in: model.displays) {
            let otherLayout = model.layout(for: other)
            if let entry = ZoneNavigator.entryZone(direction: direction, zones: otherLayout.zones, reference: reference) {
                snap(ctx.window, display: other, layout: otherLayout, indices: [entry])
                return
            }
        }
        if settings.wrapAroundNavigation,
           let entry = ZoneNavigator.entryZone(direction: direction, zones: ctx.layout.zones, reference: reference),
           [entry] != current {
            snap(ctx.window, display: ctx.display, layout: ctx.layout, indices: [entry])
            return
        }
        beep()
    }

    /// Shortcut: grow the window into the adjacent zone.
    func extendFocused(_ direction: Direction) {
        guard let ctx = focusedContext() else { return beep() }
        var current = currentZones(ctx)
        if current.isEmpty, let index = ZoneNavigator.zoneNearest(to: ctx.frame.center, frames: ctx.frames) {
            current = [index]
        }
        guard !current.isEmpty else { return beep() }
        guard let grown = ZoneNavigator.expand(current, direction: direction, frames: ctx.frames) else {
            // Still snap, so an unsnapped window at least lands in its zone.
            snap(ctx.window, display: ctx.display, layout: ctx.layout, indices: current)
            return beep()
        }
        snap(ctx.window, display: ctx.display, layout: ctx.layout, indices: grown)
    }

    /// Shortcut: span every zone of the layout.
    func fillFocused() {
        guard let ctx = focusedContext(), !ctx.layout.zones.isEmpty else { return beep() }
        snap(ctx.window, display: ctx.display, layout: ctx.layout, indices: Array(ctx.layout.zones.indices))
    }

    /// Shortcut: put the window back where it was before WindowSnap first snapped it.
    func restoreFocused() {
        guard model.accessibilityTrusted, let window = AXWindow.focused() else { return beep() }
        guard let record = records[window.key] else { return beep() }
        window.setFrame(record.originalFrame)
        records[window.key] = nil
    }

    /// Shortcut: next / previous layout on the display under the mouse.
    func cycleLayout(by delta: Int) {
        if model.displays.isEmpty { model.refreshDisplays() }
        guard let display = Displays.display(containing: Displays.mouseLocation, in: model.displays) else { return }
        model.cycleLayout(on: display, by: delta)
        overlay.flash(displayKeys: [display.key])
    }

    private func beep() {
        NSSound.beep()
    }
}

extension Notification.Name {
    static let windowSnapNeedsAccessibility = Notification.Name("WindowSnapNeedsAccessibility")
}
