import CoreGraphics
import Foundation

/// A record of one mouse press, shown in Settings › Dragging › Diagnostics.
///
/// The last three are kept in memory only: never saved, logged or sent. A record holds timings,
/// the window server's window number and layer, pointer distances and outcomes. It holds no app
/// names, window titles or window content. Plain clicks, where the pointer moved less than
/// 10 pt and no window moved, are not recorded.
struct DragTrace {
    let started = Date()
    /// How long after the click WindowSnap handled the mouse-down.
    var handlingDelay: TimeInterval = 0
    var pressPoint: CGPoint = .zero
    /// How the pressed window was identified: "event" (recorded in the click by the window
    /// server) or "point lookup".
    var windowSource = "none"
    var windowID: CGWindowID?
    var layer: Int?
    /// How far the pointer had moved from the press when the starting frame was read.
    var travelBeforeBaseline: CGFloat = 0
    var maxTravel: CGFloat = 0
    var samples = 0
    var misses = 0
    var detectedAfter: TimeInterval?
    var activationAtDetection: String?
    var lookup: String?
    var lookupDuration: TimeInterval?
    var rightClicksBeforeRecognition = 0
    var rightClicksAfterRecognition = 0
    var escapePressed = false
    var releasedAfter: TimeInterval?
    var outcome = "no release seen"

    mutating func noteTravel(to point: CGPoint) {
        maxTravel = max(maxTravel, hypot(point.x - pressPoint.x, point.y - pressPoint.y))
    }

    var isWorthReporting: Bool { maxTravel >= 10 || detectedAfter != nil }

    var summary: String {
        var lines: [String] = []
        let time = DateFormatter.localizedString(from: started, dateStyle: .none, timeStyle: .medium)
        lines.append("\(time): \(outcome)")

        var press = "press handled \(ms(handlingDelay)) after the click"
        if let windowID {
            press += "; window \(windowID) found via \(windowSource), layer \(layer ?? 0)"
        } else {
            press += "; no window found"
        }
        if travelBeforeBaseline >= 1 {
            press += "; pointer had already moved \(Int(travelBeforeBaseline.rounded())) pt"
        }
        lines.append(press)

        if let detectedAfter {
            var line = "window moved after \(ms(detectedAfter)) (\(samples) sample\(samples == 1 ? "" : "s"))"
            if let activationAtDetection { line += "; \(activationAtDetection)" }
            lines.append(line)
        } else if samples > 0 {
            lines.append("window did not move (\(samples) sample\(samples == 1 ? "" : "s"))")
        }
        if misses > 0 { lines.append("unreadable window frames: \(misses)") }
        if let lookup {
            lines.append("Accessibility lookup: \(lookup) in \(ms(lookupDuration ?? 0))")
        }

        var input = "right-clicks: \(rightClicksBeforeRecognition) before recognition, \(rightClicksAfterRecognition) after"
        if escapePressed { input += "; Esc pressed" }
        if let releasedAfter {
            input += "; released after \(ms(releasedAfter)), pointer travelled \(Int(maxTravel.rounded())) pt"
        }
        lines.append(input)
        return lines.joined(separator: "\n")
    }

    private func ms(_ seconds: TimeInterval) -> String {
        "\(Int((seconds * 1000).rounded())) ms"
    }
}
