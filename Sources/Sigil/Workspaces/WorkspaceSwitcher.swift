import Foundation

/// Orchestrates snapshot and restore across apps for one display.
enum WorkspaceSwitcher {
    /// Serial queue for snapshot/restore work (AppleScript and AX calls are kept off the main thread).
    static let queue = DispatchQueue(label: "com.rishierish.sigil.switch", qos: .userInitiated)

    static func snapshot(name: String, display: WorkspaceDisplay, id: UUID = UUID()) throws -> Workspace {
        let displays = WorkspaceDisplays.all()
        let chrome = try ChromeWorkspace.snapshot(display: display, displays: displays)
        let claude = ClaudeWorkspace.snapshot(display: display, displays: displays)
        let others = OtherAppsWorkspace.snapshot(display: display, displays: displays)
        let stack = OtherAppsWorkspace.allWindows(display: display, displays: displays)
        return Workspace(id: id, name: name, displayKey: display.key,
                         chromeWindows: chrome, claudeWindows: claude, otherWindows: others,
                         stack: stack, savedAt: Date())
    }

    /// Re-snapshot the workspace currently active on `display` (only when the user opted in).
    static func refreshActive(on display: WorkspaceDisplay) {
        let store = WorkspaceStore.shared
        guard SigilSettings.shared.resaveWorkspaceOnLeave, let active = store.activeWorkspace(for: display.key) else { return }
        guard let updated = try? snapshot(name: active.name, display: display, id: active.id) else { return }
        guard shouldResave(old: active, new: updated, activatedThisLaunch: store.wasActivatedThisLaunch(display.key)) else {
            Log.write("workspace: not re-saving \(active.name) — what is on screen is not known to be that workspace")
            return
        }
        store.upsert(updated)
    }

    /// Whether the workspace being left may be overwritten with what is on screen now.
    /// - It must have been entered (or saved) during this launch. After a restart or login the
    ///   "active" marker is stale: the desktop is whatever happened to reopen, not that workspace.
    /// - An empty desktop never replaces a saved layout.
    static func shouldResave(old: Workspace, new: Workspace, activatedThisLaunch: Bool) -> Bool {
        guard activatedThisLaunch else { return false }
        if windowCount(new) == 0, windowCount(old) > 0 { return false }
        return true
    }

    private static func windowCount(_ ws: Workspace) -> Int {
        ws.chromeWindows.count + ws.claudeWindows.count + (ws.otherWindows?.count ?? 0)
    }

    static func switchTo(_ ws: Workspace, on display: WorkspaceDisplay) throws {
        let displays = WorkspaceDisplays.all()
        refreshActive(on: display)
        // 1. Each adapter opens/places its own windows and minimizes the ones not in the snapshot.
        var chromeError: Error?
        do { try ChromeWorkspace.restore(ws.chromeWindows, workspaceID: ws.id, on: display, displays: displays) } catch { chromeError = error }
        ClaudeWorkspace.restore(ws.claudeWindows, on: display, displays: displays)
        OtherAppsWorkspace.restore(ws.otherWindows ?? [], on: display, displays: displays)
        // 2. Rebuild the visibility stack across all apps.
        if let stack = ws.stack { OtherAppsWorkspace.applyStack(stack, displays: displays) }
        WorkspaceStore.shared.setActive(ws.id, for: display.key)
        if let chromeError { throw chromeError }
    }
}
