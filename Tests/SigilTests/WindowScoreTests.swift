import CoreGraphics
import XCTest
@testable import Sigil

/// Scoring and ordering of switcher windows: interaction dominates, activity can lift a window,
/// visible windows always precede covered ones, and the current window goes last in its part.
final class WindowScoreTests: XCTestCase {
    private func sig(rank: Int? = nil, audio: Bool = false, content: Double = 0, title: Double? = nil) -> WindowSignals {
        WindowSignals(recencyRank: rank, audio: audio, contentChangeShare: content, secondsSinceTitleChange: title)
    }

    private func cand(
        _ id: CGWindowID, _ part: WindowPart, current: Bool = false, z: Int = 0, _ s: WindowSignals
    ) -> WindowCandidate {
        WindowCandidate(id: id, part: part, isCurrent: current, zIndex: z, signals: s)
    }

    func testRecencyOnly() {
        XCTAssertEqual(WindowScore.score(sig(rank: 0)), 50, accuracy: 1e-9)
        XCTAssertEqual(WindowScore.score(sig(rank: 1)), 40, accuracy: 1e-9)
        XCTAssertEqual(WindowScore.score(sig(rank: 4)), 20.48, accuracy: 1e-9)
        XCTAssertEqual(WindowScore.score(sig(rank: nil)), 0, accuracy: 1e-9)
    }

    func testAudioLiftsAnOlderWindowBesideTheSecondMostRecent() {
        XCTAssertEqual(WindowScore.score(sig(rank: 4, audio: true)), 40.48, accuracy: 1e-9)
    }

    func testContentAndTitle() {
        XCTAssertEqual(WindowScore.score(sig(content: 0.4)), 6, accuracy: 1e-9)
        XCTAssertEqual(WindowScore.score(sig(title: 0)), 10, accuracy: 1e-9)
        XCTAssertEqual(WindowScore.score(sig(title: 60)), 5, accuracy: 1e-9)
        XCTAssertEqual(WindowScore.score(sig(title: 120)), 0, accuracy: 1e-9)
        XCTAssertEqual(WindowScore.score(sig(title: 500)), 0, accuracy: 1e-9)
    }

    func testMarkers() {
        XCTAssertTrue(WindowScore.markers(sig(audio: true)).audio)
        XCTAssertFalse(WindowScore.markers(sig(content: 0.2)).activity) // must exceed the threshold
        XCTAssertTrue(WindowScore.markers(sig(content: 0.4)).activity)
        XCTAssertTrue(WindowScore.markers(sig(title: 30)).activity)
        XCTAssertFalse(WindowScore.markers(sig(title: 120)).activity)
    }

    func testVisibleBeforeCoveredRegardlessOfScore() {
        let out = WindowScore.sorted([cand(1, .covered, sig(rank: 0, audio: true)), cand(2, .visible, sig())])
        XCTAssertEqual(out.map(\.id), [2, 1])
    }

    func testCurrentWindowIsLastInItsPart() {
        let out = WindowScore.sorted([
            cand(1, .visible, current: true, sig(rank: nil, audio: true)),
            cand(2, .visible, sig(rank: 3)),
            cand(3, .covered, sig(rank: 0)),
        ])
        XCTAssertEqual(out.map(\.id), [2, 1, 3])
    }

    func testTiesBreakByRecencyThenZOrder() {
        // Identical signals: z-order decides.
        let a = cand(1, .covered, z: 5, sig(rank: 2, audio: true))
        let b = cand(2, .covered, z: 1, sig(rank: 2, audio: true))
        XCTAssertEqual(WindowScore.sorted([a, b]).map(\.id), [2, 1])
        // Equal score (40): a used window beats a never-used one.
        let c = cand(3, .covered, z: 9, sig(rank: 1))
        let d = cand(4, .covered, z: 0, sig(rank: nil, audio: true, content: 1, title: 60))
        XCTAssertEqual(WindowScore.sorted([d, c]).map(\.id), [3, 4])
    }

    func testSortedEmptyIsEmpty() {
        XCTAssertEqual(WindowScore.sorted([]), [])
    }

    /// With nothing but the window the user is already in, there is nowhere to switch to.
    func testOnlyTheCurrentWindowIsNothingToList() {
        XCTAssertEqual(WindowScore.listable([cand(1, .visible, current: true, sig())]), [])
        let two = [cand(1, .visible, current: true, sig()), cand(2, .covered, sig())]
        XCTAssertEqual(WindowScore.listable(two).map(\.id), [1, 2]) // visible part first
    }
}
