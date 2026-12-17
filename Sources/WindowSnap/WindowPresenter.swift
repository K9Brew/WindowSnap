import AppKit
import ServiceManagement
import SwiftUI
import WindowSnapCore

/// Opens WindowSnap's own windows (layout editor, settings, permission guide) as AppKit
/// windows hosting SwiftUI views, reusing each window once created.
final class WindowPresenter {
    private let model: AppModel
    private let overlay: OverlayController
    let editorState = EditorState()
    private var editorWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var permissionWindow: NSWindow?

    init(model: AppModel, overlay: OverlayController) {
        self.model = model
        self.overlay = overlay
        editorState.previewOnScreen = { [weak overlay] layout, displayKey in
            overlay?.flash(displayKeys: displayKey.map { [$0] }, previewLayout: layout, duration: 2.0)
        }
        editorState.flashDisplay = { [weak overlay] displayKey in
            overlay?.flash(displayKeys: [displayKey])
        }
    }

    func showEditor(selecting layoutID: UUID?) {
        if let layoutID { editorState.select(layoutID: layoutID) }
        if editorWindow == nil {
            let view = LayoutEditorView(editor: editorState).environmentObject(model)
            editorWindow = makeWindow(title: "WindowSnap — Layouts", rootView: view,
                                      size: NSSize(width: 1200, height: 780),
                                      minSize: NSSize(width: 980, height: 620),
                                      autosaveName: "WindowSnapLayoutEditor")
        }
        present(editorWindow)
    }

    func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(onPreview: { [weak overlay] in overlay?.flash() },
                                    onShowPermission: { [weak self] in self?.showPermission() })
                .environmentObject(model)
            settingsWindow = makeWindow(title: "WindowSnap Settings", rootView: view,
                                        size: NSSize(width: 640, height: 560),
                                        minSize: NSSize(width: 600, height: 480),
                                        autosaveName: "WindowSnapSettings")
        }
        present(settingsWindow)
    }

    func showPermission() {
        if permissionWindow == nil {
            let view = PermissionView(onClose: { [weak self] in self?.permissionWindow?.close() })
                .environmentObject(model)
            permissionWindow = makeWindow(title: "WindowSnap Setup", rootView: view,
                                          size: NSSize(width: 560, height: 430),
                                          minSize: NSSize(width: 520, height: 380),
                                          autosaveName: nil)
        }
        present(permissionWindow)
    }

    private func makeWindow<Content: View>(title: String,
                                           rootView: Content,
                                           size: NSSize,
                                           minSize: NSSize,
                                           autosaveName: String?) -> NSWindow {
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(size)
        window.contentMinSize = minSize
        window.center()
        if let autosaveName {
            window.setFrameAutosaveName(autosaveName)
        }
        return window
    }

    private func present(_ window: NSWindow?) {
        guard let window else { return }
        NSApp.activateForWindow()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

/// Launch-at-login through the modern login-item API (works when running from the .app bundle).
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
