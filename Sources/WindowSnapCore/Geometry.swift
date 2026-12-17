import CoreGraphics
import Foundation

/// A rectangle in normalized screen space: (0,0) is the top-left of a display's usable area,
/// (1,1) its bottom-right. Zones are stored this way so a layout works on any resolution.
public struct NormRect: Codable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double

    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }

    public static let full = NormRect(x: 0, y: 0, w: 1, h: 1)

    /// Smallest edge length a zone may have (1% of the display).
    public static let minimumSize = 0.01

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + w }
    public var maxY: Double { y + h }
    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
    public var area: Double { max(0, w) * max(0, h) }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }

    public init(_ rect: CGRect) {
        self.init(x: Double(rect.minX), y: Double(rect.minY), w: Double(rect.width), h: Double(rect.height))
    }

    /// Clamped into the unit square with a minimum size; NaN/inf are replaced.
    public func clamped() -> NormRect {
        func finite(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
        let minSize = NormRect.minimumSize
        var nw = min(max(finite(w, 0.5), minSize), 1)
        var nh = min(max(finite(h, 0.5), minSize), 1)
        var nx = min(max(finite(x, 0), 0), 1 - minSize)
        var ny = min(max(finite(y, 0), 0), 1 - minSize)
        if nx + nw > 1 { nw = 1 - nx }
        if ny + nh > 1 { nh = 1 - ny }
        nw = max(nw, minSize)
        nh = max(nh, minSize)
        nx = min(nx, 1 - nw)
        ny = min(ny, 1 - nh)
        return NormRect(x: nx, y: ny, w: nw, h: nh)
    }

    public func union(_ other: NormRect) -> NormRect {
        let x0 = min(minX, other.minX)
        let y0 = min(minY, other.minY)
        let x1 = max(maxX, other.maxX)
        let y1 = max(maxY, other.maxY)
        return NormRect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }

    /// Maps this normalized rect into `frame` (a top-left-origin rectangle, e.g. a display's
    /// visible frame in global Quartz coordinates).
    public func denormalized(in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + CGFloat(x) * frame.width,
               y: frame.minY + CGFloat(y) * frame.height,
               width: CGFloat(w) * frame.width,
               height: CGFloat(h) * frame.height)
    }

    /// Inverse of `denormalized(in:)`.
    public static func normalized(_ rect: CGRect, in frame: CGRect) -> NormRect {
        guard frame.width > 0, frame.height > 0 else { return .full }
        return NormRect(x: Double((rect.minX - frame.minX) / frame.width),
                        y: Double((rect.minY - frame.minY) / frame.height),
                        w: Double(rect.width / frame.width),
                        h: Double(rect.height / frame.height))
    }

    /// Rounds every edge to a multiple of 1/divisions (used by the editor's snap grid).
    public func snapped(columns: Int, rows: Int) -> NormRect {
        guard columns > 0, rows > 0 else { return self }
        func snap(_ v: Double, _ n: Int) -> Double { (v * Double(n)).rounded() / Double(n) }
        let x0 = snap(minX, columns), x1 = snap(maxX, columns)
        let y0 = snap(minY, rows), y1 = snap(maxY, rows)
        let nw = max(x1 - x0, 1.0 / Double(columns))
        let nh = max(y1 - y0, 1.0 / Double(rows))
        return NormRect(x: x0, y: y0, w: nw, h: nh).clamped()
    }
}

public extension CGRect {
    var area: CGFloat { isNull || isEmpty ? 0 : width * height }

    var center: CGPoint { CGPoint(x: midX, y: midY) }

    /// Area of the overlap with `other` (0 when disjoint).
    func overlapArea(with other: CGRect) -> CGFloat {
        let i = intersection(other)
        return i.isNull ? 0 : i.width * i.height
    }

    /// Intersection-over-union, 0...1.
    func iou(with other: CGRect) -> CGFloat {
        let inter = overlapArea(with: other)
        let uni = area + other.area - inter
        return uni > 0 ? inter / uni : 0
    }

    /// Distance from `point` to the closest point of this rect (0 if inside).
    func distance(to point: CGPoint) -> CGFloat {
        let dx = max(minX - point.x, 0, point.x - maxX)
        let dy = max(minY - point.y, 0, point.y - maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    func isApproximatelyEqual(to other: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance &&
            abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}

/// Turns normalized zones into on-screen window frames.
public enum ZoneMath {
    /// Window frame for a (possibly spanned) zone rect inside `visibleFrame` (top-left origin).
    ///
    /// Edges that touch the display edge are inset by `edgeMargin`; interior edges by half of
    /// `spacing`, so two neighbouring zones end up exactly `spacing` points apart.
    public static func windowFrame(for rect: NormRect,
                                   in visibleFrame: CGRect,
                                   spacing: Double,
                                   edgeMargin: Double) -> CGRect {
        let raw = rect.denormalized(in: visibleFrame)
        let eps = 0.0015
        let half = CGFloat(max(0, spacing) / 2)
        let edge = CGFloat(max(0, edgeMargin))
        let left = rect.minX <= eps ? edge : half
        let top = rect.minY <= eps ? edge : half
        let right = rect.maxX >= 1 - eps ? edge : half
        let bottom = rect.maxY >= 1 - eps ? edge : half

        let x0 = (raw.minX + left).rounded()
        let y0 = (raw.minY + top).rounded()
        let x1 = (raw.maxX - right).rounded()
        let y1 = (raw.maxY - bottom).rounded()
        // If the gaps would swallow the zone, ignore them rather than produce a tiny window.
        guard x1 - x0 >= 40, y1 - y0 >= 40 else { return raw.integral }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Raw (gap-free) zone frames, used for hit testing.
    public static func rawFrames(for zones: [Zone], in visibleFrame: CGRect) -> [CGRect] {
        zones.map { $0.rect.denormalized(in: visibleFrame) }
    }
}
