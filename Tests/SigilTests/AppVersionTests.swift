import XCTest
@testable import Sigil

final class AppVersionTests: XCTestCase {
    func testShowsTheBundleVersion() {
        XCTAssertEqual(AppVersion.menuTitle(info: ["CFBundleShortVersionString": "1.2.3"]), "Version 1.2.3")
    }

    func testBinaryWithoutAnInfoPlistIsADevelopmentBuild() {
        XCTAssertEqual(AppVersion.menuTitle(info: nil), "Development build")
        XCTAssertEqual(AppVersion.menuTitle(info: ["CFBundleShortVersionString": ""]), "Development build")
    }
}
