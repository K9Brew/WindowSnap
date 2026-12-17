import AppKit
import ApplicationServices
import WindowSnapCore

/// Private but long-stable HIServices call that maps an AX window to its CGWindowID.
/// Used only to recognize the same window across calls; failures fall back to CFHash.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Checks trust; with `prompt`, macOS shows its "allow accessibility" dialog and lists the app
    /// in System Settings › Privacy & Security › Accessibility.
    @discardableResult
    static func checkTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static func openSystemSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        ]
        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}

extension AXUIElement {
    func copyValue(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    func element(_ attribute: String) -> AXUIElement? {
        guard let value = copyValue(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func string(_ attribute: String) -> String? {
        copyValue(attribute) as? String
    }

    func bool(_ attribute: String) -> Bool? {
        copyValue(attribute) as? Bool
    }

    func point(_ attribute: String) -> CGPoint? {
        guard let value = copyValue(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    func size(_ attribute: String) -> CGSize? {
        guard let value = copyValue(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    @discardableResult
    func set(_ attribute: String, _ value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(self, attribute as CFString, value)
    }

    func isSettable(_ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(self, attribute as CFString, &settable) == .success else { return false }
        return settable.boolValue
    }

    var pid: pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(self, &pid) == .success ? pid : nil
    }
}

/// Identity of a window across Accessibility lookups.
struct WindowKey: Hashable {
    let pid: pid_t
    let id: UInt
}

/// A top-level window of some application, controlled through the Accessibility API.
/// All frames are in global Quartz coordinates (top-left origin).
struct AXWindow {
    let element: AXUIElement
    let pid: pid_t

    private static let messagingTimeout: Float = 0.3

    init(element: AXUIElement, pid: pid_t) {
        self.element = element
        self.pid = pid
        AXUIElementSetMessagingTimeout(element, AXWindow.messagingTimeout)
    }

    init?(element: AXUIElement) {
        guard let pid = element.pid else { return nil }
        self.init(element: element, pid: pid)
    }

    var windowID: CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(element, &id) == .success && id != 0 ? id : nil
    }

    var key: WindowKey {
        WindowKey(pid: pid, id: windowID.map { UInt($0) } ?? UInt(CFHash(element)))
    }

    var frame: CGRect? {
        guard let origin = element.point(kAXPositionAttribute),
              let size = element.size(kAXSizeAttribute) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    var isMovable: Bool { element.isSettable(kAXPositionAttribute) }

    var isResizable: Bool { element.isSettable(kAXSizeAttribute) }

    var isFullScreen: Bool { element.bool("AXFullScreen") ?? false }

    var isMinimized: Bool { element.bool(kAXMinimizedAttribute) ?? false }

    var subrole: String? { element.string(kAXSubroleAttribute) }

    var title: String? { element.string(kAXTitleAttribute) }

    var bundleIdentifier: String? {
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    /// Whether WindowSnap should manage this window at all.
    var isSnappable: Bool {
        guard !isFullScreen, !isMinimized, isMovable else { return false }
        // Skip floating palettes, the Dock, Notification Center, etc.
        if let subrole, ["AXSystemDialog", "AXSystemFloatingWindow", "AXUnknown"].contains(subrole) {
            return false
        }
        return true
    }

    func setPosition(_ origin: CGPoint) {
        var point = origin
        if let value = AXValueCreate(.cgPoint, &point) {
            element.set(kAXPositionAttribute, value)
        }
    }

    func setSize(_ size: CGSize) {
        var value = size
        if let axValue = AXValueCreate(.cgSize, &value) {
            element.set(kAXSizeAttribute, axValue)
        }
    }

    /// Moves and resizes the window. Size is applied before and after the move because apps clamp
    /// sizes to the display they are on; "enhanced user interface" (turned on by some assistive
    /// apps) makes many apps animate and ignore frame changes, so it is paused meanwhile.
    func setFrame(_ rect: CGRect) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AXWindow.messagingTimeout)
        let enhancedUI = app.bool("AXEnhancedUserInterface") ?? false
        if enhancedUI { app.set("AXEnhancedUserInterface", kCFBooleanFalse) }
        defer {
            if enhancedUI { app.set("AXEnhancedUserInterface", kCFBooleanTrue) }
        }
        if isResizable { setSize(rect.size) }
        setPosition(rect.origin)
        if isResizable { setSize(rect.size) }
    }

    // MARK: - Lookup

    /// The focused window of the frontmost application.
    static func focused() -> AXWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, messagingTimeout)
        guard let window = axApp.element(kAXFocusedWindowAttribute) ?? axApp.element(kAXMainWindowAttribute) else {
            return nil
        }
        return AXWindow(element: window, pid: app.processIdentifier)
    }

    /// The Accessibility element for a window-server window. Returns nil if the app doesn't
    /// answer within the messaging timeout or doesn't list the window.
    static func with(windowID: CGWindowID, pid: pid_t) -> AXWindow? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        let windows = (app.copyValue(kAXWindowsAttribute) as? [AXUIElement]) ?? []
        return windows.lazy.map { AXWindow(element: $0, pid: pid) }.first { $0.windowID == windowID }
    }

    /// The top-level window under a point (Quartz coordinates), excluding WindowSnap's own windows.
    static func under(_ point: CGPoint) -> AXWindow? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
           let hit,
           let window = windowAncestor(of: hit),
           window.pid != getpid() {
            return window
        }
        return fromWindowList(at: point)
    }

    private static func windowAncestor(of element: AXUIElement) -> AXWindow? {
        var current: AXUIElement? = element
        for _ in 0..<32 {
            guard let node = current else { return nil }
            if node.string(kAXRoleAttribute) == (kAXWindowRole as String) {
                return AXWindow(element: node)
            }
            if let window = node.element(kAXWindowAttribute),
               window.string(kAXRoleAttribute) == (kAXWindowRole as String) {
                return AXWindow(element: window)
            }
            current = node.element(kAXParentAttribute)
        }
        return nil
    }

    /// Fallback for apps whose Accessibility hit-testing is incomplete: find the front-most normal
    /// window at the point via the window server, then match it to one of the app's AX windows.
    private static func fromWindowList(at point: CGPoint) -> AXWindow? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        let ownPID = getpid()
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.contains(point) else { continue }
            // The first window containing the point is the visible one; stop either way.
            guard pid != ownPID else { return nil }
            let windowNumber = info[kCGWindowNumber as String] as? CGWindowID
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, messagingTimeout)
            let windows = (app.copyValue(kAXWindowsAttribute) as? [AXUIElement]) ?? []
            let candidates = windows.map { AXWindow(element: $0, pid: pid) }
            if let windowNumber, let match = candidates.first(where: { $0.windowID == windowNumber }) {
                return match
            }
            return candidates.first { $0.frame.map { $0.isApproximatelyEqual(to: bounds) } ?? false }
        }
        return nil
    }
}
