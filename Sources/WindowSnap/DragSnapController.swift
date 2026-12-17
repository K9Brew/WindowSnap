import AppKit
import WindowSnapCore

extension ModifierKey {
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .shift: return .shift
        case .control: return .control
        case .option: return .option
        case .command: return .command
        }
    }
}

/// Watches global mouse events, recognizes when a window is being dragged, shows the zone
/// overlay while the activation rules say so, and snaps the window on release.
///
/// How a drag is recognised:
///
/// 1. **At mouse-down:** the pressed window is the one the window server recorded in the click
///    event, and its starting frame comes from the window server straight away. Nothing at this
///    point waits on the window's own app, which may be busy, for example activating after the
///    click. A slow answer from it would otherwise let a quick drag finish before the starting
///    frame was read, and the move would never be seen.
/// 2. **While the button is held:** the window server's frame is sampled on every drag event,
///    modifier change, right-click or Esc, and on a timer, until the origin moves (a drag) or
///    the size changes (a resize).
/// 3. **Once a drag is recognised:** the window's Accessibility element, needed to snap it, is
///    looked up and retried while the app is busy.
///
/// Right-clicks and Esc count from the press, so they also apply when pressed before the drag
/// is recognised. Global monitors only observe events; nothing is intercepted.
final class DragSnapController {
    private enum Phase { case idle, pending, dragging, ignored }

    private struct Selection: Equatable {
        var displayKey: String
        var indices: [Int]
    }

    private let model: AppModel
    private let engine: SnapEngine
    private let overlay: OverlayController
    private var monitors: [Any] = []

    private var phase: Phase = .idle
    /// The window under the press, from the window server.
    private var pressed: WindowServer.Window?
    private var detector: DragMoveDetector?
    /// The Accessibility element of the pressed window, resolved once a drag is recognised.
    private var window: AXWindow?
    private var pressTime: TimeInterval = 0
    private var pollTimer: Timer?
    private var lastWindowLookup: TimeInterval = 0
    private var rightClickToggled = false
    private var cancelledByEscape = false
    private var zonesActive = false
    private var spanAnchor: Selection?
    private var selection: Selection?
    private var carriedOriginalFrame: CGRect?
    private var trace: DragTrace?

    init(model: AppModel, engine: SnapEngine, overlay: OverlayController) {
        self.model = model
        self.engine = engine
        self.overlay = overlay
    }

    var isRunning: Bool { !monitors.isEmpty }

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                           .rightMouseDown, .flagsChanged, .keyDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event)
        }) {
            monitors.append(monitor)
        }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        reset()
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: - Event handling

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDown(event)
        case .leftMouseDragged:
            mouseDragged(event)
        case .leftMouseUp:
            mouseUp(event)
        case .rightMouseDown:
            rightMouseDown()
        case .flagsChanged:
            if phase == .pending { samplePending() } else if phase == .dragging { update() }
        case .keyDown:
            // Esc: no snap for this press, whether or not the drag has been recognised yet.
            guard event.keyCode == 53, phase == .pending || phase == .dragging else { break }
            cancelledByEscape = true
            trace?.escapePressed = true
            if phase == .dragging { update() } else { samplePending() }
        default:
            break
        }
    }

    private func mouseDown(_ event: NSEvent) {
        reset()
        let current = now
        // Synthetic events may carry no usable timestamp; fall back to the handling time.
        let stamp = event.timestamp > 0 && current - event.timestamp < 5 ? event.timestamp : current
        pressTime = stamp
        let press = event.quartzLocation ?? Displays.mouseLocation
        var newTrace = DragTrace()
        newTrace.handlingDelay = max(0, current - stamp)
        newTrace.pressPoint = press
        trace = newTrace

        guard model.accessibilityTrusted else { return ignore("Accessibility not granted") }
        guard !model.settings.snappingPaused else { return ignore("snapping is paused") }

        // Which window: the one recorded in the click; otherwise the frontmost one at the press.
        var target: WindowServer.Window?
        if let id = event.windowUnderPointer, let found = WindowServer.window(id: id), found.pid != getpid() {
            target = found
            trace?.windowSource = "event"
        } else if let found = WindowServer.window(at: press) {
            target = found
            trace?.windowSource = "point lookup"
        }
        guard let target else { return ignore("no window under the press") }
        trace?.windowID = target.id
        trace?.layer = target.layer
        guard target.layer == 0 else { return ignore("not an app window") }
        if let bundleID = NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier,
           model.settings.excludedBundleIDs.contains(bundleID) {
            return ignore("app is in the ignored list")
        }

        // The starting frame, read now, before anything that could wait on the app.
        pressed = target
        detector = DragMoveDetector(baseline: target.bounds)
        let pointer = WindowServer.pointerLocation
        trace?.travelBeforeBaseline = hypot(pointer.x - press.x, pointer.y - press.y)
        phase = .pending
        schedulePoll()
    }

    private func mouseDragged(_ event: NSEvent) {
        if let point = event.quartzLocation { trace?.noteTravel(to: point) }
        switch phase {
        case .pending:
            samplePending()
        case .dragging:
            resolveWindowIfDue()
            update()
        case .idle, .ignored:
            break
        }
    }

    private func rightMouseDown() {
        guard phase == .pending || phase == .dragging, model.settings.rightClickTogglesZones else { return }
        rightClickToggled.toggle()
        if phase == .pending {
            trace?.rightClicksBeforeRecognition += 1
            samplePending()
        } else {
            trace?.rightClicksAfterRecognition += 1
            update()
        }
    }

    // MARK: - Recognising the drag

    /// Takes one window-server sample of the pressed window while the drag is undecided.
    private func samplePending() {
        guard phase == .pending, let pressed, var detector else { return }
        let frame = WindowServer.window(id: pressed.id)?.bounds
        let state = detector.observe(frame)
        self.detector = detector
        trace?.samples = detector.samples
        trace?.misses = detector.misses
        switch state {
        case .pending:
            break
        case .moving:
            stopPolling()
            trace?.detectedAfter = max(0, now - pressTime)
            phase = .dragging
            dragStarted(currentFrame: frame ?? detector.baseline)
        case .resizing:
            ignore("resize, not a move")
        case .lost:
            ignore("window frame unavailable")
        }
    }

    private func schedulePoll() {
        pollTimer?.invalidate()
        let interval = DragMoveDetector.pollInterval(afterPress: max(0, now - pressTime))
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            guard let self, self.phase == .pending else { return }
            self.samplePending()
            if self.phase == .pending { self.schedulePoll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func ignore(_ reason: String) {
        phase = .ignored
        stopPolling()
        if zonesActive {
            zonesActive = false
            overlay.hideDrag()
        }
        trace?.outcome = "ignored: \(reason)"
    }

    private func dragStarted(currentFrame: CGRect) {
        resolveWindow()
        if let window {
            guard window.isSnappable else {
                return ignore("window can't be snapped (full screen, minimized or a panel)")
            }
            let baseline = detector?.baseline ?? currentFrame
            if let record = engine.validRecord(for: window, currentFrame: baseline) {
                carriedOriginalFrame = record.originalFrame
                if model.settings.restoreSizeOnUnsnap, window.isResizable {
                    restoreSizeDuringDrag(window, currentFrame: currentFrame, originalSize: record.originalFrame.size)
                    engine.forget(window)
                }
            }
        }
        let settings = model.settings
        let held = NSEvent.modifierFlags.contains(settings.activationModifier.flag)
        trace?.activationAtDetection = "\(settings.activationModifier.displayName) \(held ? "held" : "not held") when recognised"
        update()
    }

    /// Looks up the pressed window's Accessibility element. This asks the window's app and may
    /// wait up to the messaging timeout if that app is busy.
    private func resolveWindow() {
        guard window == nil, let pressed else { return }
        let start = now
        lastWindowLookup = start
        window = AXWindow.with(windowID: pressed.id, pid: pressed.pid)
            ?? AXWindow.under(WindowServer.pointerLocation).flatMap { $0.pid == pressed.pid ? $0 : nil }
        trace?.lookupDuration = now - start
        trace?.lookup = window == nil ? "no answer yet" : "found"
    }

    /// Retries the Accessibility lookup during a drag, at most every 200 ms.
    private func resolveWindowIfDue() {
        guard window == nil, pressed != nil, now - lastWindowLookup > 0.2 else { return }
        resolveWindow()
    }

    /// Shrinks/grows the dragged window back to its pre-snap size, keeping the cursor at the same
    /// relative horizontal position on the title bar.
    private func restoreSizeDuringDrag(_ window: AXWindow, currentFrame: CGRect, originalSize: CGSize) {
        guard currentFrame.width > 0,
              !CGSize(width: currentFrame.width, height: currentFrame.height)
                .equalTo(originalSize) else { return }
        let cursor = Displays.mouseLocation
        let fraction = min(max((cursor.x - currentFrame.minX) / currentFrame.width, 0), 1)
        let newX = cursor.x - fraction * originalSize.width
        window.setSize(originalSize)
        window.setPosition(CGPoint(x: newX, y: currentFrame.minY))
    }

    // MARK: - Overlay and snapping

    /// Recomputes whether zones are active and which zones are selected, and updates the overlay.
    private func update() {
        guard phase == .dragging else { return }
        let settings = model.settings
        let flags = NSEvent.modifierFlags
        let active = DragActivationRule.zonesActive(mode: settings.dragActivation,
                                                    activationHeld: flags.contains(settings.activationModifier.flag),
                                                    rightClickToggled: rightClickToggled,
                                                    cancelled: cancelledByEscape,
                                                    paused: settings.snappingPaused)
        guard active else {
            if zonesActive {
                zonesActive = false
                selection = nil
                spanAnchor = nil
                overlay.hideDrag()
            }
            return
        }
        zonesActive = true

        if model.displays.isEmpty { model.refreshDisplays() }
        let point = Displays.mouseLocation
        guard let display = Displays.display(containing: point, in: model.displays) else { return }
        let layout = model.layout(for: display)
        let frames = ZoneMath.rawFrames(for: layout.zones, in: display.visibleFrame)
        var indices = ZoneHitTester.hoverSelection(at: point, frames: frames,
                                                   sensitivity: CGFloat(settings.edgeSpanSensitivity))

        let spanHeld = settings.spanModifier != settings.activationModifier
            && flags.contains(settings.spanModifier.flag)
        if spanHeld {
            if let anchor = spanAnchor, anchor.displayKey == display.key {
                indices = ZoneHitTester.spanSelection(from: anchor.indices, to: indices, frames: frames)
            } else if !indices.isEmpty {
                spanAnchor = Selection(displayKey: display.key, indices: indices)
            }
        } else {
            spanAnchor = nil
        }

        selection = indices.isEmpty ? nil : Selection(displayKey: display.key, indices: indices)
        overlay.showDrag(activeDisplay: display, highlighted: indices)
    }

    private func mouseUp(_ event: NSEvent) {
        if let point = event.quartzLocation { trace?.noteTravel(to: point) }
        // A quick drag can end before any sample saw the window move: sample once more.
        if phase == .pending { samplePending() }
        if phase == .pending { trace?.outcome = "released before the window moved" }
        if phase == .dragging { resolveWindow() }
        trace?.releasedAfter = max(0, now - pressTime)
        defer { reset() }

        guard phase == .dragging else { return }
        guard zonesActive, let selection, let display = model.display(forKey: selection.displayKey) else {
            trace?.outcome = cancelledByEscape ? "cancelled with Esc"
                : zonesActive ? "released with no zone under the pointer"
                : "released with zones hidden"
            return
        }
        guard let window else {
            trace?.outcome = "could not snap: the app did not answer Accessibility requests"
            return
        }
        let zoneNumbers = selection.indices.map { String($0 + 1) }.joined(separator: "+")
        trace?.outcome = "snapped to zone \(zoneNumbers)"
        let layout = model.layout(for: display)
        let original = carriedOriginalFrame ?? detector?.baseline ?? .zero
        // Let the window server finish the drag before resizing the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [engine] in
            engine.snap(window, display: display, layout: layout, indices: selection.indices, originalFrame: original)
        }
    }

    private func reset() {
        stopPolling()
        if zonesActive { overlay.hideDrag() }
        if let trace, trace.isWorthReporting {
            model.recordDragReport(trace.summary)
        }
        trace = nil
        phase = .idle
        pressed = nil
        detector = nil
        window = nil
        rightClickToggled = false
        cancelledByEscape = false
        zonesActive = false
        spanAnchor = nil
        selection = nil
        carriedOriginalFrame = nil
        lastWindowLookup = 0
    }
}
