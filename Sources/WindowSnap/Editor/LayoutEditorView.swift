import AppKit
import SwiftUI
import WindowSnapCore

/// Root of the layout editor window: layout list on the left, the selected layout on the right.
struct LayoutEditorView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var editor: EditorState

    var body: some View {
        HStack(spacing: 0) {
            LayoutSidebar(editor: editor)
                .frame(width: 270)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 980, minHeight: 620)
        .onAppear(perform: ensureSelection)
        .onChange(of: model.config.layouts.map(\.id)) { _ in ensureSelection() }
    }

    @ViewBuilder
    private var detail: some View {
        if let id = editor.selectedLayoutID, model.config.layout(id: id) != nil {
            LayoutDetailView(editor: editor, layoutID: id)
                .id(id)
        } else {
            Text("Select a layout")
                .foregroundStyle(.secondary)
        }
    }

    private func ensureSelection() {
        if let id = editor.selectedLayoutID, model.config.layout(id: id) != nil { return }
        model.refreshDisplays()
        editor.selectedLayoutID = model.displays.first.map { model.layout(for: $0).id }
            ?? model.config.layouts.first?.id
    }
}

// MARK: - Sidebar

struct LayoutSidebar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var editor: EditorState
    @State private var confirmDelete = false

    private var selected: ZoneLayout? {
        editor.selectedLayoutID.flatMap { model.config.layout(id: $0) }
    }

    private var thumbnailAspect: CGFloat {
        CGFloat(model.displays.first?.aspectRatio ?? 32.0 / 9.0)
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $editor.selectedLayoutID) {
                Section("Layouts") {
                    ForEach(model.config.layouts) { layout in
                        LayoutRow(layout: layout,
                                  displayNames: model.displays(using: layout.id).map(\.name),
                                  aspect: thumbnailAspect)
                            .tag(layout.id)
                    }
                    .onMove { source, destination in
                        model.config.layouts.move(fromOffsets: source, toOffset: destination)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            HStack(spacing: 10) {
                addMenu
                Button(action: duplicateSelected) {
                    Image(systemName: "plus.square.on.square")
                }
                .buttonStyle(.borderless)
                .help("Duplicate the selected layout")
                .disabled(selected == nil)

                Button {
                    confirmDelete = true
                } label: {
                    Image(systemName: "minus")
                }
                .buttonStyle(.borderless)
                .help("Delete the selected layout")
                .disabled(selected == nil || model.config.layouts.count <= 1)

                Spacer()
                Text("Drag to reorder")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .confirmationDialog("Delete “\(selected?.name ?? "")”?", isPresented: $confirmDelete) {
            Button("Delete Layout", role: .destructive, action: deleteSelected)
        } message: {
            Text("Displays using this layout switch to their default layout.")
        }
    }

    private var addMenu: some View {
        Menu {
            Button("New Blank Layout") {
                add(ZoneLayout(name: "New Layout", zones: LayoutTemplates.columns([1, 1])))
            }
            Menu("New from Built-in") {
                ForEach(LayoutPresets.all) { preset in
                    Button(preset.name) { add(preset.duplicated(name: preset.name)) }
                }
            }
            Divider()
            Button("Restore Missing Built-in Layouts", action: restoreBuiltIns)
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add a layout")
    }

    private func add(_ layout: ZoneLayout) {
        model.config.layouts.append(layout)
        editor.selectedLayoutID = layout.id
    }

    private func duplicateSelected() {
        guard let selected else { return }
        add(selected.duplicated())
    }

    private func restoreBuiltIns() {
        var config = model.config
        for preset in LayoutPresets.all where config.layout(id: preset.id) == nil {
            config.layouts.append(preset)
        }
        model.config = config
    }

    private func deleteSelected() {
        guard let id = editor.selectedLayoutID, model.config.layouts.count > 1 else { return }
        var config = model.config
        config.layouts.removeAll { $0.id == id }
        config.displayLayouts = config.displayLayouts.filter { $0.value != id }
        model.config = config
        editor.selectedLayoutID = config.layouts.first?.id
    }
}

struct LayoutRow: View {
    let layout: ZoneLayout
    let displayNames: [String]
    let aspect: CGFloat

    var body: some View {
        HStack(spacing: 10) {
            LayoutThumbnail(zones: layout.zones)
                .frame(width: 64, height: max(14, 64 / max(aspect, 0.5)))
            VStack(alignment: .leading, spacing: 2) {
                Text(layout.name)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }

    private var subtitle: String {
        let zones = layout.zones.count == 1 ? "1 zone" : "\(layout.zones.count) zones"
        return displayNames.isEmpty ? zones : "\(zones) · ▶ \(displayNames.joined(separator: ", "))"
    }
}

// MARK: - Detail

struct LayoutDetailView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var editor: EditorState
    let layoutID: UUID
    @State private var showGenerator = false

    private var layout: Binding<ZoneLayout> {
        Binding(
            get: { model.config.layout(id: layoutID) ?? ZoneLayout(id: layoutID, name: "", zones: []) },
            set: { newValue in
                if let index = model.config.layoutIndex(id: layoutID) {
                    model.config.layouts[index] = newValue
                }
            }
        )
    }

    private var current: ZoneLayout { layout.wrappedValue }
    private var settings: AppSettings { model.config.settings }

    private var previewDisplay: DisplayInfo? {
        if let key = editor.previewDisplayKey, let display = model.display(forKey: key) {
            return display
        }
        return model.displays(using: layoutID).first ?? model.displays.first
    }

    private var usableSize: CGSize {
        previewDisplay?.visibleFrame.size ?? CGSize(width: 5120, height: 1415)
    }

    private var selectedIndex: Int? {
        editor.selectedZoneID.flatMap { id in current.zones.firstIndex { $0.id == id } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            toolbar
            ZoneCanvas(zones: layout.zones,
                       selectedZoneID: $editor.selectedZoneID,
                       aspectRatio: usableSize.width / max(usableSize.height, 1),
                       gridColumns: settings.editorGridColumns,
                       gridRows: settings.editorGridRows,
                       snapToGrid: settings.editorSnapToGrid,
                       pixelSize: usableSize,
                       onWillEdit: { editor.recordUndo(current) })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            inspector
        }
        .padding(16)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                TextField("Layout name", text: layout.name)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
                    .frame(maxWidth: 340)
                Spacer()
                if !model.displays.isEmpty {
                    Picker("Canvas size", selection: previewKey) {
                        ForEach(model.displays) { display in
                            Text("\(display.name) · \(display.sizeDescription)").tag(display.key)
                        }
                    }
                    .frame(maxWidth: 360)
                    .help("The canvas uses this display's shape and size")
                }
                useOnDisplayMenu
                Button {
                    editor.previewOnScreen?(current, previewDisplay?.key)
                } label: {
                    Label("Preview", systemImage: "eye")
                }
                .help("Show this layout on the canvas display for two seconds")
            }
            Text(assignmentText)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var previewKey: Binding<String> {
        Binding(get: { previewDisplay?.key ?? "" },
                set: { editor.previewDisplayKey = $0 })
    }

    private var useOnDisplayMenu: some View {
        Menu {
            ForEach(model.displays) { display in
                Button {
                    model.assign(layoutID: layoutID, to: display.key)
                    editor.flashDisplay?(display.key)
                } label: {
                    if model.layout(for: display).id == layoutID {
                        Label(display.name, systemImage: "checkmark")
                    } else {
                        Text(display.name)
                    }
                }
            }
        } label: {
            Label("Use on Display", systemImage: "display")
        }
        .fixedSize()
    }

    private var assignmentText: String {
        let names = model.displays(using: layoutID).map(\.name)
        if names.isEmpty {
            return "Not active on any display. Choose “Use on Display” to apply it."
        }
        return "Active on \(names.joined(separator: ", ")). Changes apply immediately."
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button(action: addZone) {
                Label("Add Zone", systemImage: "plus.rectangle")
            }
            zoneButton("Split Left / Right", "rectangle.split.2x1") { split(vertically: true) }
            zoneButton("Split Top / Bottom", "rectangle.split.1x2") { split(vertically: false) }
            zoneButton("Duplicate Zone", "plus.square.on.square", action: duplicateZone)
            zoneButton("Delete Zone (⌘⌫)", "trash", action: deleteZone)
                .keyboardShortcut(.delete, modifiers: .command)

            Divider().frame(height: 20)

            Button(action: undo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .help("Undo (⌘Z)")
            .keyboardShortcut("z", modifiers: .command)
            .disabled(editor.undoStack.isEmpty)
            Button(action: redo) {
                Image(systemName: "arrow.uturn.forward")
            }
            .help("Redo (⇧⌘Z)")
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(editor.redoStack.isEmpty)

            Divider().frame(height: 20)

            Button {
                showGenerator = true
            } label: {
                Label("Generate…", systemImage: "square.grid.3x2")
            }
            .popover(isPresented: $showGenerator, arrowEdge: .bottom) {
                TemplateGeneratorView { zones in
                    mutate { $0.zones = zones }
                    editor.selectedZoneID = nil
                    showGenerator = false
                }
            }
            Menu {
                Button("Left → Right (columns first)") { mutate { $0.zones = ZoneOrdering.leftToRight($0.zones) } }
                Button("Top → Bottom (rows first)") { mutate { $0.zones = ZoneOrdering.topToBottom($0.zones) } }
            } label: {
                Label("Renumber", systemImage: "list.number")
            }
            .fixedSize()
            .help("Zone numbers are the targets of the \(settings.hotkeyModifiers.symbols)1…9 shortcuts")

            Spacer()

            Toggle("Snap to grid", isOn: $model.config.settings.editorSnapToGrid)
                .toggleStyle(.checkbox)
            Stepper(value: $model.config.settings.editorGridColumns, in: 1...96) {
                Text("\(settings.editorGridColumns) cols").monospacedDigit()
            }
            .disabled(!settings.editorSnapToGrid)
            Stepper(value: $model.config.settings.editorGridRows, in: 1...96) {
                Text("\(settings.editorGridRows) rows").monospacedDigit()
            }
            .disabled(!settings.editorSnapToGrid)
        }
    }

    private func zoneButton(_ help: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .help(help)
        .disabled(selectedIndex == nil)
    }

    // MARK: Inspector

    private var inspector: some View {
        HStack(alignment: .center, spacing: 14) {
            if let index = selectedIndex {
                Text("Zone \(index + 1)")
                    .font(.headline)
                percentField("X", \.x, index)
                percentField("Y", \.y, index)
                percentField("W", \.w, index)
                percentField("H", \.h, index)
                Text(pixelText(index))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("Drag on empty space to draw a zone · drag a zone to move it · drag the selected zone's edges to resize · hold ⌥ to ignore the grid")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            Stepper(value: layout.spacing, in: 0...64, step: 2) {
                Text("Gap \(Int(current.spacing)) pt").monospacedDigit()
            }
            .help("Space between neighbouring zones")
            Stepper(value: layout.edgeMargin, in: 0...64, step: 2) {
                Text("Edge \(Int(current.edgeMargin)) pt").monospacedDigit()
            }
            .help("Space between zones and the display edges")
        }
        .frame(minHeight: 28)
    }

    private func percentField(_ label: String, _ keyPath: WritableKeyPath<NormRect, Double>, _ index: Int) -> some View {
        let binding = Binding<Double>(
            get: { (current.zones[safe: index]?.rect[keyPath: keyPath] ?? 0) * 100 },
            set: { newValue in
                mutate { layout in
                    guard layout.zones.indices.contains(index) else { return }
                    var rect = layout.zones[index].rect
                    rect[keyPath: keyPath] = newValue / 100
                    layout.zones[index].rect = rect.clamped()
                }
            }
        )
        return HStack(spacing: 3) {
            Text(label).foregroundStyle(.secondary)
            TextField(label, value: binding, format: .number.precision(.fractionLength(0...2)))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 62)
            Text("%").foregroundStyle(.secondary)
        }
    }

    private func pixelText(_ index: Int) -> String {
        guard let zone = current.zones[safe: index] else { return "" }
        let width = Int((zone.rect.w * Double(usableSize.width)).rounded())
        let height = Int((zone.rect.h * Double(usableSize.height)).rounded())
        return "≈ \(width) × \(height) pt"
    }

    // MARK: Edits

    /// Applies an undoable change to the layout.
    private func mutate(_ change: (inout ZoneLayout) -> Void) {
        guard let index = model.config.layoutIndex(id: layoutID) else { return }
        var updated = model.config.layouts[index]
        change(&updated)
        guard updated != model.config.layouts[index] else { return }
        editor.recordUndo(model.config.layouts[index])
        model.config.layouts[index] = updated
    }

    private var gridStep: (x: Double, y: Double) {
        (1 / Double(max(settings.editorGridColumns, 1)), 1 / Double(max(settings.editorGridRows, 1)))
    }

    private func addZone() {
        var rect = NormRect(x: 0.375, y: 0.25, w: 0.25, h: 0.5)
        if settings.editorSnapToGrid {
            rect = rect.snapped(columns: settings.editorGridColumns, rows: settings.editorGridRows)
        }
        let zone = Zone(rect: rect)
        mutate { $0.zones.append(zone) }
        editor.selectedZoneID = zone.id
    }

    private func split(vertically: Bool) {
        guard let index = selectedIndex else { return }
        let rect = current.zones[index].rect
        let first: NormRect
        let second: NormRect
        if vertically {
            let half = settings.editorSnapToGrid ? snapped(rect.w / 2, step: gridStep.x) : rect.w / 2
            guard half > 0, half < rect.w else { return NSSound.beep() }
            first = NormRect(x: rect.x, y: rect.y, w: half, h: rect.h)
            second = NormRect(x: rect.x + half, y: rect.y, w: rect.w - half, h: rect.h)
        } else {
            let half = settings.editorSnapToGrid ? snapped(rect.h / 2, step: gridStep.y) : rect.h / 2
            guard half > 0, half < rect.h else { return NSSound.beep() }
            first = NormRect(x: rect.x, y: rect.y, w: rect.w, h: half)
            second = NormRect(x: rect.x, y: rect.y + half, w: rect.w, h: rect.h - half)
        }
        mutate { layout in
            layout.zones[index].rect = first
            layout.zones.insert(Zone(rect: second), at: index + 1)
        }
    }

    private func snapped(_ value: Double, step: Double) -> Double {
        guard step > 0 else { return value }
        return max(step, (value / step).rounded() * step)
    }

    private func duplicateZone() {
        guard let index = selectedIndex else { return }
        let rect = current.zones[index].rect
        let offset = NormRect(x: min(rect.x + gridStep.x, 1 - rect.w), y: min(rect.y + gridStep.y, 1 - rect.h),
                              w: rect.w, h: rect.h)
        let zone = Zone(rect: offset.clamped())
        mutate { $0.zones.insert(zone, at: index + 1) }
        editor.selectedZoneID = zone.id
    }

    private func deleteZone() {
        guard let index = selectedIndex else { return }
        mutate { $0.zones.remove(at: index) }
        editor.selectedZoneID = nil
    }

    private func undo() {
        guard let previous = editor.undo(current: current),
              let index = model.config.layoutIndex(id: layoutID) else { return }
        model.config.layouts[index] = previous
        dropStaleSelection()
    }

    private func redo() {
        guard let next = editor.redo(current: current),
              let index = model.config.layoutIndex(id: layoutID) else { return }
        model.config.layouts[index] = next
        dropStaleSelection()
    }

    private func dropStaleSelection() {
        if let id = editor.selectedZoneID, !current.zones.contains(where: { $0.id == id }) {
            editor.selectedZoneID = nil
        }
    }
}

// MARK: - Template generator

struct TemplateGeneratorView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case columns = "Columns"
        case rows = "Rows"
        case grid = "Grid"
        case stacks = "Columns + stacks"

        var id: String { rawValue }
    }

    let apply: ([Zone]) -> Void

    @State private var kind: Kind = .columns
    @State private var ratioText = "1:2:1"
    @State private var gridColumns = 3
    @State private var gridRows = 2
    @State private var stacksText = "2, 1, 2"

    private let quickRatios = ["1:1", "1:1:1", "1:2:1", "1:3:1", "2:1:1", "1:1:2", "1:1:1:1", "1:2:2:1"]

    private var generated: [Zone]? {
        switch kind {
        case .columns:
            return LayoutTemplates.parseRatios(ratioText).map { LayoutTemplates.columns($0) }
        case .rows:
            return LayoutTemplates.parseRatios(ratioText).map { LayoutTemplates.rows($0) }
        case .grid:
            return LayoutTemplates.grid(columns: gridColumns, rows: gridRows)
        case .stacks:
            guard let ratios = LayoutTemplates.parseRatios(ratioText),
                  let stacks = LayoutTemplates.parseRatios(stacksText) else { return nil }
            let counts = stacks.map { max(1, min(12, Int($0.rounded()))) }
            return LayoutTemplates.columns(ratios, stacks: counts)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Generate zones")
                .font(.headline)
            Picker("Type", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch kind {
            case .columns, .rows, .stacks:
                TextField("Ratios", text: $ratioText)
                    .textFieldStyle(.roundedBorder)
                Text(kind == .rows ? "Relative heights, top to bottom. 1:2:1 = 25% / 50% / 25%."
                                   : "Relative widths, left to right. 1:2:1 = 25% / 50% / 25%.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(quickRatios, id: \.self) { ratio in
                        Button(ratio) { ratioText = ratio }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                if kind == .stacks {
                    TextField("Rows per column", text: $stacksText)
                        .textFieldStyle(.roundedBorder)
                    Text("Rows in each column, e.g. 2, 1, 2 splits the outer columns in half.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .grid:
                Stepper("Columns: \(gridColumns)", value: $gridColumns, in: 1...12)
                Stepper("Rows: \(gridRows)", value: $gridRows, in: 1...8)
            }

            LayoutThumbnail(zones: generated ?? [])
                .frame(width: 320, height: 90)

            HStack {
                if generated == nil {
                    Text("Enter positive numbers separated by : , or spaces.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Spacer()
                Button("Replace Zones") {
                    if let generated { apply(generated) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(generated == nil)
            }
        }
        .padding(16)
        .frame(width: 360)
    }
}
