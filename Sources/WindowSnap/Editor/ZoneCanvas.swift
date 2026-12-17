import AppKit
import SwiftUI
import WindowSnapCore

enum ZonePalette {
    static let colors: [Color] = [.blue, .purple, .orange, .teal, .pink, .green, .indigo, .mint, .red, .cyan, .yellow, .brown]

    static func color(_ index: Int) -> Color {
        colors[((index % colors.count) + colors.count) % colors.count]
    }
}

/// Interactive, to-scale picture of a display where zones are drawn, moved and resized.
///
/// - Drag on empty space: draw a new zone.
/// - Drag a zone: select and move it.
/// - Drag an edge or corner of the selected zone: resize it.
/// - Hold ⌥ while dragging to ignore the snap grid.
struct ZoneCanvas: View {
    @Binding var zones: [Zone]
    @Binding var selectedZoneID: UUID?
    let aspectRatio: CGFloat
    let gridColumns: Int
    let gridRows: Int
    let snapToGrid: Bool
    /// Usable size of the previewed display in points, for the size labels.
    let pixelSize: CGSize
    /// Called once before the first change of each edit gesture (for undo).
    let onWillEdit: () -> Void

    private enum Handle {
        case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight

        var movesLeft: Bool { self == .left || self == .topLeft || self == .bottomLeft }
        var movesRight: Bool { self == .right || self == .topRight || self == .bottomRight }
        var movesTop: Bool { self == .top || self == .topLeft || self == .topRight }
        var movesBottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }

        var cursor: NSCursor {
            switch self {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            default: return .crosshair
            }
        }
    }

    private enum Interaction {
        case create(start: CGPoint)
        case move(id: UUID, original: NormRect, start: CGPoint)
        case resize(id: UUID, handle: Handle, original: NormRect)
    }

    @State private var interaction: Interaction?
    @State private var draft: NormRect?
    @State private var editRecorded = false

    var body: some View {
        GeometryReader { geometry in
            let size = fittedSize(in: geometry.size)
            ZStack {
                Canvas { context, canvasSize in
                    draw(&context, size: canvasSize)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(dragGesture(size: size))
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        cursor(at: point, size: size).set()
                    case .ended:
                        NSCursor.arrow.set()
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    // MARK: - Geometry

    private func fittedSize(in available: CGSize) -> CGSize {
        let aspect = max(aspectRatio, 0.2)
        guard available.width > 0, available.height > 0 else { return .zero }
        if available.width / available.height > aspect {
            return CGSize(width: available.height * aspect, height: available.height)
        }
        return CGSize(width: available.width, height: available.width / aspect)
    }

    private func viewRect(_ rect: NormRect, _ size: CGSize) -> CGRect {
        CGRect(x: rect.x * size.width, y: rect.y * size.height, width: rect.w * size.width, height: rect.h * size.height)
    }

    private func normalized(_ point: CGPoint, _ size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: min(max(point.x / size.width, 0), 1), y: min(max(point.y / size.height, 0), 1))
    }

    private var isSnapping: Bool {
        snapToGrid && !NSEvent.modifierFlags.contains(.option)
    }

    private func snapX(_ value: Double) -> Double {
        isSnapping ? (value * Double(gridColumns)).rounded() / Double(gridColumns) : value
    }

    private func snapY(_ value: Double) -> Double {
        isSnapping ? (value * Double(gridRows)).rounded() / Double(gridRows) : value
    }

    private var minWidth: Double { isSnapping ? 1 / Double(gridColumns) : 0.02 }
    private var minHeight: Double { isSnapping ? 1 / Double(gridRows) : 0.02 }

    private var selectedZone: Zone? {
        selectedZoneID.flatMap { id in zones.first { $0.id == id } }
    }

    /// Smallest zone containing the (normalized) point, matching how drag-snapping picks zones.
    private func zoneIndex(at point: CGPoint) -> Int? {
        ZoneHitTester.zoneIndex(at: point, frames: zones.map { $0.rect.cgRect })
    }

    private func handle(at point: CGPoint, for rect: CGRect) -> Handle? {
        let tolerance: CGFloat = 7
        guard point.x >= rect.minX - tolerance, point.x <= rect.maxX + tolerance,
              point.y >= rect.minY - tolerance, point.y <= rect.maxY + tolerance else { return nil }
        let left = abs(point.x - rect.minX) <= tolerance
        let right = abs(point.x - rect.maxX) <= tolerance
        let top = abs(point.y - rect.minY) <= tolerance
        let bottom = abs(point.y - rect.maxY) <= tolerance
        switch (left, right, top, bottom) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _): return .left
        case (_, true, _, _): return .right
        case (_, _, true, _): return .top
        case (_, _, _, true): return .bottom
        default: return nil
        }
    }

    private func cursor(at point: CGPoint, size: CGSize) -> NSCursor {
        if let selected = selectedZone, let handle = handle(at: point, for: viewRect(selected.rect, size)) {
            return handle.cursor
        }
        if zoneIndex(at: normalized(point, size)) != nil {
            return .openHand
        }
        return .crosshair
    }

    // MARK: - Gesture

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if interaction == nil { begin(at: value.startLocation, size: size) }
                change(to: value.location, from: value.startLocation, size: size)
            }
            .onEnded { value in
                finish(at: value.location, from: value.startLocation, size: size)
            }
    }

    private func begin(at point: CGPoint, size: CGSize) {
        editRecorded = false
        if let selected = selectedZone, let handle = handle(at: point, for: viewRect(selected.rect, size)) {
            interaction = .resize(id: selected.id, handle: handle, original: selected.rect)
            return
        }
        let n = normalized(point, size)
        if let index = zoneIndex(at: n) {
            let zone = zones[index]
            selectedZoneID = zone.id
            interaction = .move(id: zone.id, original: zone.rect, start: n)
            return
        }
        interaction = .create(start: n)
    }

    private func change(to point: CGPoint, from start: CGPoint, size: CGSize) {
        let n = normalized(point, size)
        switch interaction {
        case .create(let origin)?:
            guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
            let x0 = snapX(Double(min(origin.x, n.x))), x1 = snapX(Double(max(origin.x, n.x)))
            let y0 = snapY(Double(min(origin.y, n.y))), y1 = snapY(Double(max(origin.y, n.y)))
            draft = NormRect(x: x0, y: y0, w: max(x1 - x0, 0), h: max(y1 - y0, 0))

        case .move(let id, let original, let origin)?:
            var x = original.x + Double(n.x - origin.x)
            var y = original.y + Double(n.y - origin.y)
            x = min(max(snapX(x), 0), 1 - original.w)
            y = min(max(snapY(y), 0), 1 - original.h)
            update(id: id, to: NormRect(x: x, y: y, w: original.w, h: original.h))

        case .resize(let id, let handle, let original)?:
            var x0 = original.minX, x1 = original.maxX, y0 = original.minY, y1 = original.maxY
            let px = snapX(Double(n.x)), py = snapY(Double(n.y))
            if handle.movesLeft { x0 = min(max(px, 0), x1 - minWidth) }
            if handle.movesRight { x1 = max(min(px, 1), x0 + minWidth) }
            if handle.movesTop { y0 = min(max(py, 0), y1 - minHeight) }
            if handle.movesBottom { y1 = max(min(py, 1), y0 + minHeight) }
            update(id: id, to: NormRect(x: x0, y: y0, w: x1 - x0, h: y1 - y0))

        case nil:
            break
        }
    }

    private func update(id: UUID, to rect: NormRect) {
        guard let index = zones.firstIndex(where: { $0.id == id }) else { return }
        let clamped = rect.clamped()
        guard zones[index].rect != clamped else { return }
        if !editRecorded {
            onWillEdit()
            editRecorded = true
        }
        zones[index].rect = clamped
    }

    private func finish(at point: CGPoint, from start: CGPoint, size: CGSize) {
        defer {
            interaction = nil
            draft = nil
            editRecorded = false
        }
        guard case .create = interaction else { return }
        if let draft, draft.w * Double(size.width) >= 8, draft.h * Double(size.height) >= 8,
           draft.w >= minWidth * 0.99, draft.h >= minHeight * 0.99 {
            onWillEdit()
            let zone = Zone(rect: draft.clamped())
            zones.append(zone)
            selectedZoneID = zone.id
        } else if hypot(point.x - start.x, point.y - start.y) <= 3 {
            selectedZoneID = nil   // plain click on empty space
        }
    }

    // MARK: - Drawing

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        context.fill(Path(roundedRect: bounds, cornerRadius: 10), with: .color(Color(white: 0.13)))

        // Snap grid.
        var grid = Path()
        if gridColumns > 1 {
            for column in 1..<gridColumns {
                let x = size.width * CGFloat(column) / CGFloat(gridColumns)
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
        }
        if gridRows > 1 {
            for row in 1..<gridRows {
                let y = size.height * CGFloat(row) / CGFloat(gridRows)
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        context.stroke(grid, with: .color(.white.opacity(snapToGrid ? 0.08 : 0.04)), lineWidth: 1)

        // Zones, largest first so overlapping smaller zones stay visible on top.
        let order = zones.indices.sorted { zones[$0].rect.area > zones[$1].rect.area }
        for index in order {
            drawZone(&context, index: index, size: size)
        }

        if let selected = selectedZone {
            drawHandles(&context, rect: viewRect(selected.rect, size))
        }

        if let draft {
            let rect = viewRect(draft, size)
            let path = Path(roundedRect: rect.insetBy(dx: 2, dy: 2), cornerRadius: 6)
            context.fill(path, with: .color(.white.opacity(0.12)))
            context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
        }
    }

    private func drawZone(_ context: inout GraphicsContext, index: Int, size: CGSize) {
        let zone = zones[index]
        let rect = viewRect(zone.rect, size).insetBy(dx: 2, dy: 2)
        guard rect.width > 2, rect.height > 2 else { return }
        let isSelected = zone.id == selectedZoneID
        let color = ZonePalette.color(index)
        let path = Path(roundedRect: rect, cornerRadius: 6)
        context.fill(path, with: .color(color.opacity(isSelected ? 0.6 : 0.38)))
        context.stroke(path, with: .color(isSelected ? .white : color.opacity(0.95)), lineWidth: isSelected ? 2.5 : 1.5)

        let numberSize = min(34, max(11, min(rect.width, rect.height) * 0.3))
        let number = Text("\(index + 1)")
            .font(.system(size: numberSize, weight: .bold, design: .rounded))
            .foregroundColor(.white)
        let showDetail = rect.height > 54 && rect.width > 70
        context.draw(number, at: CGPoint(x: rect.midX, y: showDetail ? rect.midY - 9 : rect.midY), anchor: .center)
        if showDetail {
            let width = Int((zone.rect.w * Double(pixelSize.width)).rounded())
            let height = Int((zone.rect.h * Double(pixelSize.height)).rounded())
            let percent = Int((zone.rect.w * 100).rounded())
            let detail = Text("\(width)×\(height) · \(percent)%")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundColor(.white.opacity(0.85))
            context.draw(detail, at: CGPoint(x: rect.midX, y: rect.midY + numberSize * 0.5 + 6), anchor: .center)
        }
    }

    private func drawHandles(_ context: inout GraphicsContext, rect: CGRect) {
        let points = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
        ]
        for point in points {
            let handle = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
            let path = Path(roundedRect: handle, cornerRadius: 2)
            context.fill(path, with: .color(.white))
            context.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
        }
    }
}

/// Small static preview of a layout (sidebar rows, generator).
struct LayoutThumbnail: View {
    let zones: [Zone]

    var body: some View {
        Canvas { context, size in
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3),
                         with: .color(.secondary.opacity(0.18)))
            for (index, zone) in zones.enumerated() {
                let rect = CGRect(x: zone.rect.x * size.width, y: zone.rect.y * size.height,
                                  width: zone.rect.w * size.width, height: zone.rect.h * size.height)
                    .insetBy(dx: 1, dy: 1)
                guard rect.width > 0, rect.height > 0 else { continue }
                let path = Path(roundedRect: rect, cornerRadius: 1.5)
                context.fill(path, with: .color(ZonePalette.color(index).opacity(0.45)))
                context.stroke(path, with: .color(ZonePalette.color(index)), lineWidth: 1)
            }
        }
    }
}
