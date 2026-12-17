import Foundation

// MARK: - Zones and layouts

public struct Zone: Codable, Identifiable, Equatable, Hashable {
    public var id: UUID
    public var rect: NormRect

    public init(id: UUID = UUID(), rect: NormRect) {
        self.id = id
        self.rect = rect
    }

    public init(x: Double, y: Double, w: Double, h: Double) {
        self.init(rect: NormRect(x: x, y: y, w: w, h: h))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, default: UUID())
        rect = c.value(.rect, default: NormRect.full).clamped()
    }
}

public struct ZoneLayout: Codable, Identifiable, Equatable, Hashable {
    public var id: UUID
    public var name: String
    /// Zone order is the numbering used by the "snap to zone N" shortcuts.
    public var zones: [Zone]
    /// Gap between neighbouring zones, in points.
    public var spacing: Double
    /// Gap between zones and the display edges, in points.
    public var edgeMargin: Double

    public init(id: UUID = UUID(), name: String, zones: [Zone], spacing: Double = 8, edgeMargin: Double = 8) {
        self.id = id
        self.name = name
        self.zones = zones
        self.spacing = spacing
        self.edgeMargin = edgeMargin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, default: UUID())
        name = c.value(.name, default: "Untitled")
        zones = c.value(.zones, default: [Zone]())
        spacing = min(max(c.value(.spacing, default: 8.0), 0), 200)
        edgeMargin = min(max(c.value(.edgeMargin, default: 8.0), 0), 200)
    }

    /// A copy with fresh layout and zone IDs.
    public func duplicated(name newName: String? = nil) -> ZoneLayout {
        ZoneLayout(name: newName ?? "\(name) Copy",
               zones: zones.map { Zone(rect: $0.rect) },
               spacing: spacing,
               edgeMargin: edgeMargin)
    }
}

// MARK: - Settings enums

public enum ModifierKey: String, Codable, CaseIterable, Identifiable {
    case shift, control, option, command

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .shift: return "⇧"
        case .control: return "⌃"
        case .option: return "⌥"
        case .command: return "⌘"
        }
    }

    public var displayName: String {
        switch self {
        case .shift: return "⇧ Shift"
        case .control: return "⌃ Control"
        case .option: return "⌥ Option"
        case .command: return "⌘ Command"
        }
    }
}

public enum DragActivation: String, Codable, CaseIterable, Identifiable {
    /// Zones appear only while the activation modifier is held during a window drag.
    case holdModifier
    /// Zones appear on every window drag; holding the activation modifier suppresses them.
    case always

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .holdModifier: return "Hold modifier while dragging"
        case .always: return "Always while dragging (modifier suppresses)"
        }
    }
}

/// Base modifier chord for the global keyboard shortcuts. Shift is reserved for "extend".
public enum HotkeyModifierPreset: String, Codable, CaseIterable, Identifiable {
    case controlOption
    case controlOptionCommand
    case optionCommand
    case controlCommand

    public var id: String { rawValue }

    public var keys: [ModifierKey] {
        switch self {
        case .controlOption: return [.control, .option]
        case .controlOptionCommand: return [.control, .option, .command]
        case .optionCommand: return [.option, .command]
        case .controlCommand: return [.control, .command]
        }
    }

    public var symbols: String { keys.map(\.symbol).joined() }
}

// MARK: - Settings

public struct AppSettings: Codable, Equatable {
    public var snappingPaused = false

    // Drag snapping
    public var dragActivation: DragActivation = .holdModifier
    public var activationModifier: ModifierKey = .shift
    /// Held during a drag to span every zone between the first and the current one.
    public var spanModifier: ModifierKey = .control
    /// Within this many points of a shared zone edge, both zones are selected (0 = off).
    public var edgeSpanSensitivity: Double = 20
    /// Clicking the right mouse button during a drag toggles zones on/off. Off by default: the
    /// click also reaches the app under the cursor, which may show a context menu.
    public var rightClickTogglesZones = false
    /// Restore a snapped window's previous size when it is dragged out of its zone.
    public var restoreSizeOnUnsnap = true

    // Overlay appearance
    public var showZonesOnAllDisplays = true
    public var showZoneNumbers = true
    public var showZoneSizes = true
    public var overlayOpacity: Double = 0.45
    /// "#RRGGBB"; empty string means the system accent color.
    public var highlightColorHex: String = ""

    // Keyboard
    public var hotkeysEnabled = true
    public var hotkeyModifiers: HotkeyModifierPreset = .controlOptionCommand
    /// Also match WindowSnap's shortcuts with a keyboard event tap (needs Accessibility). Catches
    /// key events from automation/remapping tools that the system hotkey matcher can miss.
    public var shortcutEventTap = true
    /// Moving past the last zone wraps around (when there is no display in that direction).
    public var wrapAroundNavigation = true
    /// Moving past the last zone continues onto the neighbouring display.
    public var moveAcrossDisplays = true

    // General
    public var excludedBundleIDs: [String] = []

    // Layout editor
    public var editorGridColumns = 24
    public var editorGridRows = 12
    public var editorSnapToGrid = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        snappingPaused = c.value(.snappingPaused, default: d.snappingPaused)
        dragActivation = c.value(.dragActivation, default: d.dragActivation)
        activationModifier = c.value(.activationModifier, default: d.activationModifier)
        spanModifier = c.value(.spanModifier, default: d.spanModifier)
        edgeSpanSensitivity = min(max(c.value(.edgeSpanSensitivity, default: d.edgeSpanSensitivity), 0), 200)
        rightClickTogglesZones = c.value(.rightClickTogglesZones, default: d.rightClickTogglesZones)
        restoreSizeOnUnsnap = c.value(.restoreSizeOnUnsnap, default: d.restoreSizeOnUnsnap)
        showZonesOnAllDisplays = c.value(.showZonesOnAllDisplays, default: d.showZonesOnAllDisplays)
        showZoneNumbers = c.value(.showZoneNumbers, default: d.showZoneNumbers)
        showZoneSizes = c.value(.showZoneSizes, default: d.showZoneSizes)
        overlayOpacity = min(max(c.value(.overlayOpacity, default: d.overlayOpacity), 0.05), 1)
        highlightColorHex = c.value(.highlightColorHex, default: d.highlightColorHex)
        hotkeysEnabled = c.value(.hotkeysEnabled, default: d.hotkeysEnabled)
        hotkeyModifiers = c.value(.hotkeyModifiers, default: d.hotkeyModifiers)
        shortcutEventTap = c.value(.shortcutEventTap, default: d.shortcutEventTap)
        wrapAroundNavigation = c.value(.wrapAroundNavigation, default: d.wrapAroundNavigation)
        moveAcrossDisplays = c.value(.moveAcrossDisplays, default: d.moveAcrossDisplays)
        excludedBundleIDs = c.value(.excludedBundleIDs, default: d.excludedBundleIDs)
        editorGridColumns = min(max(c.value(.editorGridColumns, default: d.editorGridColumns), 1), 96)
        editorGridRows = min(max(c.value(.editorGridRows, default: d.editorGridRows), 1), 96)
        editorSnapToGrid = c.value(.editorSnapToGrid, default: d.editorSnapToGrid)
    }
}

// MARK: - Whole configuration

public struct AppConfig: Codable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    public var layouts: [ZoneLayout]
    /// Display key (stable display UUID) -> layout ID.
    public var displayLayouts: [String: UUID]
    public var settings: AppSettings

    public init(version: Int = AppConfig.currentVersion,
                layouts: [ZoneLayout],
                displayLayouts: [String: UUID] = [:],
                settings: AppSettings = AppSettings()) {
        self.version = version
        self.layouts = layouts
        self.displayLayouts = displayLayouts
        self.settings = settings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.value(.version, default: AppConfig.currentVersion)
        layouts = c.value(.layouts, default: [ZoneLayout]())
        displayLayouts = c.value(.displayLayouts, default: [String: UUID]())
        settings = c.value(.settings, default: AppSettings())
    }

    public static func makeDefault() -> AppConfig {
        AppConfig(layouts: LayoutPresets.all)
    }

    public func layout(id: UUID) -> ZoneLayout? {
        layouts.first { $0.id == id }
    }

    public func layoutIndex(id: UUID) -> Int? {
        layouts.firstIndex { $0.id == id }
    }

    /// The layout used on a display: its explicit assignment, else a default chosen by aspect ratio.
    public func layout(forDisplay key: String, aspectRatio: Double) -> ZoneLayout {
        if let id = displayLayouts[key], let l = layout(id: id) {
            return l
        }
        let preferred = LayoutPresets.defaultLayoutID(forAspectRatio: aspectRatio)
        return layout(id: preferred) ?? layouts.first ?? LayoutPresets.halves
    }

    /// Repairs anything a hand-edited config might have broken.
    public mutating func sanitize() {
        if layouts.isEmpty {
            layouts = LayoutPresets.all
        }
        var seen = Set<UUID>()
        for i in layouts.indices {
            if seen.contains(layouts[i].id) {
                layouts[i].id = UUID()
            }
            seen.insert(layouts[i].id)
            var zoneIDs = Set<UUID>()
            for z in layouts[i].zones.indices {
                layouts[i].zones[z].rect = layouts[i].zones[z].rect.clamped()
                if zoneIDs.contains(layouts[i].zones[z].id) {
                    layouts[i].zones[z].id = UUID()
                }
                zoneIDs.insert(layouts[i].zones[z].id)
            }
            if layouts[i].name.trimmingCharacters(in: .whitespaces).isEmpty {
                layouts[i].name = "Untitled"
            }
        }
        displayLayouts = displayLayouts.filter { seen.contains($0.value) }
        version = AppConfig.currentVersion
    }
}

// MARK: - Tolerant decoding

extension KeyedDecodingContainer {
    /// Decodes `key`, falling back to `defaultValue` when it is missing or malformed, so an
    /// older or hand-edited config never fails to load as a whole.
    func value<T: Decodable>(_ key: Key, default defaultValue: T) -> T {
        guard let decoded = try? decodeIfPresent(T.self, forKey: key) else { return defaultValue }
        return decoded
    }
}
