import CoreGraphics
import XCTest
@testable import Sigil

final class PanelClickTests: XCTestCase {
    // Primary display 1440 pt tall. A panel whose Cocoa frame (origin bottom-left) is
    // x 1000…1400, y 500…800 covers event y 640…940 (origin top-left).
    private let panel = CGRect(x: 1000, y: 500, width: 400, height: 300)

    func testClickOnThePanelIsInside() {
        XCTAssertTrue(PanelClick.isInside(eventLocation: CGPoint(x: 1200, y: 700), panelFrame: panel, primaryHeight: 1440))
        XCTAssertTrue(PanelClick.isInside(eventLocation: CGPoint(x: 1001, y: 641), panelFrame: panel, primaryHeight: 1440))
    }

    func testClickBesideAboveOrBelowIsOutside() {
        XCTAssertFalse(PanelClick.isInside(eventLocation: CGPoint(x: 900, y: 700), panelFrame: panel, primaryHeight: 1440))
        XCTAssertFalse(PanelClick.isInside(eventLocation: CGPoint(x: 1200, y: 600), panelFrame: panel, primaryHeight: 1440))
        XCTAssertFalse(PanelClick.isInside(eventLocation: CGPoint(x: 1200, y: 1000), panelFrame: panel, primaryHeight: 1440))
    }

    func testClickOnAnotherDisplayIsOutside() {
        XCTAssertFalse(PanelClick.isInside(eventLocation: CGPoint(x: -500, y: 700), panelFrame: panel, primaryHeight: 1440))
    }

    func testNoPanelMeansEveryClickIsOutside() {
        XCTAssertFalse(PanelClick.isInside(eventLocation: CGPoint(x: 1200, y: 700), panelFrame: nil, primaryHeight: 1440))
    }
}
