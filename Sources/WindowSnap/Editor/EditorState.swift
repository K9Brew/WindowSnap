import Foundation
import WindowSnapCore

/// UI state of the layout editor window: selection, preview display, and undo history.
final class EditorState: ObservableObject {
    @Published var selectedLayoutID: UUID? {
        didSet {
            guard oldValue != selectedLayoutID else { return }
            selectedZoneID = nil
            undoStack.removeAll()
            redoStack.removeAll()
        }
    }

    @Published var selectedZoneID: UUID?
    /// Display whose size/aspect the canvas mimics; nil = where the layout is in use.
    @Published var previewDisplayKey: String?
    @Published private(set) var undoStack: [ZoneLayout] = []
    @Published private(set) var redoStack: [ZoneLayout] = []

    /// Shows a layout on screen (display key, nil = all displays).
    var previewOnScreen: ((ZoneLayout, String?) -> Void)?
    /// Flashes the assigned layout of a display.
    var flashDisplay: ((String) -> Void)?

    func select(layoutID: UUID) {
        selectedLayoutID = layoutID
    }

    func recordUndo(_ snapshot: ZoneLayout) {
        undoStack.append(snapshot)
        if undoStack.count > 200 { undoStack.removeFirst(undoStack.count - 200) }
        redoStack.removeAll()
    }

    /// Returns the layout to restore, given the current one (which becomes redoable).
    func undo(current: ZoneLayout) -> ZoneLayout? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    func redo(current: ZoneLayout) -> ZoneLayout? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
