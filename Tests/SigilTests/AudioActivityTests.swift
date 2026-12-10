import XCTest
@testable import Sigil

/// Walking from the process that writes audio up to the app that owns windows.
final class AudioActivityTests: XCTestCase {
    private func tree(_ parents: [pid_t: pid_t]) -> (pid_t) -> pid_t? { { parents[$0] } }

    /// Measured on a real machine: Chrome's audio helper 90881 is a child of Chrome 90822.
    func testHelperResolvesToParentApp() {
        let owners = AudioActivity.owners(
            of: [90881], windowOwners: [90822, 500], parent: tree([90881: 90822, 90822: 1])
        )
        XCTAssertEqual(owners, [90822])
    }

    func testAudioProcessThatOwnsWindowsIsItsOwnOwner() {
        XCTAssertEqual(AudioActivity.owners(of: [700], windowOwners: [700], parent: tree([700: 1])), [700])
    }

    /// Helpers launched as XPC services have launchd as parent: no owner can be named.
    func testLaunchdParentGivesNoOwner() {
        XCTAssertEqual(AudioActivity.owners(of: [800], windowOwners: [900], parent: tree([800: 1])), [])
    }

    func testCycleAndMissingParentTerminate() {
        XCTAssertEqual(AudioActivity.owners(of: [10], windowOwners: [99], parent: tree([10: 11, 11: 10])), [])
        XCTAssertEqual(AudioActivity.owners(of: [20], windowOwners: [99], parent: tree([:])), [])
    }
}
