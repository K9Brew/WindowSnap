import Foundation

/// Generators for common zone arrangements, used by the presets and the editor's template tools.
public enum LayoutTemplates {
    /// Side-by-side columns with relative widths, e.g. [1, 2, 1] for 25% / 50% / 25%.
    public static func columns(_ ratios: [Double]) -> [Zone] {
        slices(ratios).map { Zone(x: $0.start, y: 0, w: $0.length, h: 1) }
    }

    /// Stacked rows with relative heights.
    public static func rows(_ ratios: [Double]) -> [Zone] {
        slices(ratios).map { Zone(x: 0, y: $0.start, w: 1, h: $0.length) }
    }

    /// A uniform grid, numbered row by row (left to right, then top to bottom).
    public static func grid(columns: Int, rows: Int) -> [Zone] {
        let c = max(1, min(columns, 24))
        let r = max(1, min(rows, 24))
        var zones: [Zone] = []
        for row in 0..<r {
            for col in 0..<c {
                zones.append(Zone(x: Double(col) / Double(c),
                                  y: Double(row) / Double(r),
                                  w: 1 / Double(c),
                                  h: 1 / Double(r)))
            }
        }
        return zones
    }

    /// Columns where some columns are split into stacked rows.
    /// `stacks[i]` is the number of rows in column i (1 = a single full-height zone).
    public static func columns(_ ratios: [Double], stacks: [Int]) -> [Zone] {
        let cols = slices(ratios)
        var zones: [Zone] = []
        for (i, col) in cols.enumerated() {
            let n = max(1, i < stacks.count ? stacks[i] : 1)
            for row in 0..<n {
                zones.append(Zone(x: col.start, y: Double(row) / Double(n), w: col.length, h: 1 / Double(n)))
            }
        }
        return zones
    }

    /// Parses ratio text like "1:2:1", "25 50 25" or "2, 3, 2". Returns nil for invalid input.
    public static func parseRatios(_ text: String) -> [Double]? {
        let parts = text
            .split(whereSeparator: { ":, /|;\t".contains($0) })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty, parts.count <= 24 else { return nil }
        var values: [Double] = []
        for p in parts {
            let cleaned = p.hasSuffix("%") ? String(p.dropLast()) : p
            guard let v = Double(cleaned), v.isFinite, v > 0 else { return nil }
            values.append(v)
        }
        return values
    }

    private static func slices(_ ratios: [Double]) -> [(start: Double, length: Double)] {
        let valid = ratios.filter { $0.isFinite && $0 > 0 }
        let parts = valid.isEmpty ? [1.0] : valid
        let total = parts.reduce(0, +)
        var result: [(Double, Double)] = []
        var start = 0.0
        for (i, r) in parts.enumerated() {
            // Last slice absorbs rounding error so the slices always reach exactly 1.
            let length = i == parts.count - 1 ? 1 - start : r / total
            result.append((start, length))
            start += length
        }
        return result
    }
}

/// Built-in layouts seeded into a fresh config. They have fixed IDs so default display
/// assignments can refer to them; once seeded they are ordinary editable layouts.
public enum LayoutPresets {
    private static func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "57A9D5E0-0000-4000-8000-%012X", n))!
    }

    public static let halvesID = id(1)
    public static let thirdsID = id(2)
    public static let quartersID = id(3)
    public static let priorityCenterID = id(4)
    public static let wideCenterID = id(5)
    public static let focusLeftID = id(6)
    public static let focusRightID = id(7)
    public static let centerStacksID = id(8)
    public static let grid3x2ID = id(9)
    public static let grid4x2ID = id(10)
    public static let grid2x2ID = id(11)

    public static var halves: ZoneLayout {
        ZoneLayout(id: halvesID, name: "Halves", zones: LayoutTemplates.columns([1, 1]))
    }

    public static var all: [ZoneLayout] {
        [
            ZoneLayout(id:priorityCenterID, name: "Priority Center 1·2·1", zones: LayoutTemplates.columns([1, 2, 1])),
            ZoneLayout(id:thirdsID, name: "Thirds", zones: LayoutTemplates.columns([1, 1, 1])),
            ZoneLayout(id:quartersID, name: "Quarters", zones: LayoutTemplates.columns([1, 1, 1, 1])),
            ZoneLayout(id:wideCenterID, name: "Wide Center 1·3·1", zones: LayoutTemplates.columns([1, 3, 1])),
            ZoneLayout(id:centerStacksID, name: "Center + Side Stacks",
                   zones: LayoutTemplates.columns([1, 2, 1], stacks: [2, 1, 2])),
            ZoneLayout(id:focusLeftID, name: "Focus Left 2·1·1", zones: LayoutTemplates.columns([2, 1, 1])),
            ZoneLayout(id:focusRightID, name: "Focus Right 1·1·2", zones: LayoutTemplates.columns([1, 1, 2])),
            ZoneLayout(id:grid3x2ID, name: "Grid 3×2", zones: LayoutTemplates.grid(columns: 3, rows: 2)),
            ZoneLayout(id:grid4x2ID, name: "Grid 4×2", zones: LayoutTemplates.grid(columns: 4, rows: 2)),
            halves,
            ZoneLayout(id:grid2x2ID, name: "Grid 2×2", zones: LayoutTemplates.grid(columns: 2, rows: 2)),
        ]
    }

    /// Default for a display with no explicit assignment: super-ultrawide (32:9) gets the
    /// 25/50/25 priority layout, ultrawide (21:9) thirds, everything else halves.
    public static func defaultLayoutID(forAspectRatio aspect: Double) -> UUID {
        if aspect >= 3.0 { return priorityCenterID }
        if aspect >= 2.1 { return thirdsID }
        return halvesID
    }
}

/// Reordering helpers; zone order defines the numbers used by the keyboard shortcuts.
public enum ZoneOrdering {
    /// Column-major: left to right, then top to bottom within a column. Suits ultrawide layouts.
    public static func leftToRight(_ zones: [Zone]) -> [Zone] {
        zones.sorted { a, b in
            let ax = (a.rect.minX * 1000).rounded(), bx = (b.rect.minX * 1000).rounded()
            if ax != bx { return ax < bx }
            return a.rect.minY < b.rect.minY
        }
    }

    /// Row-major: top to bottom, then left to right within a row.
    public static func topToBottom(_ zones: [Zone]) -> [Zone] {
        zones.sorted { a, b in
            let ay = (a.rect.minY * 1000).rounded(), by = (b.rect.minY * 1000).rounded()
            if ay != by { return ay < by }
            return a.rect.minX < b.rect.minX
        }
    }
}
