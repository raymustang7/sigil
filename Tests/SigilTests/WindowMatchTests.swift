import CoreGraphics
import XCTest
@testable import Sigil

/// Finding the Accessibility window that corresponds to a window-server window.
final class WindowMatchTests: XCTestCase {
    private let f = CGRect(x: 100, y: 100, width: 800, height: 600)

    func testClosestFrameWins() {
        let candidates = [(frame: f.offsetBy(dx: 300, dy: 0), title: "a"), (frame: f.offsetBy(dx: 2, dy: 1), title: "b")]
        XCTAssertEqual(WindowMatch.best(candidates: candidates, bounds: f, title: "x"), 1)
    }

    func testIdenticalFramesDisambiguateByTitle() {
        let candidates = [(frame: f, title: "Inbox"), (frame: f, title: "YouTube")]
        XCTAssertEqual(WindowMatch.best(candidates: candidates, bounds: f, title: "YouTube"), 1)
    }

    func testNoCloseMatchReturnsNil() {
        XCTAssertNil(WindowMatch.best(candidates: [(frame: f.offsetBy(dx: 40, dy: 0), title: "a")], bounds: f, title: "a"))
        XCTAssertNil(WindowMatch.best(candidates: [], bounds: f, title: "a"))
    }
}
