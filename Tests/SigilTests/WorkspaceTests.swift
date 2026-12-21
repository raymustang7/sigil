import XCTest
@testable import Sigil

final class WorkspaceTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SigilWorkspaceTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    private func workspace(_ name: String, display: String = "d1") -> Workspace {
        Workspace(id: UUID(), name: name, displayKey: display, chromeWindows: [], claudeWindows: [],
                  otherWindows: nil, stack: nil, savedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    // MARK: - Store

    func testStorePersistsAcrossInstances() {
        let store = WorkspaceStore(directory: dir)
        let b = workspace("B"), a = workspace("A"), other = workspace("C", display: "d2")
        [b, a, other].forEach(store.upsert)
        store.setActive(a.id, for: "d1")

        let reloaded = WorkspaceStore(directory: dir)
        XCTAssertEqual(reloaded.workspaces(for: "d1").map(\.name), ["A", "B"])
        XCTAssertEqual(reloaded.workspaces(for: "d2").map(\.name), ["C"])
        XCTAssertEqual(reloaded.activeWorkspace(for: "d1")?.id, a.id)
        XCTAssertNil(reloaded.activeWorkspace(for: "d2"))
    }

    func testUpsertReplacesById() {
        let store = WorkspaceStore(directory: dir)
        var ws = workspace("Old")
        store.upsert(ws)
        ws.name = "New"
        store.upsert(ws)
        XCTAssertEqual(store.workspaces(for: "d1").map(\.name), ["New"])
    }

    func testDeleteClearsActive() {
        let store = WorkspaceStore(directory: dir)
        let ws = workspace("A")
        store.upsert(ws)
        store.setActive(ws.id, for: "d1")
        store.delete(id: ws.id)
        XCTAssertTrue(store.workspaces(for: "d1").isEmpty)
        XCTAssertNil(WorkspaceStore(directory: dir).activeWorkspace(for: "d1"))
    }

    func testImportsLegacyStoreOnceAndLeavesItUntouched() throws {
        let legacyDir = dir.appendingPathComponent("legacy", isDirectory: true)
        let legacy = WorkspaceStore(directory: legacyDir)
        legacy.upsert(workspace("Imported"))
        let legacyFile = legacyDir.appendingPathComponent("workspaces.json")
        let sigilDir = dir.appendingPathComponent("sigil", isDirectory: true)

        let store = WorkspaceStore(directory: sigilDir, legacyFile: legacyFile)
        XCTAssertEqual(store.workspaces(for: "d1").map(\.name), ["Imported"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyFile.path))

        // Once Sigil has its own store, the legacy file is never read again.
        store.delete(id: store.workspaces(for: "d1")[0].id)
        let again = WorkspaceStore(directory: sigilDir, legacyFile: legacyFile)
        XCTAssertTrue(again.workspaces(for: "d1").isEmpty)
    }

    func testMissingLegacyStoreStartsEmpty() {
        let store = WorkspaceStore(directory: dir, legacyFile: dir.appendingPathComponent("nope.json"))
        XCTAssertTrue(store.workspaces(for: "d1").isEmpty)
    }

    // MARK: - Geometry / links

    func testDisplayContainingUsesWindowCentre() {
        let left = WorkspaceDisplay(key: "L", name: "Left", frame: ScreenRect(x: 0, y: 0, w: 1000, h: 800))
        let right = WorkspaceDisplay(key: "R", name: "Right", frame: ScreenRect(x: 1000, y: 0, w: 1000, h: 800))
        let straddling = ScreenRect(x: 900, y: 100, w: 400, h: 300) // centre x = 1100
        XCTAssertEqual(WorkspaceDisplays.display(containing: straddling, in: [left, right])?.key, "R")
        // Off every display falls back to the first one.
        let offscreen = ScreenRect(x: 5000, y: 5000, w: 10, h: 10)
        XCTAssertEqual(WorkspaceDisplays.display(containing: offscreen, in: [left, right])?.key, "L")
    }

    func testClaudeDeepLink() {
        XCTAssertEqual(ClaudeWorkspace.deepLink(for: "https://claude.ai/chat/abc")?.absoluteString,
                       "claude://claude.ai/chat/abc")
        XCTAssertEqual(ClaudeWorkspace.deepLink(for: "claude://claude.ai/chat/abc")?.absoluteString,
                       "claude://claude.ai/chat/abc")
        XCTAssertNil(ClaudeWorkspace.deepLink(for: "https://example.com/chat/abc"))
        XCTAssertNil(ClaudeWorkspace.deepLink(for: "file:///Applications/Claude.app/index.html"))
    }

    func testAppleScriptQuoteEscapes() {
        XCTAssertEqual(AppleScriptRunner.quote(#"a"b\c"#), #""a\"b\\c""#)
    }

    // MARK: - Setting

    func testResaveOnLeaveDefaultsOffAndPersists() {
        let suite = "WorkspaceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(SigilSettings(defaults: defaults).resaveWorkspaceOnLeave)
        SigilSettings(defaults: defaults).resaveWorkspaceOnLeave = true
        XCTAssertTrue(SigilSettings(defaults: defaults).resaveWorkspaceOnLeave)
    }

    // MARK: - Unreadable store

    func testUnreadableStoreIsMovedAsideNotOverwritten() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("workspaces.json")
        try Data("not json at all".utf8).write(to: file)

        let store = WorkspaceStore(directory: dir)
        let kept = try XCTUnwrap(store.unreadableBackup, "the unreadable file must be kept somewhere")
        store.upsert(workspace("New"))

        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "not json at all")
        XCTAssertTrue(kept.lastPathComponent.hasPrefix("workspaces.unreadable-"))
        XCTAssertEqual(WorkspaceStore(directory: dir).workspaces(for: "d1").map(\.name), ["New"])
    }

    func testReadableStoreHasNoBackup() {
        let store = WorkspaceStore(directory: dir)
        store.upsert(workspace("A"))
        XCTAssertNil(WorkspaceStore(directory: dir).unreadableBackup)
    }

    // MARK: - Re-saving the workspace being left

    func testActiveMarkerFromAnEarlierLaunchDoesNotCountAsThisLaunch() {
        let store = WorkspaceStore(directory: dir)
        let a = workspace("A")
        store.upsert(a)
        store.setActive(a.id, for: "d1")
        XCTAssertTrue(store.wasActivatedThisLaunch("d1"))
        XCTAssertFalse(WorkspaceStore(directory: dir).wasActivatedThisLaunch("d1"))
    }

    private func windows(_ count: Int) -> [AppWindowState] {
        (0..<count).map { _ in
            AppWindowState(bundleID: "com.example", appName: "Example", bounds: ScreenRect(x: 0, y: 0, w: 10, h: 10), title: nil)
        }
    }

    func testResavesOnlyAWorkspaceEnteredInThisLaunch() {
        var old = workspace("A"); old.otherWindows = windows(3)
        var new = old; new.otherWindows = windows(2)
        XCTAssertTrue(WorkspaceSwitcher.shouldResave(old: old, new: new, activatedThisLaunch: true))
        XCTAssertFalse(WorkspaceSwitcher.shouldResave(old: old, new: new, activatedThisLaunch: false))
    }

    func testDoesNotResaveAnEmptyDesktopOverASavedLayout() {
        var old = workspace("A"); old.otherWindows = windows(3)
        var empty = old; empty.otherWindows = []
        XCTAssertFalse(WorkspaceSwitcher.shouldResave(old: old, new: empty, activatedThisLaunch: true))
        XCTAssertTrue(WorkspaceSwitcher.shouldResave(old: empty, new: empty, activatedThisLaunch: true),
                      "a workspace that was already empty may stay empty")
    }

    // MARK: - Matching Chrome windows

    func testChromeWindowsAreMatchedByTheirTabsNotTheirOrder() {
        let saved = [["a", "b"], ["c"]]
        let live = [["c", "x"], ["a", "b", "y"]]
        XCTAssertEqual(ChromeWorkspace.assign(saved: saved, live: live), [1, 0])
    }

    func testChromeWindowWithNoSharedTabIsNotReused() {
        XCTAssertEqual(ChromeWorkspace.assign(saved: [["a"]], live: [["x"], ["y"]]), [nil])
    }

    func testEachLiveChromeWindowIsUsedOnceBestOverlapFirst() {
        let saved = [["a", "b"], ["a", "b", "c"]]
        let live = [["a", "b", "c"]]
        XCTAssertEqual(ChromeWorkspace.assign(saved: saved, live: live), [nil, 0])
    }

    func testAppleScriptIsWrappedInATimeout() {
        let wrapped = AppleScriptRunner.withTimeout("tell application \"X\" to launch", seconds: 15)
        XCTAssertEqual(wrapped, "with timeout of 15 seconds\ntell application \"X\" to launch\nend timeout")
    }

    // MARK: - One operation at a time, with a way out

    func testGateAllowsOneOperationAtATime() {
        var gate = OperationGate()
        let first = gate.begin()
        XCTAssertNotNil(first)
        XCTAssertNil(gate.begin(), "busy")
        XCTAssertTrue(gate.finish(first!))
        XCTAssertFalse(gate.isBusy)
        XCTAssertNotNil(gate.begin())
    }

    func testAnOperationThatTimedOutCannotFinishLater() {
        var gate = OperationGate()
        let stuck = gate.begin()!
        XCTAssertTrue(gate.expire(stuck), "the watchdog gives up on it")
        XCTAssertFalse(gate.isBusy)
        let next = gate.begin()!
        XCTAssertFalse(gate.finish(stuck), "the stuck operation answering late must not end the new one")
        XCTAssertTrue(gate.isBusy)
        XCTAssertTrue(gate.finish(next))
    }

    func testWatchdogDoesNothingOnceTheOperationFinished() {
        var gate = OperationGate()
        let token = gate.begin()!
        XCTAssertTrue(gate.finish(token))
        XCTAssertFalse(gate.expire(token))
    }

    // MARK: - Chrome matching, second round

    func testOneSharedTabIsNotEnoughToReuseAWindow() {
        // Both workspaces keep Gmail open; that must not merge them into one window.
        let saved = [["gmail", "p", "q"]]
        let live = [["gmail", "x", "y"]]
        XCTAssertEqual(ChromeWorkspace.assign(saved: saved, live: live), [nil])
    }

    func testNewTabPagesDoNotCountAsSharedTabs() {
        let saved = [["chrome://newtab/", "a"]]
        let live = [["chrome://newtab/", "x"]]
        XCTAssertEqual(ChromeWorkspace.assign(saved: saved, live: live), [nil])
    }

    func testAWindowThisWorkspaceUsedBeforeIsReusedEvenIfEveryTabChanged() {
        let saved = [["a", "b"]]
        let live = [["x"], ["navigated", "elsewhere"]]
        XCTAssertEqual(ChromeWorkspace.assign(saved: saved, live: live, owned: [1]), [1])
    }

    func testOwnWindowsArePairedByTabsAmongThemselves() {
        let saved = [["a"], ["b"]]
        let live = [["b", "z"], ["a"]]
        XCTAssertEqual(ChromeWorkspace.assign(saved: saved, live: live, owned: [0, 1]), [1, 0])
    }

    func testAWindowAnotherWorkspaceUsesIsNeverTaken() {
        let saved = [["a", "b"]]
        let live = [["a", "b"]]
        XCTAssertEqual(ChromeWorkspace.assign(saved: saved, live: live, taken: [0]), [nil])
    }

    // MARK: - Store that cannot be read at all

    func testStoreThatCannotBeReadIsLeftAlone() throws {
        // Something unreadable sits where the file should be (here: a directory).
        let blocked = dir.appendingPathComponent("workspaces.json")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let marker = blocked.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: marker)

        let store = WorkspaceStore(directory: dir)
        store.upsert(workspace("New"))

        XCTAssertTrue(store.isReadOnly)
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "keep")
    }
}
