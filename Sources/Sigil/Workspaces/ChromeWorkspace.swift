import Cocoa

/// Snapshot and restore of Google Chrome windows via AppleScriptRunner.
enum ChromeWorkspace {
    static let bundleID = "com.google.Chrome"

    struct LiveWindow {
        var id: Int
        var bounds: ScreenRect
        var tabURLs: [String]
        var activeIndex: Int  // 1-based
        var minimized = false
    }

    static func isRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Chrome's normal windows. Incognito windows are never read: their addresses must not end
    /// up in a file. Minimized windows are included only on request (restore needs them, to
    /// bring a workspace's own windows back instead of opening duplicates).
    static func liveWindows(includeMinimized: Bool = false) throws -> [LiveWindow] {
        guard isRunning() else { return [] }
        // Field/record separators as AppleScript character literals (ASCII 9 / 10).
        let script = """
        tell application "Google Chrome"
            set fs to (ASCII character 9)
            set rs to (ASCII character 10)
            set out to ""
            repeat with w in windows
                set isMin to minimized of w
                if (mode of w is "normal") and (isMin or visible of w) then
                    set b to bounds of w
                    set minFlag to "0"
                    if isMin then set minFlag to "1"
                    set out to out & "W" & fs & (id of w) & fs & (item 1 of b) & fs & (item 2 of b) & fs & (item 3 of b) & fs & (item 4 of b) & fs & (active tab index of w) & fs & minFlag & rs
                    repeat with t in tabs of w
                        set out to out & "T" & fs & (URL of t) & rs
                    end repeat
                end if
            end repeat
            return out
        end tell
        """
        let text = try AppleScriptRunner.run(script).stringValue ?? ""
        var windows: [LiveWindow] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if parts.first == "W", parts.count >= 7,
               let id = Int(parts[1]), let x1 = Int(parts[2]), let y1 = Int(parts[3]),
               let x2 = Int(parts[4]), let y2 = Int(parts[5]), let active = Int(parts[6]) {
                let minimized = parts.count >= 8 && parts[7] == "1"
                windows.append(LiveWindow(id: id, bounds: ScreenRect(x: x1, y: y1, w: x2 - x1, h: y2 - y1),
                                          tabURLs: [], activeIndex: active, minimized: minimized))
            } else if parts.first == "T", parts.count >= 2, !windows.isEmpty {
                windows[windows.count - 1].tabURLs.append(parts[1])
            }
        }
        return includeMinimized ? windows : windows.filter { !$0.minimized }
    }

    static func snapshot(display: WorkspaceDisplay, displays: [WorkspaceDisplay]) throws -> [ChromeWindowState] {
        try liveWindows()
            .filter { WorkspaceDisplays.display(containing: $0.bounds, in: displays)?.key == display.key }
            .map { w in
                let active = (w.activeIndex >= 1 && w.activeIndex <= w.tabURLs.count) ? w.tabURLs[w.activeIndex - 1] : nil
                return ChromeWindowState(bounds: w.bounds, tabURLs: w.tabURLs, activeURL: active)
            }
    }

    /// Tabs that say nothing about which workspace a window belongs to.
    private static let blankPages: Set<String> = ["", "about:blank", "chrome://newtab/", "chrome://new-tab-page/"]

    /// Which live window each saved window should reuse (an index into `live`), or `nil` to
    /// open a new one. Each live window is used at most once.
    /// - `owned`: live windows this workspace used the last time it was shown in this launch.
    ///   They are reused first, whatever their tabs are now (tabs get navigated).
    /// - `taken`: live windows another workspace used. Never reused here.
    /// - Any other live window is reused only if it holds more than half of the saved window's
    ///   tabs. One shared tab (a mail tab open everywhere) must not merge two workspaces.
    static func assign(saved: [[String]], live: [[String]], owned: Set<Int> = [], taken: Set<Int> = []) -> [Int?] {
        let wanted = saved.map { Set($0).subtracting(blankPages) }
        func shared(_ s: Int, _ l: Int) -> Int { wanted[s].intersection(live[l]).count }

        var result = [Int?](repeating: nil, count: saved.count)
        var usedLive = Set<Int>()
        func take(_ pairs: [(saved: Int, live: Int, shared: Int)]) {
            let ordered = pairs.sorted { a, b in
                if a.shared != b.shared { return a.shared > b.shared }
                return a.saved != b.saved ? a.saved < b.saved : a.live < b.live
            }
            for pair in ordered where result[pair.saved] == nil && !usedLive.contains(pair.live) {
                result[pair.saved] = pair.live
                usedLive.insert(pair.live)
            }
        }

        var ownPairs: [(saved: Int, live: Int, shared: Int)] = []
        for s in saved.indices {
            for l in live.indices where owned.contains(l) { ownPairs.append((s, l, shared(s, l))) }
        }
        take(ownPairs)

        var otherPairs: [(saved: Int, live: Int, shared: Int)] = []
        for s in saved.indices where result[s] == nil {
            for l in live.indices where !owned.contains(l) && !taken.contains(l) {
                let count = shared(s, l)
                if count * 2 > wanted[s].count { otherPairs.append((s, l, count)) }
            }
        }
        take(otherPairs)
        return result
    }

    /// The Chrome windows each workspace was last shown in, for this launch only. Read and
    /// written on `WorkspaceSwitcher.queue`.
    private static var windowsByWorkspace: [UUID: Set<Int>] = [:]

    /// Bring the Chrome windows on `display` to `saved`. Each saved window reuses the window
    /// this workspace used before, or one holding most of its tabs (minimized ones included);
    /// otherwise it gets a new window. Missing tabs are opened (never closed), then the saved
    /// active tab is selected. Chrome windows on this display that belong to no saved window
    /// are minimized.
    static func restore(
        _ saved: [ChromeWindowState], workspaceID: UUID, on display: WorkspaceDisplay, displays: [WorkspaceDisplay]
    ) throws {
        if !isRunning() {
            // Window ids do not survive a Chrome restart.
            windowsByWorkspace.removeAll()
            // Nothing to minimize, and nothing to open either if the workspace has no Chrome.
            guard !saved.isEmpty else { return }
            try AppleScriptRunner.run("tell application \"Google Chrome\" to launch")
            WindowAX.waitForWindows(bundleID: bundleID, timeout: 8)
        }
        let live = try liveWindows(includeMinimized: true)
            .filter { WorkspaceDisplays.display(containing: $0.bounds, in: displays)?.key == display.key }
        let ownIDs = windowsByWorkspace[workspaceID] ?? []
        let otherIDs = windowsByWorkspace.filter { $0.key != workspaceID }.values.reduce(into: Set<Int>()) { $0.formUnion($1) }
        let owned = Set(live.indices.filter { ownIDs.contains(live[$0].id) })
        let taken = Set(live.indices.filter { otherIDs.contains(live[$0].id) && !ownIDs.contains(live[$0].id) })
        let assignment = assign(saved: saved.map(\.tabURLs), live: live.map(\.tabURLs), owned: owned, taken: taken)

        var used = Set<Int>()
        defer { windowsByWorkspace[workspaceID] = used }
        for (state, match) in zip(saved, assignment) {
            let windowID = try match.map { live[$0].id } ?? makeWindow(bounds: state.bounds)
            used.insert(windowID)
            try syncTabs(windowID: windowID, state: state)
        }
        let reused = Set(assignment.compactMap { $0 })
        for (index, extra) in live.enumerated() where !reused.contains(index) && !extra.minimized {
            try AppleScriptRunner.run("tell application \"Google Chrome\" to set minimized of window id \(extra.id) to true")
        }
    }

    private static func makeWindow(bounds: ScreenRect) throws -> Int {
        let script = """
        tell application "Google Chrome"
            set w to make new window
            set bounds of w to {\(bounds.x), \(bounds.y), \(bounds.x + bounds.w), \(bounds.y + bounds.h)}
            return id of w
        end tell
        """
        let r = try AppleScriptRunner.run(script)
        return Int(r.int32Value)
    }

    private static func syncTabs(windowID: Int, state: ChromeWindowState) throws {
        let urlList = "{" + state.tabURLs.map(AppleScriptRunner.quote).joined(separator: ", ") + "}"
        let activeURL = AppleScriptRunner.quote(state.activeURL ?? state.tabURLs.first ?? "")
        let b = state.bounds
        // Tabs are matched by exact URL. Missing ones are opened; existing tabs are never closed.
        let script = """
        tell application "Google Chrome"
            set w to window id \(windowID)
            set minimized of w to false
            set wanted to \(urlList)
            set wantedActive to \(activeURL)
            -- open missing
            repeat with u in wanted
                set found to false
                repeat with t in tabs of w
                    if (URL of t) is (u as string) then
                        set found to true
                        exit repeat
                    end if
                end repeat
                if not found then
                    make new tab at end of tabs of w with properties {URL:(u as string)}
                end if
            end repeat
            -- activate
            set n to count of tabs of w
            repeat with i from 1 to n
                if (URL of tab i of w) is wantedActive then
                    set active tab index of w to i
                    exit repeat
                end if
            end repeat
            set bounds of w to {\(b.x), \(b.y), \(b.x + b.w), \(b.y + b.h)}
        end tell
        """
        try AppleScriptRunner.run(script)
    }
}
