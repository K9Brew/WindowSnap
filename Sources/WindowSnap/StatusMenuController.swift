import AppKit
import WindowSnapCore

/// The menu-bar icon and its menu (rebuilt each time it opens, so it is always current).
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private unowned let app: AppDelegate

    init(app: AppDelegate) {
        self.app = app
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        updateIcon()
    }

    func updateIcon() {
        let paused = app.model.settings.snappingPaused
        let needsPermission = !app.model.accessibilityTrusted
        let symbol = needsPermission ? "exclamationmark.triangle" : (paused ? "pause.rectangle" : "rectangle.split.3x1")
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "WindowSnap")
            ?? NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "WindowSnap")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = needsPermission
            ? "WindowSnap needs Accessibility access"
            : (paused ? "WindowSnap (paused)" : "WindowSnap")
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        app.model.refreshDisplays()
        menu.removeAllItems()
        let model = app.model

        if !model.accessibilityTrusted {
            menu.addItem(item("Grant Accessibility Access…", #selector(showPermission)))
            menu.addItem(.separator())
        }

        let preset = model.settings.hotkeyModifiers
        let displays = model.displays
        for display in displays {
            let current = model.layout(for: display)
            let header = NSMenuItem(title: "\(display.name) — \(current.name)", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for layout in model.config.layouts {
                let layoutItem = item(layout.name, #selector(selectLayout(_:)))
                layoutItem.representedObject = LayoutChoice(displayKey: display.key, layoutID: layout.id)
                layoutItem.state = layout.id == current.id ? .on : .off
                submenu.addItem(layoutItem)
            }
            submenu.addItem(.separator())
            let editItem = item("Edit “\(current.name)”…", #selector(editLayout(_:)))
            editItem.representedObject = current.id
            submenu.addItem(editItem)
            header.submenu = submenu
            menu.addItem(header)
        }
        if displays.isEmpty {
            let none = NSMenuItem(title: "No displays found", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }

        menu.addItem(.separator())
        let show = item("Show Zones", #selector(showZones))
        show.toolTip = "Shortcut: \(preset.symbols)/"
        menu.addItem(show)
        let pause = item("Pause Snapping", #selector(togglePause))
        pause.state = model.settings.snappingPaused ? .on : .off
        menu.addItem(pause)

        menu.addItem(.separator())
        menu.addItem(item("Edit Layouts…", #selector(openEditor)))
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))

        menu.addItem(.separator())
        menu.addItem(item("Open Config Folder", #selector(openConfigFolder)))
        menu.addItem(item("Reload Config from Disk", #selector(reloadConfig)))

        menu.addItem(.separator())
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let about = NSMenuItem(title: "WindowSnap \(version)", action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)
        menu.addItem(item("Quit WindowSnap", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = true
        return item
    }

    // MARK: - Actions

    private final class LayoutChoice: NSObject {
        let displayKey: String
        let layoutID: UUID
        init(displayKey: String, layoutID: UUID) {
            self.displayKey = displayKey
            self.layoutID = layoutID
        }
    }

    @objc private func selectLayout(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? LayoutChoice else { return }
        app.model.assign(layoutID: choice.layoutID, to: choice.displayKey)
        app.overlay.flash(displayKeys: [choice.displayKey])
    }

    @objc private func editLayout(_ sender: NSMenuItem) {
        app.windows.showEditor(selecting: sender.representedObject as? UUID)
    }

    @objc private func showZones() {
        app.overlay.flash()
    }

    @objc private func togglePause() {
        app.model.config.settings.snappingPaused.toggle()
    }

    @objc private func openEditor() {
        app.windows.showEditor(selecting: nil)
    }

    @objc private func openSettings() {
        app.windows.showSettings()
    }

    @objc private func showPermission() {
        app.windows.showPermission()
    }

    @objc private func openConfigFolder() {
        let folder = app.model.store.url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([app.model.store.url])
    }

    @objc private func reloadConfig() {
        app.reloadConfig()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
