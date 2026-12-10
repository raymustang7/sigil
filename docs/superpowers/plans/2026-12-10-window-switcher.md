# Window Switcher With Previews Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace Sigil's text window switcher with a glass panel of large window previews, ranked by visibility and activity, where typing a hint letter focuses a window.

**Architecture:** A background `WindowActivityTracker` keeps per-window history (most-recently-used order, title changes, content samples, cached thumbnails). On the hotkey, `WindowSwitcherController` asks it for a fresh snapshot, ranks windows with the pure functions in `WindowScore`, lays tiles out with the pure `SwitcherGridLayout`, and shows them in `SwitcherPanelController`. Everything that can be pure (scoring, occlusion share, audio owner resolution, layout, labels, window matching, activity state) is a pure type with unit tests; system access sits in thin wrappers.

**Tech Stack:** Swift 5 language mode, AppKit, ApplicationServices (Accessibility), CoreGraphics window list, ScreenCaptureKit, CoreAudio, XCTest. No third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-10-window-switcher-design.md`

## Global Constraints

- Minimum macOS is 14 for the whole app (`Package.swift`, `bundle/Info.plist`).
- No dependencies beyond the macOS SDK. No private calls (`CGS…`, `_AXUIElementGetWindow`, `responsibility_get_pid_responsible_for_pid`).
- Only on-screen windows are listed: in the window server's on-screen list, layer 0, not Sigil's own, at least 40×40 pt, alpha > 0.01. No minimized or other-Space windows.
- Never read tab labels, accessibility descriptions or other display strings to infer activity.
- Window images stay in memory. Never write them to disk or to `Log`.
- Hint mode must keep working with Accessibility permission alone. Screen Recording is requested only when the switcher hotkey is first pressed.
- All keyboard input comes through `InputTap` / `InputCoordinator`. The panel never becomes key and ignores the mouse.
- Scoring constants live at the top of `Sources/Sigil/WindowScore.swift`, with these values: recency 50, audio 20, content 15, title 10, `recencyStep` 0.8, `titleFadeSeconds` 120, `visibleAreaThreshold` 0.25.
- Tracker idle cost: under 1 % of one core on average with about 15 windows. Sampling interval may not exceed 3 s; if the budget needs more, set `backgroundSampling = false`.
- Work on branch `feat/window-switcher`. Run `swift build` and `swift test` before every commit.

## Review Focus

1. **A window closes while the panel is open, then its letter is typed.** Expected: the panel closes and nothing crashes; the app is activated only if it is still running. Pinned in Task 9 (`WindowMatchTests.testNoCloseMatchReturnsNil`).
2. **No other window on screen (empty list, or only the current window).** Expected: a small panel saying "No other windows", `Return` does nothing, `Esc` closes. Pinned in Task 7 (`testEmptyInputGivesEmptyGrid`) and Task 2 (`testSortedEmptyIsEmpty`).
3. **More windows than fit, or more than 26.** Expected: lowest-ranked left out with "+N more"; labels stay prefix-free and unambiguous. Pinned in Task 7 (`testOverflowHidesLowestRanked`, `testMoreThan26LabelsArePrefixFree`).
4. **Degenerate window geometry (zero or huge height/width, NaN aspect).** Expected: tile clamped to the allowed aspect range, never a zero-size or infinite frame. Pinned in Task 7 (`testDegenerateAspectsAreClamped`) and Task 3 (`testZeroAreaRectHasZeroShare`).
5. **Two windows of one app with identical frames.** Expected: the typed tile focuses the window with the matching title, not whichever comes first. Pinned in Task 9 (`testIdenticalFramesDisambiguateByTitle`).

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/Sigil/WindowScore.swift` (new) | Config constants at top; `WindowPart`, `WindowSignals`, `WindowCandidate`; pure scoring, markers, sorting |
| `Sources/Sigil/Occlusion.swift` (new) | Pure rectangle subtraction and uncovered-share maths, shared with `AccessibilityScanner` |
| `Sources/Sigil/WindowCatalog.swift` (new) | Lists on-screen windows with title, bounds, z-order, uncovered share |
| `Sources/Sigil/AudioActivity.swift` (new) | Which processes output audio; pure resolution to window-owning PIDs |
| `Sources/Sigil/WindowCapture.swift` (new) | Screen Recording permission, ScreenCaptureKit captures, `ImageDiff` |
| `Sources/Sigil/WindowActivityTracker.swift` (new) | Pure `ActivityState` + the timer-driven tracker that feeds it |
| `Sources/Sigil/SwitcherGridLayout.swift` (new) | Pure grid layout and `SwitcherLabels` |
| `Sources/Sigil/SwitcherPanel.swift` (new) | `SwitcherPanelController` and its glass tile view |
| `Sources/Sigil/SwitcherOverlay.swift` (deleted in Task 9) | Old text palette |
| `Sources/Sigil/WindowSwitcher.swift` (rewritten) | `WindowMatch` (pure) and focusing a window |
| `Sources/Sigil/WindowSwitcherController.swift` (rewritten) | Hotkey mode: open, key handling, close |
| `Sources/Sigil/InputCoordinator.swift`, `AccessibilityScanner.swift`, `AppDelegate.swift` (modified) | Wiring, shared occlusion, tracker start |
| `Tests/SigilTests/*Tests.swift` (new) | One test file per pure type |

---

### Task 1: Recording-indicator test and macOS 14 floor

**Files:**
- Create (throwaway, not committed): `<scratch>/indicator-test.swift`
- Modify: `Package.swift`, `bundle/Info.plist`, any file with `#available(macOS 14` (currently `Sources/Sigil/WindowSwitcher.swift`)
- Modify: `docs/superpowers/specs/2026-12-10-window-switcher-design.md` (record the result)

**Interfaces:**
- Produces: the decision `backgroundSampling` = `true` or `false`, used as a constant in Task 2.

- [ ] **Step 1: Write the throwaway test program.** It uses `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)` to list windows, then every 2 s for 90 s calls `SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow:), configuration:)` for each layer-0 window at 320 px width, discarding the images, and prints the capture count per tick.
- [ ] **Step 2: Build and run it** with `swiftc -O indicator-test.swift -o indicator-test && ./indicator-test`. The owner grants Screen Recording to the hosting terminal if asked.
- [ ] **Step 3: Owner observes the menu bar for the full 90 s** and reports one of: no indicator, indicator flashes briefly per tick, indicator stays lit.
- [ ] **Step 4: Record the result** in the spec's "Recording indicator" constraint. Decision: stays lit or flashes every tick → `backgroundSampling = false`; no indicator → `true`.
- [ ] **Step 5: Raise the floor.** `Package.swift` → `.macOS(.v14)`; `Info.plist` `LSMinimumSystemVersion` → `14.0`; delete `#available(macOS 14.0, *)` branches, keeping the macOS 14 path.
- [ ] **Step 6: Verify.** Run `swift build && swift test`. Expected: build succeeds, all existing tests pass.
- [ ] **Step 7: Commit** `chore: raise minimum macOS to 14; record capture-indicator result`.

### Task 2: Scoring (`WindowScore.swift`)

**Files:**
- Create: `Sources/Sigil/WindowScore.swift`
- Test: `Tests/SigilTests/WindowScoreTests.swift`

**Interfaces:**
- Produces:

```swift
enum WindowScoreConfig {            // first thing in the file, each with a doc comment
    static let recencyWeight = 50.0
    static let audioWeight = 20.0
    static let contentWeight = 15.0
    static let titleWeight = 10.0
    static let recencyStep = 0.8
    static let titleFadeSeconds = 120.0
    static let contentSampleWindow = 5
    static let contentMarkerThreshold = 0.2
    static let visibleAreaThreshold = 0.25
    static let sampleInterval: TimeInterval = 2.0
    static let backgroundSampling = true   // value from Task 1
}
enum WindowPart: Int { case visible = 0, covered = 1 }
struct WindowSignals: Equatable {
    var recencyRank: Int?                 // 0 = most recently used other than current; nil = never used
    var audio: Bool
    var contentChangeShare: Double        // 0…1
    var secondsSinceTitleChange: Double?  // nil = never changed
}
struct WindowCandidate: Equatable {
    let id: CGWindowID
    let part: WindowPart
    let isCurrent: Bool
    let zIndex: Int                       // 0 = frontmost
    let signals: WindowSignals
}
enum WindowScore {
    static func score(_ s: WindowSignals) -> Double
    static func markers(_ s: WindowSignals) -> (audio: Bool, activity: Bool)
    static func sorted(_ candidates: [WindowCandidate]) -> [WindowCandidate]
}
```

- [ ] **Step 1: Write the failing tests**

```swift
private func sig(rank: Int? = nil, audio: Bool = false, content: Double = 0, title: Double? = nil) -> WindowSignals {
    WindowSignals(recencyRank: rank, audio: audio, contentChangeShare: content, secondsSinceTitleChange: title)
}
private func cand(_ id: CGWindowID, _ part: WindowPart, current: Bool = false, z: Int = 0, _ s: WindowSignals) -> WindowCandidate {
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
    XCTAssertFalse(WindowScore.markers(sig(content: 0.2)).activity)   // must exceed threshold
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
    let c = cand(3, .covered, z: 9, sig(rank: 1))                        // 40
    let d = cand(4, .covered, z: 0, sig(rank: nil, audio: true, content: 1, title: 60)) // 20+15+5 = 40
    XCTAssertEqual(WindowScore.sorted([d, c]).map(\.id), [3, 4])       // equal score: a used window beats a never-used one
}
func testSortedEmptyIsEmpty() {
    XCTAssertEqual(WindowScore.sorted([]), [])
}
```

- [ ] **Step 2: Run** `swift test --filter WindowScoreTests`. Expected: FAIL, types not defined.
- [ ] **Step 3: Implement the file.** Title value is `max(0, 1 - seconds / titleFadeSeconds)`. Sort key in order: part, `isCurrent` (false first), score descending, `recencyRank` ascending with `nil` last, `zIndex` ascending.
- [ ] **Step 4: Run** `swift test --filter WindowScoreTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(switcher): window scoring with configurable weights`.

### Task 3: Occlusion share and window catalog

**Files:**
- Create: `Sources/Sigil/Occlusion.swift`, `Sources/Sigil/WindowCatalog.swift`
- Modify: `Sources/Sigil/AccessibilityScanner.swift:333-408` (use `Occlusion`; delete its private `subtract`)
- Test: `Tests/SigilTests/OcclusionTests.swift`

**Interfaces:**
- Consumes: `WindowPart`, `WindowScoreConfig.visibleAreaThreshold` (Task 2).
- Produces:

```swift
enum Occlusion {
    static func subtract(_ rect: CGRect, _ cover: CGRect) -> [CGRect]
    static func uncoveredFragments(of rect: CGRect, covers: [CGRect]) -> [CGRect]
    static func uncoveredShare(of rect: CGRect, covers: [CGRect]) -> Double   // 0…1
}
struct WindowInfo: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let appName: String
    let title: String          // "" when the window server gives none
    let bounds: CGRect         // global, top-left origin (same space as AX)
    let zIndex: Int            // 0 = frontmost
    let uncoveredShare: Double
    var part: WindowPart { WindowCatalog.part(forUncoveredShare: uncoveredShare) }
}
enum WindowCatalog {
    static func part(forUncoveredShare share: Double) -> WindowPart
    static func onScreenWindows() -> [WindowInfo]   // front-to-back
}
```

- [ ] **Step 1: Write the failing tests**

```swift
let r = CGRect(x: 0, y: 0, width: 100, height: 100)
func testUncoveredWhenNoCovers() { XCTAssertEqual(Occlusion.uncoveredShare(of: r, covers: []), 1, accuracy: 1e-9) }
func testHalfCovered() {
    XCTAssertEqual(Occlusion.uncoveredShare(of: r, covers: [CGRect(x: 50, y: 0, width: 200, height: 100)]), 0.5, accuracy: 1e-9)
}
func testOverlappingCoversAreNotDoubleCounted() {
    let covers = [CGRect(x: 0, y: 0, width: 60, height: 100), CGRect(x: 40, y: 0, width: 40, height: 100)]
    XCTAssertEqual(Occlusion.uncoveredShare(of: r, covers: covers), 0.2, accuracy: 1e-9)
}
func testFullyCovered() { XCTAssertEqual(Occlusion.uncoveredShare(of: r, covers: [r.insetBy(dx: -5, dy: -5)]), 0, accuracy: 1e-9) }
func testZeroAreaRectHasZeroShare() { XCTAssertEqual(Occlusion.uncoveredShare(of: .zero, covers: []), 0, accuracy: 1e-9) }
func testPartThreshold() {
    XCTAssertEqual(WindowCatalog.part(forUncoveredShare: 0.25), .visible)
    XCTAssertEqual(WindowCatalog.part(forUncoveredShare: 0.249), .covered)
}
```

- [ ] **Step 2: Run** `swift test --filter OcclusionTests`. Expected: FAIL.
- [ ] **Step 3: Implement `Occlusion`** by moving the scanner's `subtract` there unchanged; `uncoveredShare` = summed fragment area ÷ rect area (0 for zero area). Update the scanner's `hasUncoveredArea` to call `Occlusion.uncoveredFragments` and keep its 6 pt sliver rule.
- [ ] **Step 4: Implement `WindowCatalog.onScreenWindows()`** from `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)` with the filters in Global Constraints. `id` from `kCGWindowNumber`, `title` from `kCGWindowName`, `appName` from `NSRunningApplication(processIdentifier:)?.localizedName` falling back to `kCGWindowOwnerName`. Covers for a window are the bounds of all listed windows in front of it.
- [ ] **Step 5: Run** `swift test`. Expected: PASS, including the existing scanner-dependent tests.
- [ ] **Step 6: Commit** `feat(switcher): on-screen window catalog with uncovered share`.

### Task 4: Audio activity

**Files:**
- Create: `Sources/Sigil/AudioActivity.swift`
- Test: `Tests/SigilTests/AudioActivityTests.swift`

**Interfaces:**
- Produces:

```swift
enum AudioActivity {
    /// PIDs whose CoreAudio process object reports running output.
    static func outputtingPIDs() -> [pid_t]
    /// Walks each audio PID up `parent` until a PID in `windowOwners`. Pure.
    static func owners(of audioPIDs: [pid_t], windowOwners: Set<pid_t>, parent: (pid_t) -> pid_t?) -> Set<pid_t>
    /// The one entry point the tracker uses; a later, more precise source replaces this.
    static func pidsPlayingAudio(windowOwners: Set<pid_t>) -> Set<pid_t>
}
```

- [ ] **Step 1: Write the failing tests**

```swift
func tree(_ m: [pid_t: pid_t]) -> (pid_t) -> pid_t? { { m[$0] } }
func testHelperResolvesToParentApp() {     // measured: Chrome audio helper 90881 → Chrome 90822
    XCTAssertEqual(AudioActivity.owners(of: [90881], windowOwners: [90822, 500], parent: tree([90881: 90822, 90822: 1])), [90822])
}
func testAudioProcessThatOwnsWindowsIsItsOwnOwner() {
    XCTAssertEqual(AudioActivity.owners(of: [700], windowOwners: [700], parent: tree([700: 1])), [700])
}
func testLaunchdParentGivesNoOwner() {     // XPC-service helpers
    XCTAssertEqual(AudioActivity.owners(of: [800], windowOwners: [900], parent: tree([800: 1])), [])
}
func testCycleAndMissingParentTerminate() {
    XCTAssertEqual(AudioActivity.owners(of: [10], windowOwners: [99], parent: tree([10: 11, 11: 10])), [])
    XCTAssertEqual(AudioActivity.owners(of: [20], windowOwners: [99], parent: tree([:])), [])
}
```

- [ ] **Step 2: Run** `swift test --filter AudioActivityTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** `owners` stops at PID ≤ 1, at a missing parent, or after 16 hops. `outputtingPIDs` reads `kAudioHardwarePropertyProcessObjectList`, then `kAudioProcessPropertyPID` and `kAudioProcessPropertyIsRunningOutput` per object. The live parent lookup uses `sysctl` `KERN_PROC_PID` (`kp_eproc.e_ppid`).
- [ ] **Step 4: Run** `swift test --filter AudioActivityTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(switcher): resolve audio output to window-owning apps`.

### Task 5: Capture and image difference

**Files:**
- Create: `Sources/Sigil/WindowCapture.swift`
- Test: `Tests/SigilTests/ImageDiffTests.swift`

**Interfaces:**
- Produces:

```swift
enum WindowCapture {
    static var hasPermission: Bool                 // CGPreflightScreenCaptureAccess()
    static func requestPermission()                // CGRequestScreenCaptureAccess()
    /// Captures each window scaled to at most `maxPixelHeight`. Windows that fail are absent.
    static func capture(windowIDs: [CGWindowID], maxPixelHeight: Int) async -> [CGWindowID: CGImage]
}
enum ImageDiff {
    static let side = 16                           // signature is side × side grayscale bytes
    static let noiseThreshold = 2.0                // mean absolute difference per byte
    static func signature(_ image: CGImage) -> [UInt8]
    static func differs(_ a: [UInt8], _ b: [UInt8]) -> Bool
}
```

- [ ] **Step 1: Write the failing tests** using a helper `solid(_ gray: UInt8, w: Int, h: Int) -> CGImage` drawn into a grayscale `CGContext`:

```swift
func testSignatureLength() { XCTAssertEqual(ImageDiff.signature(solid(10, w: 300, h: 200)).count, 256) }
func testIdenticalImagesDoNotDiffer() {
    XCTAssertFalse(ImageDiff.differs(ImageDiff.signature(solid(80, w: 300, h: 200)), ImageDiff.signature(solid(80, w: 300, h: 200))))
}
func testNoiseBelowThresholdIsIgnored() {
    XCTAssertFalse(ImageDiff.differs(ImageDiff.signature(solid(80, w: 64, h: 64)), ImageDiff.signature(solid(81, w: 64, h: 64))))
}
func testRealChangeDiffers() {
    XCTAssertTrue(ImageDiff.differs(ImageDiff.signature(solid(80, w: 64, h: 64)), ImageDiff.signature(solid(120, w: 64, h: 64))))
}
func testMismatchedLengthsDiffer() { XCTAssertTrue(ImageDiff.differs([1, 2], [1])) }
```

- [ ] **Step 2: Run** `swift test --filter ImageDiffTests`. Expected: FAIL.
- [ ] **Step 3: Implement `ImageDiff`** (draw the image into a 16×16 8-bit gray context) **and `WindowCapture.capture`** (one `SCShareableContent` fetch, then `SCScreenshotManager.captureImage` per matching `SCWindow` in a task group; `SCStreamConfiguration` sized to keep the window's aspect at `maxPixelHeight`, `showsCursor = false`). Never log or persist images.
- [ ] **Step 4: Run** `swift test --filter ImageDiffTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(switcher): window capture and image difference`.

### Task 6: Activity tracker

**Files:**
- Create: `Sources/Sigil/WindowActivityTracker.swift`
- Test: `Tests/SigilTests/ActivityStateTests.swift`

**Interfaces:**
- Consumes: `WindowSignals`, `WindowScoreConfig` (Task 2); `WindowInfo`, `WindowCatalog` (Task 3); `AudioActivity.pidsPlayingAudio` (Task 4); `WindowCapture`, `ImageDiff` (Task 5).
- Produces:

```swift
struct ActivityState {
    mutating func seed(zOrder: [CGWindowID])                 // only fills an empty MRU list
    mutating func noteFront(_ id: CGWindowID)
    mutating func noteTitle(_ id: CGWindowID, _ title: String, now: TimeInterval)
    mutating func noteSample(_ id: CGWindowID, signature: [UInt8])
    mutating func prune(live: Set<CGWindowID>)
    func signals(for id: CGWindowID, current: CGWindowID?, audio: Bool, now: TimeInterval) -> WindowSignals
}
final class WindowActivityTracker {
    struct Snapshot {
        let windows: [WindowInfo]                    // fresh, front-to-back
        let signals: [CGWindowID: WindowSignals]
        let currentID: CGWindowID?
        let thumbnails: [CGWindowID: CGImage]        // may be empty
    }
    static let thumbnailPixelHeight = 360
    func start()                                     // no-op until Screen Recording is granted
    func stop()
    func noteKeystroke()                             // cheap; refreshes "front window was just used"
    func snapshot(completion: @escaping (Snapshot) -> Void)   // completion on main
}
```

- [ ] **Step 1: Write the failing tests**

```swift
func testSeedThenFrontGivesRanksExcludingCurrent() {
    var s = ActivityState(); s.seed(zOrder: [1, 2, 3]); s.noteFront(3)
    XCTAssertEqual(s.signals(for: 1, current: 3, audio: false, now: 0).recencyRank, 0)
    XCTAssertEqual(s.signals(for: 2, current: 3, audio: false, now: 0).recencyRank, 1)
    XCTAssertNil(s.signals(for: 9, current: 3, audio: false, now: 0).recencyRank)      // never used
}
func testSeedDoesNotOverwriteHistory() {
    var s = ActivityState(); s.seed(zOrder: [1, 2]); s.noteFront(2); s.seed(zOrder: [1, 2])
    XCTAssertEqual(s.signals(for: 2, current: nil, audio: false, now: 0).recencyRank, 0)
}
func testFirstTitleIsNotAChange() {
    var s = ActivityState(); s.noteTitle(1, "Inbox", now: 100)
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
    for sigBytes in [b, b, a, a, a] { s.noteSample(1, signature: sigBytes) }       // changed, same, changed, same, same
    XCTAssertEqual(s.signals(for: 1, current: nil, audio: false, now: 0).contentChangeShare, 0.4, accuracy: 1e-9)
}
func testPruneDropsClosedWindows() {
    var s = ActivityState(); s.seed(zOrder: [1, 2]); s.prune(live: [2])
    XCTAssertNil(s.signals(for: 1, current: nil, audio: false, now: 0).recencyRank)
    XCTAssertEqual(s.signals(for: 2, current: nil, audio: false, now: 0).recencyRank, 0)
}
func testAudioFlagPassesThrough() {
    XCTAssertTrue(ActivityState().signals(for: 1, current: nil, audio: true, now: 0).audio)
}
```

- [ ] **Step 2: Run** `swift test --filter ActivityStateTests`. Expected: FAIL.
- [ ] **Step 3: Implement `ActivityState`.** Content share = changed comparisons among the last `contentSampleWindow` ÷ `contentSampleWindow`.
- [ ] **Step 4: Run** `swift test --filter ActivityStateTests`. Expected: PASS.
- [ ] **Step 5: Implement `WindowActivityTracker`** on its own serial queue. Each tick (`sampleInterval`): read `WindowCatalog.onScreenWindows()`, `prune`, `seed` once, `noteTitle` for each, `noteFront` for the front window (first listed window owned by `NSWorkspace.shared.frontmostApplication`). If `backgroundSampling`, capture all windows at `thumbnailPixelHeight`, keep them as thumbnails, and `noteSample` each signature; if not, skip capture entirely. `snapshot` re-reads the catalog and `AudioActivity.pidsPlayingAudio`, builds signals, and returns on main. Pause the timer on `NSWorkspace.screensDidSleepNotification` / `sessionDidResignActiveNotification`; resume on the wake/active counterparts. `start()` does nothing while `WindowCapture.hasPermission` is false and is safe to call again later.
- [ ] **Step 6: Run** `swift build && swift test`. Expected: PASS.
- [ ] **Step 7: Commit** `feat(switcher): background window activity tracker`.

### Task 7: Grid layout and labels

**Files:**
- Create: `Sources/Sigil/SwitcherGridLayout.swift`
- Test: `Tests/SigilTests/SwitcherGridLayoutTests.swift`

**Interfaces:**
- Consumes: `HintGenerator` (existing).
- Produces:

```swift
enum SwitcherGridLayout {
    static let maxPanelWidthShare: CGFloat = 0.88
    static let maxPanelHeightShare: CGFloat = 0.80
    static let maxTileHeight: CGFloat = 220
    static let minTileHeight: CGFloat = 110
    static let minAspect: CGFloat = 0.6           // width ÷ height
    static let maxAspect: CGFloat = 2.2
    static let gap: CGFloat = 14
    static let titleLineHeight: CGFloat = 22
    static let padding: CGFloat = 20
    struct Result: Equatable {
        let tileHeight: CGFloat
        let previewFrames: [CGRect]               // one per shown window, panel coords, top-left origin
        let panelSize: CGSize
        let hiddenCount: Int                      // windows dropped from the end
    }
    static func layout(aspects: [CGFloat], displaySize: CGSize) -> Result
}
enum SwitcherLabels {
    static func assign(count: Int) -> [String]    // index i = label of the i-th ranked window
    enum Match: Equatable { case exact(Int), partial, none }
    static func resolve(typed: String, labels: [String]) -> Match
}
```

- [ ] **Step 1: Write the failing tests**

```swift
let display = CGSize(width: 1728, height: 1117)
func testEmptyInputGivesEmptyGrid() {
    let r = SwitcherGridLayout.layout(aspects: [], displaySize: display)
    XCTAssertEqual(r.previewFrames, []); XCTAssertEqual(r.hiddenCount, 0)
}
func testFewWindowsUseMaxHeightInOneRow() {
    let r = SwitcherGridLayout.layout(aspects: [1.6, 1.6, 1.6], displaySize: display)
    XCTAssertEqual(r.tileHeight, 220)
    XCTAssertEqual(Set(r.previewFrames.map(\.minY)).count, 1)
    XCTAssertEqual(r.previewFrames[0].width, 352, accuracy: 0.5)
}
func testManyWindowsWrapAndShrinkWithinPanelLimits() {
    let r = SwitcherGridLayout.layout(aspects: Array(repeating: 1.6, count: 14), displaySize: display)
    XCTAssertEqual(r.hiddenCount, 0)
    XCTAssertGreaterThan(Set(r.previewFrames.map(\.minY)).count, 1)
    XCTAssertLessThanOrEqual(r.panelSize.width, display.width * 0.88 + 0.5)
    XCTAssertLessThanOrEqual(r.panelSize.height, display.height * 0.80 + 0.5)
    XCTAssertGreaterThanOrEqual(r.tileHeight, 110)
}
func testRowsAreCentred() {
    let r = SwitcherGridLayout.layout(aspects: [1.6, 1.6, 1.6], displaySize: display)
    let left = r.previewFrames.first!.minX, right = r.panelSize.width - r.previewFrames.last!.maxX
    XCTAssertEqual(left, right, accuracy: 0.5)
}
func testOverflowHidesLowestRanked() {
    let r = SwitcherGridLayout.layout(aspects: Array(repeating: 2.2, count: 80), displaySize: CGSize(width: 1366, height: 768))
    XCTAssertEqual(r.tileHeight, 110)
    XCTAssertGreaterThan(r.hiddenCount, 0)
    XCTAssertEqual(r.previewFrames.count + r.hiddenCount, 80)
}
func testDegenerateAspectsAreClamped() {
    let r = SwitcherGridLayout.layout(aspects: [0, .infinity, .nan, -3], displaySize: display)
    for f in r.previewFrames {
        XCTAssertTrue(f.width.isFinite && f.width > 0)
        XCTAssertGreaterThanOrEqual(f.width / f.height, 0.6 - 1e-6)
        XCTAssertLessThanOrEqual(f.width / f.height, 2.2 + 1e-6)
    }
}
func testLabelsFollowHomeRowInRankOrder() {
    XCTAssertEqual(SwitcherLabels.assign(count: 4), ["A", "S", "D", "F"])
    XCTAssertEqual(SwitcherLabels.assign(count: 0), [])
}
func testMoreThan26LabelsArePrefixFree() {
    let labels = SwitcherLabels.assign(count: 40)
    XCTAssertEqual(Set(labels).count, 40)
    for a in labels { for b in labels where a != b { XCTAssertFalse(b.hasPrefix(a)) } }
    XCTAssertLessThanOrEqual(labels[0].count, labels[39].count)   // best ranks get the shortest labels
}
func testResolve() {
    XCTAssertEqual(SwitcherLabels.resolve(typed: "S", labels: ["A", "S"]), .exact(1))
    XCTAssertEqual(SwitcherLabels.resolve(typed: "A", labels: ["AS", "AD", "F"]), .partial)
    XCTAssertEqual(SwitcherLabels.resolve(typed: "Z", labels: ["A", "S"]), .none)
}
```

- [ ] **Step 2: Run** `swift test --filter SwitcherGridLayoutTests`. Expected: FAIL.
- [ ] **Step 3: Implement `layout`.** Non-finite or non-positive aspects become 1.6 before clamping. Try tile heights from `maxTileHeight` down to `minTileHeight` in 2 pt steps: flow tiles greedily into rows no wider than `displaySize.width × maxPanelWidthShare − 2 × padding`; accept the first height whose rows (each `titleLineHeight + tileHeight`, separated by `gap`, plus `2 × padding`) fit `displaySize.height × maxPanelHeightShare`. At `minTileHeight`, drop windows from the end until it fits. Panel width is the widest row plus padding; each row is centred in it.
- [ ] **Step 4: Implement `SwitcherLabels`.** Up to 26: the first `count` characters of `HintGenerator.defaultAlphabet`. Above 26: `HintGenerator(alphabet: HintGenerator.defaultAlphabet).generate(count:)`, re-sorted by length, then by alphabet position of each character.
- [ ] **Step 5: Run** `swift test --filter SwitcherGridLayoutTests`. Expected: PASS.
- [ ] **Step 6: Commit** `feat(switcher): grid layout and rank-ordered labels`.

### Task 8: Glass panel

**Files:**
- Create: `Sources/Sigil/SwitcherPanel.swift` (the old `SwitcherOverlay.swift` stays until Task 9, so this task builds on its own)

**Interfaces:**
- Consumes: `SwitcherGridLayout.Result` (Task 7), `WindowPart` (Task 2).
- Produces:

```swift
struct SwitcherTile {
    let id: CGWindowID
    let label: String
    let title: String            // window title, or app name when untitled
    let appIcon: NSImage?
    var preview: CGImage?
    let part: WindowPart
    let audio: Bool
    let activity: Bool
}
final class SwitcherPanelController {
    func show(tiles: [SwitcherTile], layout: SwitcherGridLayout.Result, typed: String, on screen: NSScreen)
    func setTyped(_ typed: String)                         // dims tiles whose label no longer matches
    func setPreview(_ image: CGImage, for id: CGWindowID)
    func showPermissionNotice(on screen: NSScreen)
    func hide()
}
```

- [ ] **Step 1: Implement the panel.** Borderless non-activating `NSPanel`, level `.statusBar`, `ignoresMouseEvents = true`, same collection behaviour as today. Content is an `NSVisualEffectView` (`material = .hudWindow`, `blendingMode = .behindWindow`, `state = .active`, corner radius 16, masked) centred on `screen.visibleFrame`. Behind it, a second borderless window covering `screen.frame` filled with black at 12 % alpha.
- [ ] **Step 2: Implement tile drawing.** Per tile: title line above the preview (16 pt app icon, title in 12 pt medium using `NSColor.labelColor`, truncated in the middle; markers `♪` then `●` at the right end in `NSColor.systemGreen`); preview drawn aspect-fit in its frame with a 6 pt corner radius and hairline border; hint label on the preview's top-left using the same font, colours and radius as `OverlayView`'s hint badge. A tile without a preview draws the app icon at 64 pt, centred. `.covered` tiles draw the preview at 72 % opacity and the title in `secondaryLabelColor`. `layout.hiddenCount > 0` adds "+N more" in `secondaryLabelColor`, bottom-right inside the padding. Zero tiles shows "No other windows".
- [ ] **Step 3: Implement the permission notice**, same glass, 420 pt wide, exact copy: title "Window switcher needs Screen Recording", body "Sigil shows a preview of each window. Allow it in System Settings → Privacy & Security → Screen Recording, then press Control + Shift + Space again.", footer "Esc to close".
- [ ] **Step 4: Verify.** Run `swift build && swift test`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(switcher): glass preview panel`.

### Task 9: Controller, focusing, wiring, removal of the old switcher

**Files:**
- Rewrite: `Sources/Sigil/WindowSwitcher.swift`, `Sources/Sigil/WindowSwitcherController.swift`
- Delete: `Sources/Sigil/SwitcherOverlay.swift`
- Modify: `Sources/Sigil/InputCoordinator.swift` (own the tracker; forward keystrokes), `Sources/Sigil/AppDelegate.swift` (start the tracker after Accessibility is granted)
- Test: `Tests/SigilTests/WindowMatchTests.swift`

**Interfaces:**
- Consumes: everything produced by Tasks 2–8.
- Produces:

```swift
enum WindowMatch {
    static let maxFrameDelta: CGFloat = 12
    /// Index of the candidate closest to `bounds` (sum of |Δx|,|Δy|,|Δw|,|Δh| ≤ maxFrameDelta);
    /// among candidates within 1 pt of the best, the one whose title equals `title` wins.
    static func best(candidates: [(frame: CGRect, title: String)], bounds: CGRect, title: String) -> Int?
}
enum WindowSwitcher {
    /// Activates the app and raises the matching window. Returns false if the app is gone.
    @discardableResult static func focus(_ window: WindowInfo) -> Bool
}
final class WindowSwitcherController {
    init(tracker: WindowActivityTracker)
    var isActive: Bool { get }
    func isActivationHotkey(_ stroke: KeyStroke) -> Bool    // Control + Shift + Space, unchanged
    func activate()
    func handle(_ stroke: KeyStroke) -> Bool
}
```

- [ ] **Step 1: Write the failing tests**

```swift
let f = CGRect(x: 100, y: 100, width: 800, height: 600)
func testClosestFrameWins() {
    XCTAssertEqual(WindowMatch.best(candidates: [(f.offsetBy(dx: 300, dy: 0), "a"), (f.offsetBy(dx: 2, dy: 1), "b")], bounds: f, title: "x"), 1)
}
func testIdenticalFramesDisambiguateByTitle() {
    XCTAssertEqual(WindowMatch.best(candidates: [(f, "Inbox"), (f, "YouTube")], bounds: f, title: "YouTube"), 1)
}
func testNoCloseMatchReturnsNil() {
    XCTAssertNil(WindowMatch.best(candidates: [(f.offsetBy(dx: 40, dy: 0), "a")], bounds: f, title: "a"))
    XCTAssertNil(WindowMatch.best(candidates: [], bounds: f, title: "a"))
}
```

- [ ] **Step 2: Run** `swift test --filter WindowMatchTests`. Expected: FAIL.
- [ ] **Step 3: Implement `WindowMatch` and `WindowSwitcher.focus`.** `focus`: return false if `NSRunningApplication(processIdentifier:)` is nil; activate the app; match `AX.windows` of the app (frame via `AX.frame`, title via `kAXTitleAttribute`) with `WindowMatch.best`; if found, perform `kAXRaiseAction` and set `kAXMainAttribute`. No match → the activation alone stands.
- [ ] **Step 4: Implement the controller.**
  - `activate()`: if `!WindowCapture.hasPermission` → `WindowCapture.requestPermission()`, show the permission notice, enter a state where only `Esc` or the hotkey closes. Otherwise call `tracker.start()` then `tracker.snapshot`, build `WindowCandidate`s (`isCurrent` = `snapshot.currentID`), `WindowScore.sorted`, `SwitcherLabels.assign`, `SwitcherGridLayout.layout` for `NSScreen.main`'s `visibleFrame.size` using each window's `bounds.width / bounds.height`, drop the last `hiddenCount` windows, show the panel with cached thumbnails, then request `WindowCapture.capture` for the shown windows at twice the tile height in pixels and feed results to `setPreview` if still active.
  - `handle`: `Esc` or the activation hotkey closes; `Delete` removes the last typed character; `Return`/`Enter` focuses the first tile; a letter appends to the typed string and `SwitcherLabels.resolve` decides: `.exact(i)` → close then focus on the next main-queue turn (as the old controller did), `.partial` → `setTyped`, `.none` → drop the character. Every key is swallowed while active.
  - Log one line per activation with the window count only (no titles, no images).
- [ ] **Step 5: Wire up.** `InputCoordinator` creates one `WindowActivityTracker`, passes it to the controller, calls `tracker.noteKeystroke()` for strokes it does not consume, and exposes `startTracker()`. `AppDelegate` calls it where it starts the input tap.
- [ ] **Step 6: Run** `swift build && swift test`. Expected: PASS. `grep -rn "SwitcherView\|WindowEntry\|WindowSwitcher.filter" Sources` prints nothing.
- [ ] **Step 7: Commit** `feat(switcher): preview switcher replaces the text switcher`.

### Task 10: Manual verification, cost measurement, README

**Files:**
- Modify: `README.md` (Window switcher section, Requirements, component table), `Sources/Sigil/WindowScore.swift` (only if the measurement forces a constant change)

- [ ] **Step 1: Build the app** with `./scripts/bundle.sh` and open `.build/Sigil.app`. Grant Screen Recording when the notice appears; confirm hints worked before granting.
- [ ] **Step 2: Walk the owner's scenario** on the three-display setup and confirm each line:
  - YouTube playing in one Chrome window: every Chrome window shows `♪`; the most recently used Chrome window comes first among them.
  - A Claude window streaming a reply while visible shows `●` (only when `backgroundSampling` is true).
  - A static mail window has no marker.
  - Visible windows precede covered ones; the current window is the last visible tile.
  - A minimized window and a window on another Space do not appear.
  - Close a listed window, then type its letter: the panel closes, nothing crashes.
  - Typing a letter focuses the right window on each display.
- [ ] **Step 3: Measure idle cost.** With about 15 windows open and the switcher closed, run `top -pid $(pgrep -x Sigil) -stats cpu -l 60 -s 1` and average the samples. Expected: under 1 %. If over, raise `sampleInterval` (up to 3.0); if still over, set `backgroundSampling = false` and repeat Step 2.
- [ ] **Step 4: Check panel latency.** Add a temporary `Log.write` of milliseconds from hotkey to `show`; expected under 100 ms. Remove the log line.
- [ ] **Step 5: Update the README**: describe the new switcher, its key table (hotkey, hint letters, `Return`, `Delete`, `Esc`), the Screen Recording requirement, macOS 14, and replace the switcher row in the component table with the new types.
- [ ] **Step 6: Run** `swift build && swift test`. Expected: PASS.
- [ ] **Step 7: Commit** `docs(readme): preview window switcher; tune tracker constants`.
