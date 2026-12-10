import CoreGraphics
import XCTest
@testable import Sigil

/// Telling "this window's picture changed" from capture noise.
final class ImageDiffTests: XCTestCase {
    private func solid(_ gray: UInt8, w: Int, h: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        context.setFillColor(gray: CGFloat(gray) / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()!
    }

    func testSignatureLength() {
        XCTAssertEqual(ImageDiff.signature(solid(10, w: 300, h: 200)).count, 256)
    }

    func testIdenticalImagesDoNotDiffer() {
        let a = ImageDiff.signature(solid(80, w: 300, h: 200))
        let b = ImageDiff.signature(solid(80, w: 300, h: 200))
        XCTAssertFalse(ImageDiff.differs(a, b))
    }

    func testNoiseBelowThresholdIsIgnored() {
        let a = ImageDiff.signature(solid(80, w: 64, h: 64))
        let b = ImageDiff.signature(solid(81, w: 64, h: 64))
        XCTAssertFalse(ImageDiff.differs(a, b))
    }

    func testRealChangeDiffers() {
        let a = ImageDiff.signature(solid(80, w: 64, h: 64))
        let b = ImageDiff.signature(solid(120, w: 64, h: 64))
        XCTAssertTrue(ImageDiff.differs(a, b))
    }

    func testMismatchedLengthsDiffer() {
        XCTAssertTrue(ImageDiff.differs([1, 2], [1]))
    }
}
