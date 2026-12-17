import AppKit
import SwiftUI
import WindowSnapCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    let onPreview: () -> Void
    let onShowPermission: () -> Void

    var body: some View {
        TabView {
            DraggingSettings()
                .tabItem { Label("Dragging", systemImage: "hand.draw") }
            AppearanceSettings(onPreview: onPreview)
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
            KeyboardSettings()
                .tabItem { Label("Keyboard", systemImage: "keyboard") }
            GeneralSettings(onShowPermission: onShowPermission)
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .padding(16)
        .frame(minWidth: 600, minHeight: 480)
    }
}

// MARK: - Dragging

private struct DraggingSettings: View {
    @EnvironmentObject private var model: AppModel

    private var settings: AppSettings { model.config.settings }

    var body: some View {
        Form {
            Section {
                Picker("Show zones", selection: $model.config.settings.dragActivation) {
                    ForEach(DragActivation.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Activation key", selection: $model.config.settings.activationModifier) {
                    ForEach(ModifierKey.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Span key", selection: $model.config.settings.spanModifier) {
                    ForEach(ModifierKey.allCases) { Text($0.displayName).tag($0) }
                }
                if settings.spanModifier == settings.activationModifier {
                    Text("The span key must differ from the activation key; spanning is off.")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if settings.spanModifier == .option || settings.activationModifier == .option {
                    Text("macOS also uses ⌥ while dragging to show its own tiling. If both appear, pick another key or turn off “Hold ⌥ key while dragging windows to tile” in System Settings › Desktop & Dock.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Drag to snap")
            } footer: {
                Text("Drag a window and \(settings.dragActivation == .holdModifier ? "hold \(settings.activationModifier.displayName)" : "zones appear") to show zones; release over a zone to snap. Hold \(settings.spanModifier.displayName) as well to stretch across every zone from where you pressed it to the current one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Spanning and behaviour") {
                HStack {
                    Slider(value: $model.config.settings.edgeSpanSensitivity, in: 0...60, step: 2) {
                        Text("Edge span distance")
                    }
                    Text(settings.edgeSpanSensitivity == 0 ? "Off" : "\(Int(settings.edgeSpanSensitivity)) pt")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
                Text("Hovering this close to the edge shared by two zones selects both.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Right-click while dragging toggles zones on or off",
                       isOn: $model.config.settings.rightClickTogglesZones)
                Toggle("Restore a snapped window's size when it is dragged out of its zone",
                       isOn: $model.config.settings.restoreSizeOnUnsnap)
                Toggle("Show zones on all displays while dragging",
                       isOn: $model.config.settings.showZonesOnAllDisplays)
                Text("Press Esc during a drag to cancel snapping for that drag.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Diagnostics") {
                if model.recentDragReports.isEmpty {
                    Text("No drags recorded since WindowSnap started.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(model.recentDragReports.enumerated()), id: \.offset) { _, report in
                        Text(report)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Text("The last three presses that moved the pointer or a window, newest first: timings, outcome, and the window server's window number. Kept in memory only, never saved or sent; no app names or window titles.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Appearance

private struct AppearanceSettings: View {
    @EnvironmentObject private var model: AppModel
    let onPreview: () -> Void

    private var useAccent: Binding<Bool> {
        Binding(get: { model.config.settings.highlightColorHex.isEmpty },
                set: { model.config.settings.highlightColorHex = $0 ? "" : "#3B82F6" })
    }

    private var color: Binding<Color> {
        Binding(get: { Color(nsColor: NSColor(hex: model.config.settings.highlightColorHex) ?? .controlAccentColor) },
                set: { model.config.settings.highlightColorHex = NSColor($0).hexString })
    }

    var body: some View {
        Form {
            Section("Zone overlay") {
                Toggle("Show zone numbers", isOn: $model.config.settings.showZoneNumbers)
                Toggle("Show zone sizes", isOn: $model.config.settings.showZoneSizes)
                HStack {
                    Slider(value: $model.config.settings.overlayOpacity, in: 0.1...0.9) {
                        Text("Highlight opacity")
                    }
                    Text("\(Int(model.config.settings.overlayOpacity * 100))%")
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
                Toggle("Use the system accent color", isOn: useAccent)
                ColorPicker("Highlight color", selection: color, supportsOpacity: false)
                    .disabled(useAccent.wrappedValue)
            }
            Section {
                Button("Show Zones Now", action: onPreview)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Keyboard

private struct KeyboardSettings: View {
    @EnvironmentObject private var model: AppModel

    private var tapStatus: String {
        if !model.config.settings.hotkeysEnabled || !model.config.settings.shortcutEventTap {
            return "Off. Shortcuts use the system hotkey matcher only."
        }
        if model.shortcutTapActive {
            return "Active. Also handles key events from automation or remapping tools that the system hotkey matcher misses (for example arrow keys without the function-key flag). Only WindowSnap's own registered shortcuts are intercepted."
        }
        return model.accessibilityTrusted
            ? "Could not start; macOS refused the keyboard event tap."
            : "Waiting for Accessibility access."
    }

    var body: some View {
        Form {
            Section("Shortcuts") {
                Toggle("Enable keyboard shortcuts", isOn: $model.config.settings.hotkeysEnabled)
                Picker("Modifier keys", selection: $model.config.settings.hotkeyModifiers) {
                    ForEach(HotkeyModifierPreset.allCases) { Text($0.symbols).tag($0) }
                }
                .disabled(!model.config.settings.hotkeysEnabled)
                Toggle("Moving past the last zone continues on the next display",
                       isOn: $model.config.settings.moveAcrossDisplays)
                Toggle("Otherwise wrap around to the first zone",
                       isOn: $model.config.settings.wrapAroundNavigation)
                if !model.hotkeyFailures.isEmpty {
                    Text("Already in use by another app, so not registered: \(model.hotkeyFailures.joined(separator: ", ")). Try different modifier keys.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Toggle("Also catch shortcuts with a keyboard event tap",
                       isOn: $model.config.settings.shortcutEventTap)
                    .disabled(!model.config.settings.hotkeysEnabled)
                Text(tapStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Diagnostics") {
                LabeledContent("Last shortcut handled") {
                    Text(model.lastShortcutHandled ?? "none yet")
                        .textSelection(.enabled)
                }
                LabeledContent("Last \(model.config.settings.hotkeyModifiers.symbols) key seen") {
                    Text(model.lastChordKeySeen ?? (model.shortcutTapActive ? "none yet" : "event tap is off"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                Text("Press, or inject, a shortcut and compare. A key that shows up here but not as handled reached WindowSnap with a key code or modifiers that don't match any shortcut. A key that shows up in neither never reached WindowSnap.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Reference") {
                ForEach(HotkeyMap.referenceRows(preset: model.config.settings.hotkeyModifiers), id: \.keys) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.keys)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 170, alignment: .leading)
                        Text(row.action)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject private var model: AppModel
    let onShowPermission: () -> Void

    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var newBundleID = ""
    @State private var confirmReset = false

    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.processIdentifier != getpid() }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        Form {
            Section("Permissions") {
                HStack {
                    Image(systemName: model.accessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.accessibilityTrusted ? .green : .orange)
                    Text(model.accessibilityTrusted ? "Accessibility access granted" : "Accessibility access needed")
                    Spacer()
                    if !model.accessibilityTrusted {
                        Button("Set Up…", action: onShowPermission)
                    }
                }
            }

            Section("Startup") {
                Toggle("Launch WindowSnap at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { enabled in
                        do {
                            try LoginItem.setEnabled(enabled)
                            loginError = LoginItem.needsApproval
                                ? "Approve WindowSnap in System Settings › General › Login Items."
                                : nil
                        } catch {
                            loginError = "Could not change the login item: \(error.localizedDescription) (this only works when running the .app bundle)."
                        }
                        launchAtLogin = LoginItem.isEnabled
                    }))
                if let loginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("Ignored apps") {
                if model.config.settings.excludedBundleIDs.isEmpty {
                    Text("Windows of every app can snap.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.config.settings.excludedBundleIDs, id: \.self) { bundleID in
                    HStack {
                        Text(appName(for: bundleID))
                        Text(bundleID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            model.config.settings.excludedBundleIDs.removeAll { $0 == bundleID }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    Menu("Add Running App") {
                        ForEach(runningApps, id: \.processIdentifier) { app in
                            Button(app.localizedName ?? app.bundleIdentifier ?? "App") {
                                addExclusion(app.bundleIdentifier ?? "")
                            }
                        }
                    }
                    .fixedSize()
                    TextField("or bundle ID", text: $newBundleID)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { addExclusion(newBundleID) }
                    Button("Add") { addExclusion(newBundleID) }
                        .disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            Section("Configuration") {
                HStack {
                    Text(model.store.url.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer()
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.url])
                    }
                }
                if let error = model.lastSaveError {
                    Text("Last save failed: \(error)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Button("Reset Layouts and Settings…", role: .destructive) {
                    confirmReset = true
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset all layouts and settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { model.resetToDefaults() }
        } message: {
            Text("Custom layouts and display assignments are replaced by the built-in ones. Ignored apps are kept.")
        }
        .onAppear { launchAtLogin = LoginItem.isEnabled }
    }

    private func addExclusion(_ raw: String) {
        let bundleID = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty, !model.config.settings.excludedBundleIDs.contains(bundleID) else { return }
        model.config.settings.excludedBundleIDs.append(bundleID)
        newBundleID = ""
    }

    private func appName(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path)
        }
        return bundleID
    }
}

// MARK: - Permission guide

struct PermissionView: View {
    @EnvironmentObject private var model: AppModel
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: model.accessibilityTrusted ? "checkmark.shield.fill" : "hand.raised.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(model.accessibilityTrusted ? .green : .orange)
                Text(model.accessibilityTrusted ? "Accessibility access granted" : "WindowSnap needs Accessibility access")
                    .font(.title2.bold())
            }

            Text("WindowSnap moves and resizes other apps' windows through the macOS Accessibility API. It only reads window positions and sizes; nothing is recorded or sent anywhere.")
                .fixedSize(horizontal: false, vertical: true)

            if model.accessibilityTrusted {
                Text("You're set. Drag any window and hold \(model.config.settings.activationModifier.displayName) to see the zones, or press \(model.config.settings.hotkeyModifiers.symbols)/ to show them.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack {
                    Spacer()
                    Button("Done", action: onClose)
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Click **Open System Settings**.")
                    Text("2. In **Privacy & Security › Accessibility**, switch on **WindowSnap**. If it isn't listed, click **+** and choose WindowSnap.app.")
                    Text("3. Come back here; this window updates by itself.")
                }
                .fixedSize(horizontal: false, vertical: true)
                Text("After rebuilding the app, macOS may keep showing WindowSnap as allowed while still blocking it. If so, select it in that list, remove it with **–**, and add it again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack {
                    Button("Quit WindowSnap") { NSApp.terminate(nil) }
                    Spacer()
                    Button("Open System Settings") { Accessibility.openSystemSettings() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(minWidth: 520, minHeight: 380, alignment: .topLeading)
    }
}
