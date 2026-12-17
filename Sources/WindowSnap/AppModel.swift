import AppKit
import Combine
import WindowSnapCore

/// Shared app state: the persisted configuration plus live display / permission status.
/// Edits made anywhere (editor, settings, menu) go through `config` and are saved automatically.
final class AppModel: ObservableObject {
    @Published var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            scheduleSave()
        }
    }

    @Published private(set) var displays: [DisplayInfo] = []
    @Published var accessibilityTrusted = false
    /// Shortcuts that macOS refused to register (usually taken by another app).
    @Published var hotkeyFailures: [String] = []
    /// Whether the keyboard event tap (second shortcut path) is running.
    @Published var shortcutTapActive = false
    /// Diagnostics shown in Settings › Keyboard: the last shortcut handled and how, and the
    /// last chord key-down the event tap saw (matched or not).
    @Published var lastShortcutHandled: String?
    @Published var lastChordKeySeen: String?
    /// Settings › Dragging › Diagnostics: the last three window drags, newest first. Memory only.
    @Published private(set) var recentDragReports: [String] = []

    func recordDragReport(_ report: String) {
        recentDragReports.insert(report, at: 0)
        if recentDragReports.count > 3 { recentDragReports.removeLast(recentDragReports.count - 3) }
    }
    @Published var lastSaveError: String?

    let store: ConfigStore
    private var pendingSave: DispatchWorkItem?

    init(store: ConfigStore = ConfigStore()) {
        self.store = store
        self.config = .makeDefault()
    }

    var settings: AppSettings { config.settings }

    /// Loads the config from disk; returns a warning if the file was unreadable.
    func load() -> String? {
        let result = store.load()
        config = result.config
        pendingSave?.cancel()
        refreshDisplays()
        // Write the file on first launch (so it can be found and hand-edited) and after recovery.
        if result.warning != nil || !FileManager.default.fileExists(atPath: store.url.path) {
            saveNow()
        }
        return result.warning
    }

    func refreshDisplays() {
        displays = Displays.current()
    }

    func display(forKey key: String) -> DisplayInfo? {
        displays.first { $0.key == key }
    }

    func layout(for display: DisplayInfo) -> ZoneLayout {
        config.layout(forDisplay: display.key, aspectRatio: display.aspectRatio)
    }

    func assign(layoutID: UUID, to displayKey: String) {
        config.displayLayouts[displayKey] = layoutID
    }

    /// Displays currently using a layout (explicitly or by default).
    func displays(using layoutID: UUID) -> [DisplayInfo] {
        displays.filter { layout(for: $0).id == layoutID }
    }

    /// Steps the layout of `display` through the layout list.
    @discardableResult
    func cycleLayout(on display: DisplayInfo, by delta: Int) -> ZoneLayout? {
        let layouts = config.layouts
        guard !layouts.isEmpty else { return nil }
        let current = layout(for: display)
        let index = layouts.firstIndex { $0.id == current.id } ?? 0
        let next = layouts[((index + delta) % layouts.count + layouts.count) % layouts.count]
        assign(layoutID: next.id, to: display.key)
        return next
    }

    func resetToDefaults() {
        let keepExclusions = config.settings.excludedBundleIDs
        config = .makeDefault()
        config.settings.excludedBundleIDs = keepExclusions
        saveNow()
    }

    // MARK: - Persistence

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try store.save(config)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
            NSLog("WindowSnap: failed to save config: \(error.localizedDescription)")
        }
    }
}
