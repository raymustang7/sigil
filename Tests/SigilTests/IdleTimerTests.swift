import XCTest
@testable import Sigil

final class IdleTimerTests: XCTestCase {
    func testFiresOnceAfterItsInterval() {
        let fired = expectation(description: "fired")
        var count = 0
        let timer = IdleTimer(seconds: 0.05) { count += 1; fired.fulfill() }
        timer.restart()
        wait(for: [fired], timeout: 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(count, 1)
    }

    func testRestartPushesTheDeadlineBack() {
        var firedAt: Date?
        let timer = IdleTimer(seconds: 0.2) { firedAt = Date() }
        let start = Date()
        timer.restart()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        timer.restart()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        XCTAssertNil(firedAt, "0.24 s after the first start, but only 0.12 s after the restart")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNotNil(firedAt)
        XCTAssertGreaterThan(firedAt?.timeIntervalSince(start) ?? 0, 0.3)
    }

    func testStopPreventsFiring() {
        var count = 0
        let timer = IdleTimer(seconds: 0.05) { count += 1 }
        timer.restart()
        timer.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(count, 0)
    }

    func testTimeoutsAreTheAgreedValues() {
        XCTAssertEqual(SigilTimeouts.hints, 5)
        XCTAssertEqual(SigilTimeouts.windowSwitcher, 10)
        XCTAssertEqual(SigilTimeouts.workspacePicker, 2)
    }
}
