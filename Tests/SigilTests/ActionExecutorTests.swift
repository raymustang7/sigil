import ApplicationServices
import XCTest
@testable import Sigil

final class ActionExecutorTests: XCTestCase {
    private let timeout = ActionExecutor.messagingTimeout

    func testSuccessNeedsNoClick() {
        XCTAssertEqual(ActionExecutor.afterAction(error: .success, elapsed: 0.01), .done)
    }

    func testAQuickRefusalFallsBackToAClick() {
        XCTAssertEqual(ActionExecutor.afterAction(error: .actionUnsupported, elapsed: 0.01), .tryNext)
        XCTAssertEqual(ActionExecutor.afterAction(error: .cannotComplete, elapsed: 0.05), .tryNext)
    }

    func testNoAnswerWithinTheTimeoutIsNotFollowedByASecondClick() {
        // The app received the press but has not answered (busy, or showing a modal the press
        // opened). Clicking as well would act twice.
        XCTAssertEqual(ActionExecutor.afterAction(error: .cannotComplete, elapsed: Double(timeout)), .stop)
        XCTAssertEqual(ActionExecutor.afterAction(error: .cannotComplete, elapsed: Double(timeout) * 0.95), .stop)
    }
}
