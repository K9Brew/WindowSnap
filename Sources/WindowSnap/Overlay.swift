import AppKit
import WindowSnapCore

/// Everything one overlay window draws. Equatable so redraws happen only on change.
struct OverlayContent: Equatable {
    struct ZoneItem: Equatable {
        var frame: CGRect          // view-local, top-left origin
        var number: Int
        var sizeText: String
        var highlighted: Bool
    }

    var zones: [ZoneItem] = []
    /// Final window frame when several zones are combined (view-local).
    var spanFrame: CGRect?
    var title: String?
    var subtitle: String?
    var isActiveDisplay = false
    var showNumbers = true
    var showSizes = true
    var opacity: Double = 0.45
    var highlightHex = ""
}

/// Transparent, click-through window covering one display.
final class OverlayWindow: NSPanel {
    let zoneView = ZoneOverlayView()

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]
        animationBehavior = .none
        contentView = zoneView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class ZoneOverlayView: NSView {
    var content = OverlayContent() {
        didSet {
            if content != oldValue { needsDisplay = true }
        }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()

        let accent = NSColor(hex: content.highlightHex) ?? .controlAccentColor
        let opacity = CGFloat(content.opacity)

        // Light dim of the active display improves contrast with busy windows.
        if content.isActiveDisplay {
            NSColor.black.withAlphaComponent(0.12).setFill()
            bounds.fill()
        }

        for zone in content.zones {
            let rect = zone.frame.insetBy(dx: 3, dy: 3)
            guard rect.width > 4, rect.height > 4 else { continue }
            let path = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
            if zone.highlighted {
                accent.withAlphaComponent(opacity).setFill()
                path.fill()
                accent.withAlphaComponent(0.95).setStroke()
                path.lineWidth = 3
            } else {
                NSColor(white: 0.12, alpha: content.isActiveDisplay ? 0.32 : 0.22).setFill()
                path.fill()
                NSColor(white: 1, alpha: content.isActiveDisplay ? 0.7 : 0.45).setStroke()
                path.lineWidth = 1.5
            }
            path.stroke()
            drawLabels(for: zone, in: rect)
        }

        if let span = content.spanFrame {
            let path = NSBezierPath(roundedRect: span.insetBy(dx: 1.5, dy: 1.5), xRadius: 14, yRadius: 14)
            path.lineWidth = 4
            path.setLineDash([14, 8], count: 2, phase: 0)
            NSColor.white.withAlphaComponent(0.95).setStroke()
            path.stroke()
        }

        if let title = content.title {
            drawTitle(title, subtitle: content.subtitle)
        }
    }

    private func drawLabels(for zone: OverlayContent.ZoneItem, in rect: CGRect) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = .zero

        var lines: [NSAttributedString] = []
        if content.showNumbers {
            let size = min(72, max(18, min(rect.width, rect.height) * 0.22))
            lines.append(NSAttributedString(string: "\(zone.number)", attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .bold),
                .foregroundColor: NSColor.white,
                .shadow: shadow,
            ]))
        }
        if content.showSizes, rect.height > 60 {
            lines.append(NSAttributedString(string: zone.sizeText, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.9),
                .shadow: shadow,
            ]))
        }
        guard !lines.isEmpty else { return }

        let sizes = lines.map { $0.size() }
        let totalHeight = sizes.reduce(0) { $0 + $1.height } + CGFloat(lines.count - 1) * 2
        var y = rect.midY - totalHeight / 2
        for (line, size) in zip(lines, sizes) {
            guard size.width < rect.width - 8 else { y += size.height + 2; continue }
            line.draw(at: CGPoint(x: rect.midX - size.width / 2, y: y))
            y += size.height + 2
        }
    }

    private func drawTitle(_ title: String, subtitle: String?) {
        let text = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white,
        ])
        if let subtitle {
            text.append(NSAttributedString(string: "   \(subtitle)", attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.75),
            ]))
        }
        let size = text.size()
        let pill = CGRect(x: bounds.midX - size.width / 2 - 16, y: 14, width: size.width + 32, height: size.height + 12)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        text.draw(at: CGPoint(x: pill.minX + 16, y: pill.minY + 6))
    }
}

/// Owns one overlay window per display: live zone highlighting during drags, and a brief
/// "flash" that shows each display's layout (menu item, shortcut, layout switch).
final class OverlayController {
    private let model: AppModel
    private var windows: [String: OverlayWindow] = [:]
    private var flashWork: DispatchWorkItem?
    private(set) var isShowingDrag = false

    init(model: AppModel) {
        self.model = model
    }

    /// Call when displays change.
    func rebuild() {
        windows.values.forEach { $0.orderOut(nil) }
        windows.removeAll()
        isShowingDrag = false
    }

    private func window(for display: DisplayInfo) -> OverlayWindow {
        let frame = Displays.cocoa(from: display.frame)
        if let existing = windows[display.key] {
            if existing.frame != frame { existing.setFrame(frame, display: false) }
            return existing
        }
        let window = OverlayWindow(frame: frame)
        windows[display.key] = window
        return window
    }

    private func content(for display: DisplayInfo,
                         layout override: ZoneLayout? = nil,
                         highlighted: [Int],
                         active: Bool,
                         title: Bool) -> OverlayContent {
        let layout = override ?? model.layout(for: display)
        let settings = model.settings
        let origin = display.frame.origin
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -origin.x, dy: -origin.y) }

        var content = OverlayContent()
        content.isActiveDisplay = active
        content.showNumbers = settings.showZoneNumbers
        content.showSizes = settings.showZoneSizes
        content.opacity = settings.overlayOpacity
        content.highlightHex = settings.highlightColorHex
        let highlightSet = Set(highlighted)
        content.zones = layout.zones.enumerated().map { index, zone in
            let frame = ZoneMath.windowFrame(for: zone.rect, in: display.visibleFrame,
                                             spacing: layout.spacing, edgeMargin: layout.edgeMargin)
            return OverlayContent.ZoneItem(frame: local(frame),
                                           number: index + 1,
                                           sizeText: "\(Int(frame.width)) × \(Int(frame.height))",
                                           highlighted: highlightSet.contains(index))
        }
        if highlighted.count > 1, let union = ZoneHitTester.boundingBox(of: highlighted, zones: layout.zones) {
            content.spanFrame = local(ZoneMath.windowFrame(for: union, in: display.visibleFrame,
                                                           spacing: layout.spacing, edgeMargin: layout.edgeMargin))
        }
        if title {
            content.title = layout.name
            content.subtitle = display.name
        }
        return content
    }

    // MARK: - Drag overlay

    func showDrag(activeDisplay: DisplayInfo, highlighted: [Int]) {
        cancelFlash()
        isShowingDrag = true
        let showAll = model.settings.showZonesOnAllDisplays
        for display in model.displays {
            let isActive = display.key == activeDisplay.key
            guard showAll || isActive else {
                windows[display.key]?.orderOut(nil)
                continue
            }
            let window = window(for: display)
            window.zoneView.content = content(for: display,
                                              highlighted: isActive ? highlighted : [],
                                              active: isActive,
                                              title: isActive)
            window.alphaValue = 1
            if !window.isVisible { window.orderFrontRegardless() }
        }
    }

    func hideDrag() {
        guard isShowingDrag else { return }
        isShowingDrag = false
        windows.values.forEach { $0.orderOut(nil) }
    }

    // MARK: - Flash

    /// Shows zones (numbered, with the layout name) for a moment. `displayKeys` nil = every
    /// display. `previewLayout` shows that layout instead of each display's assigned one
    /// (used by the editor's "Preview on Screen").
    func flash(displayKeys: [String]? = nil, previewLayout: ZoneLayout? = nil, duration: TimeInterval = 1.4) {
        guard !isShowingDrag else { return }
        cancelFlash()
        if model.displays.isEmpty { model.refreshDisplays() }
        let targets = model.displays.filter { displayKeys?.contains($0.key) ?? true }
        for display in targets {
            let window = window(for: display)
            window.zoneView.content = content(for: display, layout: previewLayout,
                                              highlighted: [], active: true, title: true)
            window.alphaValue = 1
            window.orderFrontRegardless()
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isShowingDrag else { return }
            let shown = targets.compactMap { self.windows[$0.key] }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                shown.forEach { $0.animator().alphaValue = 0 }
            }, completionHandler: { [weak self] in
                guard let self, !self.isShowingDrag else { return }
                shown.forEach { $0.orderOut(nil); $0.alphaValue = 1 }
            })
        }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func cancelFlash() {
        flashWork?.cancel()
        flashWork = nil
    }
}

extension NSColor {
    /// "#RRGGBB" or "RRGGBB"; nil for empty/invalid input.
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255,
                  alpha: 1)
    }

    /// "#RRGGBB" in sRGB, or "" (meaning "system accent") for colors without RGB components.
    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "" }
        let r = Int((c.redComponent * 255).rounded())
        let g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }
}
