import CoreGraphics
import Foundation

/// Decides, from frames of the pressed window sampled while the mouse button is held, whether
/// the window is being moved, resized, or neither yet.
///
/// The baseline must be the window's frame at the moment of the press. If it is taken after the
/// window has already moved, a drag that has finished moving by then is never recognised:
/// every later sample equals the baseline. The app therefore reads the baseline from the window
/// server immediately at mouse-down, never from the window's own app, which may be busy.
public struct DragMoveDetector: Equatable {
    public enum State: Equatable {
        /// No decision yet: the window has not moved (selecting text, dragging a file, or the
        /// move has not started).
        case pending
        /// The origin moved with an unchanged size: a window move.
        case moving
        /// The size changed: an edge or corner resize, not a move.
        case resizing
        /// The frame could not be read several times in a row (the window closed, for example).
        case lost
    }

    public static let moveThreshold: CGFloat = 2
    public static let sizeThreshold: CGFloat = 2
    /// Consecutive unreadable samples tolerated before giving up. A single failed read is not
    /// enough to drop a drag.
    public static let maxConsecutiveMisses = 3

    public let baseline: CGRect
    public private(set) var state: State = .pending
    public private(set) var samples = 0
    public private(set) var misses = 0
    private var consecutiveMisses = 0

    public init(baseline: CGRect) {
        self.baseline = baseline
    }

    /// Feeds one sample (`nil` when the frame could not be read) and returns the state. Once the
    /// state is decided, later samples don't change it.
    @discardableResult
    public mutating func observe(_ frame: CGRect?) -> State {
        guard state == .pending else { return state }
        samples += 1
        guard let frame else {
            misses += 1
            consecutiveMisses += 1
            if consecutiveMisses >= Self.maxConsecutiveMisses { state = .lost }
            return state
        }
        consecutiveMisses = 0
        if abs(frame.width - baseline.width) > Self.sizeThreshold
            || abs(frame.height - baseline.height) > Self.sizeThreshold {
            state = .resizing
        } else if abs(frame.minX - baseline.minX) > Self.moveThreshold
            || abs(frame.minY - baseline.minY) > Self.moveThreshold {
            state = .moving
        }
        return state
    }

    /// Time between samples while undecided: quick for the first 2.5 s of a press, then slow,
    /// so a long text selection or file drag costs little.
    public static func pollInterval(afterPress elapsed: TimeInterval) -> TimeInterval {
        elapsed > 2.5 ? 0.25 : 0.025
    }
}

/// Whether the zone overlay is active during a window drag.
public enum DragActivationRule {
    /// - Parameters:
    ///   - mode: hold-to-show, or always-show (where holding the key hides the zones).
    ///   - activationHeld: whether the activation key is down right now.
    ///   - rightClickToggled: an odd number of right-clicks since the press (if that option is on).
    ///   - cancelled: Esc was pressed during this press.
    ///   - paused: snapping is paused.
    public static func zonesActive(mode: DragActivation,
                                   activationHeld: Bool,
                                   rightClickToggled: Bool,
                                   cancelled: Bool,
                                   paused: Bool) -> Bool {
        if cancelled || paused { return false }
        var active = mode == .holdModifier ? activationHeld : !activationHeld
        if rightClickToggled { active.toggle() }
        return active
    }
}
