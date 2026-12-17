import CoreGraphics
import Foundation

/// Decides which zones a dragged window would snap to. All frames here are raw (gap-free)
/// zone frames in one coordinate space; points are in that same space.
public enum ZoneHitTester {
    /// The zone under `point`. When zones overlap, the smallest one wins, so a small zone
    /// placed on top of a large one stays reachable.
    public static func zoneIndex(at point: CGPoint, frames: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (i, f) in frames.enumerated() where f.contains(point) {
            if best == nil || f.area < best!.area {
                best = (i, f.area)
            }
        }
        return best?.index
    }

    /// Zones selected by hovering at `point`: the zone under the cursor plus any neighbour whose
    /// edge is within `sensitivity` points, so hovering on a shared edge spans both zones.
    /// If the cursor is in no zone (a gap), the nearest zone within `sensitivity` is used.
    public static func hoverSelection(at point: CGPoint, frames: [CGRect], sensitivity: CGFloat) -> [Int] {
        guard !frames.isEmpty else { return [] }
        let primary: Int
        if let hit = zoneIndex(at: point, frames: frames) {
            primary = hit
        } else {
            let nearest = frames.enumerated()
                .map { (index: $0.offset, distance: $0.element.distance(to: point)) }
                .min { $0.distance < $1.distance }
            guard let n = nearest, sensitivity > 0, n.distance <= sensitivity else { return [] }
            primary = n.index
        }
        guard sensitivity > 0 else { return [primary] }

        let primaryFrame = frames[primary]
        var picked = [primary]
        for (i, f) in frames.enumerated() where i != primary {
            // Only neighbours: not overlapping the primary zone, but close to the cursor.
            guard f.overlapArea(with: primaryFrame) < 1 else { continue }
            if f.distance(to: point) <= sensitivity {
                picked.append(i)
            }
        }
        guard picked.count > 1 else { return picked }
        return covering(boundingBox(of: picked, frames: frames), frames: frames)
    }

    /// Every zone needed to cover the rectangle spanned by the `anchor` and `current` selections
    /// (FancyZones-style multi-zone drag).
    public static func spanSelection(from anchor: [Int], to current: [Int], frames: [CGRect]) -> [Int] {
        let all = anchor + current
        guard !all.isEmpty else { return [] }
        return covering(boundingBox(of: all, frames: frames), frames: frames)
    }

    /// Zones lying at least `threshold` (fraction of their own area) inside `rect`, in index order.
    public static func covering(_ rect: CGRect?, frames: [CGRect], threshold: CGFloat = 0.5) -> [Int] {
        guard let rect, !rect.isNull else { return [] }
        return frames.enumerated().compactMap { i, f in
            guard f.area > 0 else { return nil }
            return f.overlapArea(with: rect) >= threshold * f.area ? i : nil
        }
    }

    /// Bounding box of the given zones, or nil for an empty/invalid selection.
    public static func boundingBox(of indices: [Int], frames: [CGRect]) -> CGRect? {
        let valid = indices.filter { frames.indices.contains($0) }
        guard let first = valid.first else { return nil }
        return valid.dropFirst().reduce(frames[first]) { $0.union(frames[$1]) }
    }

    /// Bounding box of the given zones in normalized layout space.
    public static func boundingBox(of indices: [Int], zones: [Zone]) -> NormRect? {
        let valid = indices.filter { zones.indices.contains($0) }
        guard let first = valid.first else { return nil }
        return valid.dropFirst().reduce(zones[first].rect) { $0.union(zones[$1].rect) }
    }
}

public enum Direction: String, CaseIterable, Codable {
    case left, right, up, down

    public var opposite: Direction {
        switch self {
        case .left: return .right
        case .right: return .left
        case .up: return .down
        case .down: return .up
        }
    }

    public var isHorizontal: Bool { self == .left || self == .right }
}

/// Keyboard navigation between zones. Coordinates are top-left origin (y grows downward).
public enum ZoneNavigator {
    /// The zone(s) a window currently occupies, or [] if it is not sitting in a zone.
    /// Recognizes windows spanning several zones.
    public static func occupiedZones(windowFrame: CGRect, frames: [CGRect], tolerance: CGFloat = 0.82) -> [Int] {
        guard windowFrame.area > 0 else { return [] }
        let covered = ZoneHitTester.covering(windowFrame, frames: frames, threshold: 0.8)
        if let box = ZoneHitTester.boundingBox(of: covered, frames: frames),
           box.iou(with: windowFrame) >= tolerance {
            return covered
        }
        let best = frames.enumerated().max { $0.element.iou(with: windowFrame) < $1.element.iou(with: windowFrame) }
        if let best, best.element.iou(with: windowFrame) >= 0.6 {
            return [best.offset]
        }
        return []
    }

    /// The zone containing (or nearest to) `point`.
    public static func zoneNearest(to point: CGPoint, frames: [CGRect]) -> Int? {
        if let hit = ZoneHitTester.zoneIndex(at: point, frames: frames) { return hit }
        return frames.enumerated().min { $0.element.distance(to: point) < $1.element.distance(to: point) }?.offset
    }

    /// The closest zone beyond `rect` in `direction`. Zones that overlap `rect` on the
    /// perpendicular axis are preferred; then the smallest gap, then the best alignment.
    /// `epsilon` is the comparison slack in the frames' units (1 for points, ~0.001 for normalized).
    public static func neighbor(of rect: CGRect,
                                direction: Direction,
                                frames: [CGRect],
                                excluding: Set<Int> = [],
                                epsilon: CGFloat = 1) -> Int? {
        typealias Key = (Int, CGFloat, CGFloat, CGFloat)
        var best: (key: Key, index: Int)?

        for (i, f) in frames.enumerated() where !excluding.contains(i) {
            let beyond: Bool
            let gap: CGFloat
            let overlap: CGFloat
            let perpendicular: CGFloat
            let along: CGFloat
            switch direction {
            case .right:
                beyond = f.midX > rect.midX + epsilon && f.minX >= rect.minX + epsilon
                gap = max(0, f.minX - rect.maxX)
                overlap = min(f.maxY, rect.maxY) - max(f.minY, rect.minY)
                perpendicular = abs(f.midY - rect.midY)
                along = f.midX - rect.midX
            case .left:
                beyond = f.midX < rect.midX - epsilon && f.maxX <= rect.maxX - epsilon
                gap = max(0, rect.minX - f.maxX)
                overlap = min(f.maxY, rect.maxY) - max(f.minY, rect.minY)
                perpendicular = abs(f.midY - rect.midY)
                along = rect.midX - f.midX
            case .down:
                beyond = f.midY > rect.midY + epsilon && f.minY >= rect.minY + epsilon
                gap = max(0, f.minY - rect.maxY)
                overlap = min(f.maxX, rect.maxX) - max(f.minX, rect.minX)
                perpendicular = abs(f.midX - rect.midX)
                along = f.midY - rect.midY
            case .up:
                beyond = f.midY < rect.midY - epsilon && f.maxY <= rect.maxY - epsilon
                gap = max(0, rect.minY - f.maxY)
                overlap = min(f.maxX, rect.maxX) - max(f.minX, rect.minX)
                perpendicular = abs(f.midX - rect.midX)
                along = rect.midY - f.midY
            }
            guard beyond else { continue }
            let key: Key = (overlap > epsilon ? 0 : 1, gap, perpendicular, along)
            if let current = best {
                if key < current.key { best = (key, i) }
            } else {
                best = (key, i)
            }
        }
        return best?.index
    }

    /// The zone entered when arriving from outside the layout, travelling in `direction`
    /// (e.g. moving right onto a display enters its left-most zone). `reference` is the
    /// window's normalized position, used to keep vertical/horizontal alignment.
    public static func entryZone(direction: Direction, zones: [Zone], reference: NormRect) -> Int? {
        let frames = zones.map { $0.rect.cgRect }
        let r = reference.clamped()
        let virtual: CGRect
        switch direction {
        case .right: virtual = CGRect(x: -2, y: r.y, width: 1, height: r.h)
        case .left: virtual = CGRect(x: 2, y: r.y, width: 1, height: r.h)
        case .down: virtual = CGRect(x: r.x, y: -2, width: r.w, height: 1)
        case .up: virtual = CGRect(x: r.x, y: 2, width: r.w, height: 1)
        }
        return neighbor(of: virtual, direction: direction, frames: frames, epsilon: 0.0005)
    }

    /// Grows a selection by the adjacent zone in `direction`, keeping it rectangular.
    /// Returns nil when nothing lies in that direction.
    public static func expand(_ selection: [Int], direction: Direction, frames: [CGRect], epsilon: CGFloat = 1) -> [Int]? {
        guard let box = ZoneHitTester.boundingBox(of: selection, frames: frames) else { return nil }
        guard let next = neighbor(of: box, direction: direction, frames: frames,
                                  excluding: Set(selection), epsilon: epsilon) else { return nil }
        let grown = ZoneHitTester.covering(box.union(frames[next]), frames: frames)
        return grown.count > selection.count ? grown : nil
    }
}
