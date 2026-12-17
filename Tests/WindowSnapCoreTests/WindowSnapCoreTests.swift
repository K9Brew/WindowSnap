import CoreGraphics
import Foundation
import Testing
import WindowSnapCore

// Unit tests for the pure model/geometry code. Run with `swift test` (see README).

@Suite("Zone geometry")
struct GeometryTests {
    let visible = CGRect(x: 0, y: 25, width: 5120, height: 1415) // 32:9 display below a menu bar

    @Test func windowFrameUsesEdgeMarginOutsideAndHalfSpacingInside() {
        let frame = ZoneMath.windowFrame(for: NormRect(x: 0, y: 0, w: 0.25, h: 1),
                                         in: visible, spacing: 10, edgeMargin: 8)
        #expect(frame == CGRect(x: 8, y: 33, width: 1267, height: 1399))
    }

    @Test func neighbouringZonesEndUpExactlySpacingApart() {
        let zones = LayoutTemplates.columns([1, 2, 1])
        let frames = zones.map { ZoneMath.windowFrame(for: $0.rect, in: visible, spacing: 12, edgeMargin: 0) }
        #expect(frames[1].minX - frames[0].maxX == 12)
        #expect(frames[2].minX - frames[1].maxX == 12)
        #expect(frames[0].minX == 0)
        #expect(frames[2].maxX == 5120)
    }

    @Test func clampedKeepsRectInsideUnitSquare() {
        let r = NormRect(x: 0.9, y: -0.2, w: 0.5, h: 2).clamped()
        #expect(r.minX >= 0 && r.maxX <= 1.0000001)
        #expect(r.minY >= 0 && r.maxY <= 1.0000001)
        #expect(r.w >= NormRect.minimumSize && r.h >= NormRect.minimumSize)
    }

    @Test func snappedRoundsToGrid() {
        let r = NormRect(x: 0.26, y: 0.1, w: 0.49, h: 0.85).snapped(columns: 4, rows: 2)
        #expect(r == NormRect(x: 0.25, y: 0, w: 0.5, h: 1))
    }
}

@Suite("Templates and presets")
struct TemplateTests {
    @Test func columnsCoverTheWholeWidth() {
        let zones = LayoutTemplates.columns([1, 2, 1])
        #expect(zones.count == 3)
        #expect(zones[0].rect.w == 0.25)
        #expect(zones[1].rect.w == 0.5)
        #expect(abs(zones[2].rect.maxX - 1) < 1e-12)
    }

    @Test func gridIsRowMajor() {
        let zones = LayoutTemplates.grid(columns: 3, rows: 2)
        #expect(zones.count == 6)
        #expect(zones[1].rect.minY == 0 && zones[1].rect.minX > 0.3)
        #expect(zones[3].rect.minX == 0 && zones[3].rect.minY == 0.5)
    }

    @Test(arguments: [("1:2:1", [1.0, 2, 1]), ("25 50 25", [25.0, 50, 25]), ("2, 3, 2", [2.0, 3, 2]), ("30%:70%", [30.0, 70])])
    func parsesRatios(text: String, expected: [Double]) {
        #expect(LayoutTemplates.parseRatios(text) == expected)
    }

    @Test(arguments: ["", "1:0", "a:b", "-1:2"])
    func rejectsBadRatios(text: String) {
        #expect(LayoutTemplates.parseRatios(text) == nil)
    }

    @Test func defaultLayoutDependsOnAspectRatio() {
        #expect(LayoutPresets.defaultLayoutID(forAspectRatio: 32.0 / 9.0) == LayoutPresets.priorityCenterID)
        #expect(LayoutPresets.defaultLayoutID(forAspectRatio: 21.0 / 9.0) == LayoutPresets.thirdsID)
        #expect(LayoutPresets.defaultLayoutID(forAspectRatio: 16.0 / 9.0) == LayoutPresets.halvesID)
    }

    @Test func presetIDsAreUnique() {
        let ids = LayoutPresets.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }
}

@Suite("Drag hit testing")
struct HitTestingTests {
    // Three columns 0-100, 100-300, 300-400 (points).
    let frames = [CGRect(x: 0, y: 0, width: 100, height: 100),
                  CGRect(x: 100, y: 0, width: 200, height: 100),
                  CGRect(x: 300, y: 0, width: 100, height: 100)]

    @Test func smallestContainingZoneWins() {
        let overlapping = [CGRect(x: 0, y: 0, width: 400, height: 100), CGRect(x: 150, y: 0, width: 100, height: 100)]
        #expect(ZoneHitTester.zoneIndex(at: CGPoint(x: 200, y: 50), frames: overlapping) == 1)
        #expect(ZoneHitTester.zoneIndex(at: CGPoint(x: 50, y: 50), frames: overlapping) == 0)
    }

    @Test func middleOfZoneSelectsOnlyThatZone() {
        #expect(ZoneHitTester.hoverSelection(at: CGPoint(x: 200, y: 50), frames: frames, sensitivity: 20) == [1])
    }

    @Test func nearSharedEdgeSelectsBothZones() {
        #expect(ZoneHitTester.hoverSelection(at: CGPoint(x: 95, y: 50), frames: frames, sensitivity: 20) == [0, 1])
    }

    @Test func zeroSensitivityNeverSpans() {
        #expect(ZoneHitTester.hoverSelection(at: CGPoint(x: 99, y: 50), frames: frames, sensitivity: 0) == [0])
    }

    @Test func spanSelectionCoversEverythingBetween() {
        #expect(ZoneHitTester.spanSelection(from: [0], to: [2], frames: frames) == [0, 1, 2])
    }

    @Test func spanInGridStaysRectangular() {
        let grid = LayoutTemplates.grid(columns: 3, rows: 2).map {
            $0.rect.denormalized(in: CGRect(x: 0, y: 0, width: 300, height: 200))
        }
        // Top-left to bottom-middle covers a 2×2 block.
        #expect(ZoneHitTester.spanSelection(from: [0], to: [4], frames: grid) == [0, 1, 3, 4])
    }
}

@Suite("Keyboard navigation")
struct NavigationTests {
    let space = CGRect(x: 0, y: 0, width: 300, height: 200)
    var grid: [CGRect] {
        LayoutTemplates.grid(columns: 3, rows: 2).map { $0.rect.denormalized(in: space) }
    }

    @Test func movesBetweenGridCells() {
        #expect(ZoneNavigator.neighbor(of: grid[0], direction: .right, frames: grid, excluding: [0]) == 1)
        #expect(ZoneNavigator.neighbor(of: grid[0], direction: .down, frames: grid, excluding: [0]) == 3)
        #expect(ZoneNavigator.neighbor(of: grid[2], direction: .right, frames: grid, excluding: [2]) == nil)
        #expect(ZoneNavigator.neighbor(of: grid[4], direction: .left, frames: grid, excluding: [4]) == 3)
        #expect(ZoneNavigator.neighbor(of: grid[4], direction: .up, frames: grid, excluding: [4]) == 1)
    }

    @Test func centerColumnWithSideStacks() {
        let zones = LayoutTemplates.columns([1, 2, 1], stacks: [2, 1, 2])
        let frames = zones.map { $0.rect.denormalized(in: CGRect(x: 0, y: 0, width: 400, height: 100)) }
        // From the bottom-left stack, right goes to the centre column.
        #expect(ZoneNavigator.neighbor(of: frames[1], direction: .right, frames: frames, excluding: [1]) == 2)
        // From the centre, right picks the top of the right stack (tie broken by order).
        #expect(ZoneNavigator.neighbor(of: frames[2], direction: .right, frames: frames, excluding: [2]) == 3)
    }

    @Test func expandGrowsRectangularly() {
        #expect(ZoneNavigator.expand([0], direction: .right, frames: grid) == [0, 1])
        #expect(ZoneNavigator.expand([0, 1], direction: .down, frames: grid) == [0, 1, 3, 4])
        #expect(ZoneNavigator.expand([2], direction: .right, frames: grid) == nil)
    }

    @Test func recognizesSpannedWindow() {
        let window = grid[0].union(grid[1]).insetBy(dx: 4, dy: 4)
        #expect(ZoneNavigator.occupiedZones(windowFrame: window, frames: grid) == [0, 1])
    }

    @Test func unsnappedWindowOccupiesNothing() {
        let window = CGRect(x: 40, y: 30, width: 150, height: 90)
        #expect(ZoneNavigator.occupiedZones(windowFrame: window, frames: grid).isEmpty)
    }

    @Test func entryZoneFromLeftIsLeftmostAligned() {
        let zones = LayoutTemplates.grid(columns: 3, rows: 2)
        let bottomReference = NormRect(x: 0.6, y: 0.5, w: 0.3, h: 0.5)
        #expect(ZoneNavigator.entryZone(direction: .right, zones: zones, reference: bottomReference) == 3)
        #expect(ZoneNavigator.entryZone(direction: .left, zones: zones, reference: bottomReference) == 5)
    }
}

@Suite("Configuration")
struct ConfigTests {
    @Test func roundTripsThroughJSON() throws {
        var config = AppConfig.makeDefault()
        config.displayLayouts["DISPLAY-UUID"] = LayoutPresets.thirdsID
        config.settings.spanModifier = .option
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
        #expect(decoded == config)
    }

    @Test func missingAndUnknownValuesFallBackToDefaults() throws {
        let json = """
        {"layouts": [{"name": "Mine", "zones": [{"rect": {"x": 0, "y": 0, "w": 0.5, "h": 1}}]}],
         "settings": {"dragActivation": "somethingNew", "edgeSpanSensitivity": 999}}
        """
        var config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        config.sanitize()
        #expect(config.layouts.count == 1)
        #expect(config.layouts[0].spacing == 8)
        #expect(config.settings.dragActivation == .holdModifier)
        #expect(config.settings.edgeSpanSensitivity == 200)
    }

    @Test func sanitizeDropsAssignmentsToMissingLayouts() {
        var config = AppConfig.makeDefault()
        config.displayLayouts["A"] = UUID()
        config.displayLayouts["B"] = LayoutPresets.halvesID
        config.sanitize()
        #expect(config.displayLayouts["A"] == nil)
        #expect(config.displayLayouts["B"] == LayoutPresets.halvesID)
    }

    @Test func storeWritesAndReads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("WindowSnapTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(url: dir.appendingPathComponent("config.json"))
        var config = AppConfig.makeDefault()
        config.settings.overlayOpacity = 0.3
        try store.save(config)
        let loaded = store.load()
        #expect(loaded.warning == nil)
        #expect(loaded.config.settings.overlayOpacity == 0.3)
    }
}
