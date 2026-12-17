import CoreGraphics
import Foundation
import Testing
import WindowSnapCore

@Suite("Drag detection")
struct DragDetectionTests {
    /// Finder in zone 4 of Grid 4×2 on a 5120-pt-wide display.
    let zone4 = CGRect(x: 3848, y: 33, width: 1264, height: 695)

    @Test func staysPendingWhileTheWindowHasNotMoved() {
        var detector = DragMoveDetector(baseline: zone4)
        #expect(detector.observe(zone4) == .pending)
        #expect(detector.observe(zone4.offsetBy(dx: 2, dy: -2)) == .pending) // within tolerance
        #expect(detector.samples == 2)
    }

    @Test func originChangeWithSameSizeIsAMove() {
        var detector = DragMoveDetector(baseline: zone4)
        #expect(detector.observe(zone4.offsetBy(dx: -3, dy: 0)) == .moving)
    }

    @Test func sizeChangeIsAResizeEvenIfTheOriginMovesToo() {
        var detector = DragMoveDetector(baseline: zone4)
        let leftEdgeResize = CGRect(x: zone4.minX - 40, y: zone4.minY, width: zone4.width + 40, height: zone4.height)
        #expect(detector.observe(leftEdgeResize) == .resizing)
    }

    @Test func decisionIsFinal() {
        var detector = DragMoveDetector(baseline: zone4)
        detector.observe(zone4.offsetBy(dx: -400, dy: 0))
        #expect(detector.observe(zone4) == .moving)
        #expect(detector.observe(nil) == .moving)
        #expect(detector.samples == 1)
    }

    @Test func oneUnreadableFrameDoesNotDropTheDrag() {
        var detector = DragMoveDetector(baseline: zone4)
        #expect(detector.observe(nil) == .pending)
        #expect(detector.observe(nil) == .pending)
        #expect(detector.observe(zone4) == .pending)          // a good read resets the count
        #expect(detector.observe(nil) == .pending)
        #expect(detector.observe(zone4.offsetBy(dx: -900, dy: 0)) == .moving)
        #expect(detector.misses == 3)
    }

    @Test func repeatedUnreadableFramesGiveUp() {
        var detector = DragMoveDetector(baseline: zone4)
        for _ in 0..<DragMoveDetector.maxConsecutiveMisses { detector.observe(nil) }
        #expect(detector.state == .lost)
    }

    /// A quick drag that has finished moving before the baseline is read: every sample equals
    /// the baseline, so the move is never recognised. This is why the baseline has to be read
    /// at the press, not after slow lookups.
    @Test func lateBaselineMissesACompletedQuickDrag() {
        let arrived = zone4.offsetBy(dx: -1280, dy: 0) // zone 3
        var late = DragMoveDetector(baseline: arrived)
        for _ in 0..<5 { late.observe(arrived) }
        #expect(late.state == .pending)

        var early = DragMoveDetector(baseline: zone4)
        #expect(early.observe(arrived) == .moving)
    }

    @Test func pollsQuicklyAtFirstThenSlowly() {
        #expect(DragMoveDetector.pollInterval(afterPress: 0) == 0.025)
        #expect(DragMoveDetector.pollInterval(afterPress: 2.5) == 0.025)
        #expect(DragMoveDetector.pollInterval(afterPress: 2.6) == 0.25)
    }
}

@Suite("Drag activation")
struct DragActivationTests {
    @Test(arguments: [
        // mode, key held, right-click toggled, expected
        (DragActivation.holdModifier, true, false, true),
        (DragActivation.holdModifier, false, false, false),
        (DragActivation.holdModifier, false, true, true),   // right-click turns zones on
        (DragActivation.holdModifier, true, true, false),   // ... or off
        (DragActivation.always, false, false, true),
        (DragActivation.always, true, false, false),        // holding the key hides them
        (DragActivation.always, true, true, true),
    ])
    func activation(mode: DragActivation, held: Bool, toggled: Bool, expected: Bool) {
        #expect(DragActivationRule.zonesActive(mode: mode, activationHeld: held, rightClickToggled: toggled,
                                               cancelled: false, paused: false) == expected)
    }

    @Test func escapeAndPauseAlwaysWin() {
        for mode in DragActivation.allCases {
            #expect(!DragActivationRule.zonesActive(mode: mode, activationHeld: true, rightClickToggled: true,
                                                    cancelled: true, paused: false))
            #expect(!DragActivationRule.zonesActive(mode: mode, activationHeld: mode == .holdModifier,
                                                    rightClickToggled: false, cancelled: false, paused: true))
        }
    }
}
