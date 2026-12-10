import CoreGraphics
import XCTest
@testable import Sigil

/// The tracker's memory: most-recently-used order, title changes, and picture changes.
final class ActivityStateTests: XCTestCase {
    func testSeedThenFrontGivesRanksExcludingCurrent() {
        var s = ActivityState()
        s.seed(zOrder: [1, 2, 3])
        s.noteFront(3)
        XCTAssertEqual(s.signals(for: 1, current: 3, audio: false, now: 0).recencyRank, 0)
        XCTAssertEqual(s.signals(for: 2, current: 3, audio: false, now: 0).recencyRank, 1)
        XCTAssertNil(s.signals(for: 9, current: 3, audio: false, now: 0).recencyRank) // never used
    }

    func testSeedDoesNotOverwriteHistory() {
        var s = ActivityState()
        s.seed(zOrder: [1, 2])
        s.noteFront(2)
        s.seed(zOrder: [1, 2])
        XCTAssertEqual(s.signals(for: 2, current: nil, audio: false, now: 0).recencyRank, 0)
    }

    func testFirstTitleIsNotAChange() {
        var s = ActivityState()
        s.noteTitle(1, "Inbox", now: 100)
        XCTAssertNil(s.signals(for: 1, current: nil, audio: false, now: 100).secondsSinceTitleChange)
        s.noteTitle(1, "Inbox", now: 110)
        XCTAssertNil(s.signals(for: 1, current: nil, audio: false, now: 110).secondsSinceTitleChange)
        s.noteTitle(1, "(3) Inbox", now: 120)
        XCTAssertEqual(s.signals(for: 1, current: nil, audio: false, now: 150).secondsSinceTitleChange, 30)
    }

    func testContentShareOverLastFiveComparisons() {
        var s = ActivityState()
        let a = [UInt8](repeating: 10, count: 256), b = [UInt8](repeating: 90, count: 256)
        s.noteSample(1, signature: a)
        XCTAssertEqual(s.signals(for: 1, current: nil, audio: false, now: 0).contentChangeShare, 0)
        // changed, same, changed, same, same
        for bytes in [b, b, a, a, a] { s.noteSample(1, signature: bytes) }
        XCTAssertEqual(s.signals(for: 1, current: nil, audio: false, now: 0).contentChangeShare, 0.4, accuracy: 1e-9)
    }

    func testPruneDropsClosedWindows() {
        var s = ActivityState()
        s.seed(zOrder: [1, 2])
        s.prune(live: [2])
        XCTAssertNil(s.signals(for: 1, current: nil, audio: false, now: 0).recencyRank)
        XCTAssertEqual(s.signals(for: 2, current: nil, audio: false, now: 0).recencyRank, 0)
    }

    func testAudioFlagPassesThrough() {
        XCTAssertTrue(ActivityState().signals(for: 1, current: nil, audio: true, now: 0).audio)
    }
}
