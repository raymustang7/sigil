import CoreGraphics
import XCTest
@testable import Sigil

/// How much of a window is showing once the windows in front of it are taken away.
final class OcclusionTests: XCTestCase {
    private let r = CGRect(x: 0, y: 0, width: 100, height: 100)

    func testUncoveredWhenNoCovers() {
        XCTAssertEqual(Occlusion.uncoveredShare(of: r, covers: []), 1, accuracy: 1e-9)
    }

    func testHalfCovered() {
        let cover = CGRect(x: 50, y: 0, width: 200, height: 100)
        XCTAssertEqual(Occlusion.uncoveredShare(of: r, covers: [cover]), 0.5, accuracy: 1e-9)
    }

    func testOverlappingCoversAreNotDoubleCounted() {
        let covers = [CGRect(x: 0, y: 0, width: 60, height: 100), CGRect(x: 40, y: 0, width: 40, height: 100)]
        XCTAssertEqual(Occlusion.uncoveredShare(of: r, covers: covers), 0.2, accuracy: 1e-9)
    }

    func testFullyCovered() {
        XCTAssertEqual(Occlusion.uncoveredShare(of: r, covers: [r.insetBy(dx: -5, dy: -5)]), 0, accuracy: 1e-9)
    }

    func testZeroAreaRectHasZeroShare() {
        XCTAssertEqual(Occlusion.uncoveredShare(of: .zero, covers: []), 0, accuracy: 1e-9)
    }

    func testPartThreshold() {
        XCTAssertEqual(WindowCatalog.part(forUncoveredShare: 0.25), .visible)
        XCTAssertEqual(WindowCatalog.part(forUncoveredShare: 0.249), .covered)
    }
}
