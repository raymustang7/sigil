import CoreGraphics
import XCTest
@testable import Sigil

/// Where the preview tiles go, and which letters they get.
final class SwitcherGridLayoutTests: XCTestCase {
    private let display = CGSize(width: 1728, height: 1117)

    func testEmptyInputGivesEmptyGrid() {
        let r = SwitcherGridLayout.layout(aspects: [], displaySize: display)
        XCTAssertEqual(r.previewFrames, [])
        XCTAssertEqual(r.hiddenCount, 0)
    }

    func testFewWindowsUseMaxHeightInOneRow() {
        let r = SwitcherGridLayout.layout(aspects: [1.6, 1.6, 1.6], displaySize: display)
        XCTAssertEqual(r.tileHeight, 220)
        XCTAssertEqual(Set(r.previewFrames.map(\.minY)).count, 1)
        XCTAssertEqual(r.previewFrames[0].width, 352, accuracy: 0.5)
    }

    func testManyWindowsWrapAndShrinkWithinPanelLimits() {
        let r = SwitcherGridLayout.layout(aspects: Array(repeating: 1.6, count: 14), displaySize: display)
        XCTAssertEqual(r.hiddenCount, 0)
        XCTAssertGreaterThan(Set(r.previewFrames.map(\.minY)).count, 1)
        XCTAssertLessThanOrEqual(r.panelSize.width, display.width * 0.88 + 0.5)
        XCTAssertLessThanOrEqual(r.panelSize.height, display.height * 0.80 + 0.5)
        XCTAssertGreaterThanOrEqual(r.tileHeight, 110)
    }

    func testRowsAreCentred() {
        let r = SwitcherGridLayout.layout(aspects: [1.6, 1.6, 1.6], displaySize: display)
        let left = r.previewFrames.first!.minX
        let right = r.panelSize.width - r.previewFrames.last!.maxX
        XCTAssertEqual(left, right, accuracy: 0.5)
    }

    func testOverflowHidesLowestRanked() {
        let small = CGSize(width: 1366, height: 768)
        let r = SwitcherGridLayout.layout(aspects: Array(repeating: 2.2, count: 80), displaySize: small)
        XCTAssertEqual(r.tileHeight, 110)
        XCTAssertGreaterThan(r.hiddenCount, 0)
        XCTAssertEqual(r.previewFrames.count + r.hiddenCount, 80)
    }

    func testDegenerateAspectsAreClamped() {
        let r = SwitcherGridLayout.layout(aspects: [0, .infinity, .nan, -3], displaySize: display)
        XCTAssertEqual(r.previewFrames.count, 4)
        for f in r.previewFrames {
            XCTAssertTrue(f.width.isFinite && f.width > 0)
            XCTAssertGreaterThanOrEqual(f.width / f.height, 0.6 - 1e-6)
            XCTAssertLessThanOrEqual(f.width / f.height, 2.2 + 1e-6)
        }
    }

    func testLabelsFollowHomeRowInRankOrder() {
        XCTAssertEqual(SwitcherLabels.assign(count: 4), ["A", "S", "D", "F"])
        XCTAssertEqual(SwitcherLabels.assign(count: 0), [])
    }

    func testMoreThan26LabelsArePrefixFree() {
        let labels = SwitcherLabels.assign(count: 40)
        XCTAssertEqual(Set(labels).count, 40)
        for a in labels {
            for b in labels where a != b {
                XCTAssertFalse(b.hasPrefix(a), "\(a) is a prefix of \(b)")
            }
        }
        // Best ranks get the shortest labels.
        XCTAssertLessThanOrEqual(labels[0].count, labels[39].count)
    }

    func testResolve() {
        XCTAssertEqual(SwitcherLabels.resolve(typed: "S", labels: ["A", "S"]), .exact(1))
        XCTAssertEqual(SwitcherLabels.resolve(typed: "A", labels: ["AS", "AD", "F"]), .partial)
        XCTAssertEqual(SwitcherLabels.resolve(typed: "Z", labels: ["A", "S"]), .none)
    }
}
