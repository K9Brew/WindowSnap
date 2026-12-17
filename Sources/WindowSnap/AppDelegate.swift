import AppKit
import Combine
import WindowSnapCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private(set) lazy var overlay = OverlayController(model: model)
    private(set) lazy var engine = SnapEngine(model: model, overlay: overlay)
    private(set) lazy var windows = WindowPresenter(model: model, overlay: overlay)
    private lazy var dragController = DragSnapController(model: model, engine: engine, overlay: overlay)
    private let hotkeys = HotKeyCenter()
    private var statusMenu: StatusMenuController?
    private var trustTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var appliedHotkeyState: (enabled: Bool, preset: HotkeyModifierPreset)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()

        if let warning = model.load() {
            showAlert(title: "WindowSnap configuration", message: warning)
        }
        model.accessibilityTrusted = Accessibility.isTrusted
        statusMenu = StatusMenuController(app: self)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.model.refreshDisplays()
            self?.overlay.rebuild()
        }
        NotificationCenter.default.addObserver(forName: .windowSnapNeedsAccessibility,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.windows.showPermission()
        }

        // $config emits before the property changes, so react on the next main-queue turn.
        model.$config
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.configDidChange() }
            .store(in: &cancellables)

        hotkeys.onTrigger = { [weak self] label, source in
            let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
            self?.model.lastShortcutHandled = "\(label) via \(source.rawValue) at \(time)"
        }
        hotkeys.onChordKey = { [weak self] text in
            self?.model.lastChordKeySeen = text
        }

        if model.accessibilityTrusted {
            dragController.start()
        } else {
            Accessibility.checkTrusted(prompt: true)
            windows.showPermission()
        }
        startTrustMonitor()
        applyHotkeys()
        updateShortcutTap()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.saveNow()
        hotkeys.stopEventTap()
        hotkeys.unregisterAll()
        dragController.stop()
    }

    /// Launching the app again while it runs (Finder, Spotlight) opens the layout editor.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windows.showEditor(selecting: nil)
        return true
    }

    func reloadConfig() {
        if let warning = model.load() {
            showAlert(title: "WindowSnap configuration", message: warning)
        }
        appliedHotkeyState = nil
        applyHotkeys()
        overlay.flash()
    }

    // MARK: - State changes

    private func configDidChange() {
        applyHotkeys()
        updateShortcutTap()
        statusMenu?.updateIcon()
    }

    /// Runs the event-tap shortcut path when shortcuts and the setting are on and Accessibility
    /// is granted (macOS refuses the tap otherwise).
    private func updateShortcutTap() {
        let settings = model.settings
        let wanted = model.accessibilityTrusted && settings.hotkeysEnabled && settings.shortcutEventTap
        if wanted, !hotkeys.isEventTapActive {
            hotkeys.startEventTap()
        } else if !wanted, hotkeys.isEventTapActive {
            hotkeys.stopEventTap()
        }
        if model.shortcutTapActive != hotkeys.isEventTapActive {
            model.shortcutTapActive = hotkeys.isEventTapActive
        }
    }

    /// Accessibility can be granted or revoked at any time, so poll the (cheap) trust check.
    private func startTrustMonitor() {
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.checkTrust()
        }
    }

    private func checkTrust() {
        let trusted = Accessibility.isTrusted
        guard trusted != model.accessibilityTrusted else { return }
        model.accessibilityTrusted = trusted
        if trusted {
            dragController.start()
        } else {
            dragController.stop()
        }
        updateShortcutTap()
        statusMenu?.updateIcon()
    }

    private func applyHotkeys() {
        let settings = model.settings
        let state = (enabled: settings.hotkeysEnabled, preset: settings.hotkeyModifiers)
        if let applied = appliedHotkeyState, applied == state { return }
        appliedHotkeyState = state

        guard settings.hotkeysEnabled else {
            hotkeys.unregisterAll()
            model.hotkeyFailures = []
            return
        }
        let bindings = HotkeyMap.specs.map { spec in
            HotKeyCenter.Binding(keyCode: UInt32(spec.keyCode),
                                 modifiers: HotkeyMap.carbonModifiers(settings.hotkeyModifiers, shift: spec.withShift),
                                 label: HotkeyMap.label(for: spec, preset: settings.hotkeyModifiers),
                                 action: { [weak self] in self?.perform(spec.action) })
        }
        model.hotkeyFailures = hotkeys.register(bindings)
    }

    private func perform(_ action: HotkeyAction) {
        switch action {
        case .zone(let number): engine.snapFocused(toZone: number)
        case .move(let direction): engine.moveFocused(direction)
        case .extend(let direction): engine.extendFocused(direction)
        case .fill: engine.fillFocused()
        case .restore: engine.restoreFocused()
        case .nextLayout: engine.cycleLayout(by: 1)
        case .previousLayout: engine.cycleLayout(by: -1)
        case .showZones: overlay.flash()
        }
    }

    // MARK: - Helpers

    /// A minimal main menu so text editing shortcuts (copy/paste/select all) and ⌘W work
    /// in WindowSnap's own windows; the menu bar itself is hidden for menu-bar apps.
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit WindowSnap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }

    private func showAlert(title: String, message: String) {
        NSApp.activateForWindow()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}

extension NSApplication {
    /// Brings this menu-bar app forward so a window can take focus.
    func activateForWindow() {
        if #available(macOS 14.0, *) {
            activate()
        } else {
            activate(ignoringOtherApps: true)
        }
    }
}
