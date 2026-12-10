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

    /// A window that left the screen (other Space, hidden app) and came back must get a rank
    /// again instead of staying "never used" forever.
    func testWindowSeenAgainAfterBeingPrunedGetsARank() {
        var s = ActivityState()
        s.seed(zOrder: [1, 2])
        s.noteFront(2)
        s.prune(live: [2])
        s.seed(zOrder: [2, 1])
        XCTAssertEqual(s.signals(for: 1, current: 2, audio: false, now: 0).recencyRank, 0)
    }

    private func window(_ id: CGWindowID, pid: pid_t, z: Int) -> WindowInfo {
        WindowInfo(id: id, pid: pid, appName: "", title: "", bounds: CGRect(x: 0, y: 0, width: 100, height: 100), zIndex: z, uncoveredShare: 1)
    }

    func testCurrentWindowIsTheFrontAppsFirstWindow() {
        let windows = [window(1, pid: 10, z: 0), window(2, pid: 20, z: 1), window(3, pid: 20, z: 2)]
        XCTAssertEqual(WindowActivityTracker.currentWindow(in: windows, frontPID: 20), 2)
    }

    /// Finder showing only the desktop, or Sigil's own Settings: no listed window is current.
    func testNoCurrentWindowWhenTheFrontAppHasNone() {
        let windows = [window(1, pid: 10, z: 0)]
        XCTAssertNil(WindowActivityTracker.currentWindow(in: windows, frontPID: 99))
        XCTAssertNil(WindowActivityTracker.currentWindow(in: windows, frontPID: nil))
    }
}
