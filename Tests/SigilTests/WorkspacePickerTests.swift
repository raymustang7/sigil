import XCTest
@testable import Sigil

final class WorkspacePickerTests: XCTestCase {
    private func workspace(_ name: String, on display: String) -> Workspace {
        Workspace(id: UUID(), name: name, displayKey: display, chromeWindows: [], claudeWindows: [],
                  otherWindows: nil, stack: nil, savedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func display(_ key: String, _ name: String) -> WorkspaceDisplay {
        WorkspaceDisplay(key: key, name: name, frame: ScreenRect(x: 0, y: 0, w: 100, h: 100))
    }

    func testListsWorkspacesPerDisplayInDisplayOrderWithRunningLabels() {
        let code = workspace("Code", on: "d1"), call = workspace("Call", on: "d1"), mail = workspace("Mail", on: "d2")
        let saved = ["d1": [code, call], "d2": [mail]]
        let sections = WorkspacePickerModel.sections(
            displays: [display("d1", "Ultrawide"), display("d2", "Laptop")],
            workspaces: { saved[$0] ?? [] },
            activeID: { $0 == "d1" ? call.id : nil }
        )
        XCTAssertEqual(sections.map(\.displayName), ["Ultrawide", "Laptop"])
        XCTAssertEqual(sections[0].entries.map(\.workspace.name), ["Code", "Call"])
        XCTAssertEqual(sections[0].entries.map(\.isActive), [false, true])
        XCTAssertEqual(sections[1].entries.map(\.isActive), [false])
        let labels = sections.flatMap(\.entries).map(\.label)
        XCTAssertEqual(labels, SwitcherLabels.assign(count: 3))
        XCTAssertEqual(sections[1].entries[0].display.key, "d2")
    }

    func testLeavesOutDisplaysWithoutWorkspaces() {
        let mail = workspace("Mail", on: "d2")
        let sections = WorkspacePickerModel.sections(
            displays: [display("d1", "Ultrawide"), display("d2", "Laptop")],
            workspaces: { $0 == "d2" ? [mail] : [] },
            activeID: { _ in nil }
        )
        XCTAssertEqual(sections.map(\.displayName), ["Laptop"])
        XCTAssertEqual(sections[0].entries.map(\.label), SwitcherLabels.assign(count: 1))
    }

    func testNoWorkspacesAnywhereGivesNoSections() {
        let sections = WorkspacePickerModel.sections(
            displays: [display("d1", "Ultrawide")], workspaces: { _ in [] }, activeID: { _ in nil }
        )
        XCTAssertTrue(sections.isEmpty)
    }

    func testPanelSizeGrowsWithRowsAndFitsTheEmptyMessage() {
        let empty = WorkspacePickerLayout.panelSize(sections: [])
        XCTAssertEqual(empty, WorkspacePickerLayout.emptyPanelSize)
        let one = WorkspacePickerLayout.panelSize(sectionRowCounts: [1])
        let three = WorkspacePickerLayout.panelSize(sectionRowCounts: [2, 1])
        XCTAssertGreaterThan(three.height, one.height)
        // Two more rows, one more display heading, one gap between the displays.
        XCTAssertEqual(three.height - one.height,
                       2 * WorkspacePickerLayout.rowHeight + WorkspacePickerLayout.headerHeight + WorkspacePickerLayout.sectionGap)
    }
}
