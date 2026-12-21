import CoreGraphics
import XCTest
@testable import Sigil

final class PreviewCacheTests: XCTestCase {
    private func image(_ side: Int) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        return context.makeImage()!
    }

    func testKeepsTheLatestPreviewPerWindow() {
        var cache = PreviewCache()
        cache.store([1: image(2), 2: image(3)])
        cache.store([1: image(5)])
        XCTAssertEqual(cache.preview(for: 1)?.width, 5)
        XCTAssertEqual(cache.preview(for: 2)?.width, 3)
        XCTAssertNil(cache.preview(for: 9))
    }

    func testDropsPreviewsOfWindowsThatNoLongerExist() {
        var cache = PreviewCache()
        cache.store([1: image(2), 2: image(3)])
        cache.prune(live: [2])
        XCTAssertNil(cache.preview(for: 1))
        XCTAssertNotNil(cache.preview(for: 2))
    }

    // MARK: - Capture pacing

    func testStartsOnceThenWaitsForTheCaptureToFinish() {
        var pacing = CapturePacing()
        XCTAssertTrue(pacing.begin(now: 10))
        XCTAssertFalse(pacing.begin(now: 10.1), "one capture at a time")
        pacing.finish(now: 10.2)
        XCTAssertFalse(pacing.begin(now: 10.3), "too soon after the last one")
        XCTAssertTrue(pacing.begin(now: 10.2 + CapturePacing.minimumGap))
    }

    func testPreviewsCountAsFreshWhileCapturingAndShortlyAfter() {
        var pacing = CapturePacing()
        XCTAssertFalse(pacing.isFresh(now: 5))
        XCTAssertTrue(pacing.begin(now: 5))
        XCTAssertTrue(pacing.isFresh(now: 5.1), "a capture is on its way")
        pacing.finish(now: 5.2)
        XCTAssertTrue(pacing.isFresh(now: 5.2 + CapturePacing.freshFor - 0.01))
        XCTAssertFalse(pacing.isFresh(now: 5.2 + CapturePacing.freshFor + 0.01))
    }

    func testAStuckCaptureDoesNotBlockForever() {
        var pacing = CapturePacing()
        XCTAssertTrue(pacing.begin(now: 0))
        XCTAssertFalse(pacing.begin(now: CapturePacing.giveUpAfter - 0.1))
        XCTAssertTrue(pacing.begin(now: CapturePacing.giveUpAfter + 0.1))
    }

    // MARK: - Skeleton reveal

    func testRevealRunsFromZeroToOneAndStaysThere() {
        XCTAssertEqual(SkeletonReveal.progress(elapsed: -1), 0)
        XCTAssertEqual(SkeletonReveal.progress(elapsed: 0), 0)
        XCTAssertEqual(SkeletonReveal.progress(elapsed: SkeletonReveal.duration), 1)
        XCTAssertEqual(SkeletonReveal.progress(elapsed: 10), 1)
        let middle = SkeletonReveal.progress(elapsed: SkeletonReveal.duration / 2)
        XCTAssertGreaterThan(middle, 0.5, "ease-out: more than halfway at half time")
        XCTAssertLessThan(middle, 1)
    }
}
