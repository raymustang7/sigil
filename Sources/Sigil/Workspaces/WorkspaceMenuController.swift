import AppKit

/// Owns the "Workspaces" submenu of Sigil's menu-bar menu: per display, the saved workspaces
/// (click to switch), plus save / update / delete. The submenu is rebuilt each time it opens so
/// it always reflects the current displays and store.
///
/// Snapshots and restores talk to other apps over AppleScript and Accessibility, which can block
/// for seconds. They run on `WorkspaceSwitcher.queue`, never on the main thread: Sigil's keyboard
/// event tap lives there, and stalling it would freeze typing system-wide.
final class WorkspaceMenuController: NSObject, NSMenuDelegate {
    let menuItem = NSMenuItem(title: "Workspaces", action: nil, keyEquivalent: "")

    private let store: WorkspaceStore
    private let transition = WorkspaceTransition()
    /// Held while a snapshot or switch is in flight; further actions are ignored until it ends
    /// or the watchdog gives up on it.
    private var gate = OperationGate()
    private var busy: Bool { gate.isBusy }
    /// True while a snapshot or switch is running.
    var isBusy: Bool { gate.isBusy }

    /// A switch or snapshot that has not come back after this long is given up on: the overlay
    /// comes down and workspaces can be used again. (Each call to another app already times
    /// out on its own; this is the backstop for many slow calls in a row.)
    static let operationTimeout: TimeInterval = 45

    /// Starts an operation, or returns `nil` when one is already running. `onTimeout` runs on
    /// the main thread if the watchdog has to give up on it.
    private func begin(onTimeout: @escaping () -> Void) -> Int? {
        guard let token = gate.begin() else { return nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.operationTimeout) { [weak self] in
            guard let self, self.gate.expire(token) else { return }
            onTimeout()
        }
        return token
    }

    init(store: WorkspaceStore = .shared) {
        self.store = store
        super.init()
        let submenu = NSMenu(title: "Workspaces")
        submenu.autoenablesItems = false
        submenu.delegate = self
        menuItem.submenu = submenu
    }

    private final class Payload {
        let workspace: Workspace?
        let display: WorkspaceDisplay
        init(workspace: Workspace?, display: WorkspaceDisplay) {
            self.workspace = workspace
            self.display = display
        }
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if store.isReadOnly {
            menu.addItem(disabled("Saved workspaces could not be read; changes will not be saved"))
            menu.addItem(.separator())
        }
        if let kept = store.unreadableBackup {
            menu.addItem(disabled("Saved workspaces could not be read"))
            menu.addItem(disabled("   Kept as \(kept.lastPathComponent)"))
            menu.addItem(.separator())
        }
        for display in WorkspaceDisplays.all() {
            menu.addItem(disabled(display.name))

            let active = store.activeWorkspace(for: display.key)
            let workspaces = store.workspaces(for: display.key)
            if workspaces.isEmpty {
                menu.addItem(disabled("   No workspaces yet"))
            }
            for ws in workspaces {
                let item = action("   " + ws.name, #selector(switchWorkspace(_:)), Payload(workspace: ws, display: display))
                item.state = ws.id == active?.id ? .on : .off
                item.toolTip = "\(ws.chromeWindows.count) Chrome, \(ws.claudeWindows.count) Claude, \(ws.otherWindows?.count ?? 0) other window(s). Saved \(ws.savedAt.formatted())"
                menu.addItem(item)
            }

            menu.addItem(action("   Save Current as New Workspace…", #selector(saveNew(_:)), Payload(workspace: nil, display: display)))
            if let active {
                menu.addItem(action("   Update “\(active.name)” Snapshot", #selector(updateActive(_:)), Payload(workspace: active, display: display)))
            }
            if !workspaces.isEmpty {
                let delete = NSMenuItem(title: "   Delete…", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for ws in workspaces {
                    sub.addItem(action(ws.name, #selector(deleteWorkspace(_:)), Payload(workspace: ws, display: display)))
                }
                delete.submenu = sub
                menu.addItem(delete)
            }
            menu.addItem(.separator())
        }
        // No trailing separator after the last display.
        if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ selector: Selector, _ payload: Payload?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        item.representedObject = payload
        item.isEnabled = !busy
        return item
    }

    // MARK: - Actions

    @objc private func switchWorkspace(_ sender: NSMenuItem) {
        guard let p = sender.representedObject as? Payload, let ws = p.workspace else { return }
        switchTo(ws, on: p.display)
    }

    /// Switches `display` to `ws`, showing the transition overlay. Also used by the workspace
    /// picker. Ignored while another snapshot or switch is in flight.
    func switchTo(_ ws: Workspace, on display: WorkspaceDisplay) {
        let started = begin { [weak self] in
            self?.transition.dismiss()
            Log.write("workspace switch to \(ws.name) gave up after \(Int(Self.operationTimeout)) s")
            self?.showAlert("Switching to “\(ws.name)” is taking too long",
                            "An app is not responding. Some windows may not have been restored.")
        }
        guard let token = started else { return }
        transition.show(on: display, title: ws.name)
        WorkspaceSwitcher.queue.async {
            var failure: Error?
            do { try WorkspaceSwitcher.switchTo(ws, on: display) } catch { failure = error }
            DispatchQueue.main.async {
                // After the watchdog gave up, the overlay is already down and the user was told.
                guard self.gate.finish(token) else { return }
                self.transition.dismiss()
                if let failure {
                    Log.write("workspace switch to \(ws.name) failed: \(failure)")
                    self.showAlert("Could not switch to “\(ws.name)”", "\(failure)")
                }
            }
        }
    }

    @objc private func saveNew(_ sender: NSMenuItem) {
        guard let p = sender.representedObject as? Payload, !busy else { return }
        let suggested = "Workspace \(store.workspaces(for: p.display.key).count + 1)"
        guard let name = askName(title: "Name this workspace", defaultName: suggested) else { return }
        snapshot(name: name, id: UUID(), display: p.display, failureTitle: "Could not save workspace") { ws in
            self.store.setActive(ws.id, for: p.display.key)
            if ws.claudeWindows.contains(where: { $0.url == nil }) {
                self.showAlert("Saved, but Claude's current chat could not be read",
                               "Make sure Accessibility access is granted, then use “Update Snapshot”.")
            }
        }
    }

    @objc private func updateActive(_ sender: NSMenuItem) {
        guard let p = sender.representedObject as? Payload, let ws = p.workspace, !busy else { return }
        snapshot(name: ws.name, id: ws.id, display: p.display, failureTitle: "Could not update snapshot") { updated in
            // What is on screen now is this workspace, by the user's own word.
            self.store.setActive(updated.id, for: p.display.key)
        }
    }

    @objc private func deleteWorkspace(_ sender: NSMenuItem) {
        guard let p = sender.representedObject as? Payload, let ws = p.workspace else { return }
        store.delete(id: ws.id)
    }

    /// Snapshot `display` off the main thread, store the result, then run `then` on the main thread.
    private func snapshot(
        name: String, id: UUID, display: WorkspaceDisplay, failureTitle: String,
        then: @escaping (Workspace) -> Void
    ) {
        let started = begin { [weak self] in
            Log.write("workspace snapshot gave up after \(Int(Self.operationTimeout)) s")
            self?.showAlert(failureTitle, "An app is not responding. Nothing was saved.")
        }
        guard let token = started else { return }
        WorkspaceSwitcher.queue.async {
            let result = Result { try WorkspaceSwitcher.snapshot(name: name, display: display, id: id) }
            DispatchQueue.main.async {
                // A snapshot that arrives after the user was told it failed is not stored.
                guard self.gate.finish(token) else { return }
                switch result {
                case .success(let ws):
                    self.store.upsert(ws)
                    then(ws)
                case .failure(let error):
                    Log.write("workspace snapshot failed: \(error)")
                    self.showAlert(failureTitle, "\(error)")
                }
            }
        }
    }

    // MARK: - Dialogs

    private func askName(title: String, defaultName: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultName
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    private func showAlert(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

/// Lets one workspace operation run at a time, and lets a watchdog give up on one that never
/// returns without the late answer disturbing whatever runs next.
struct OperationGate {
    private var current: Int?
    private var next = 0

    var isBusy: Bool { current != nil }

    /// A token for the new operation, or `nil` while another is running.
    mutating func begin() -> Int? {
        guard current == nil else { return nil }
        next += 1
        current = next
        return next
    }

    /// Ends the operation. `false` if it is no longer the running one (it was given up on).
    mutating func finish(_ token: Int) -> Bool {
        guard current == token else { return false }
        current = nil
        return true
    }

    /// Gives up on the operation. `false` if it already finished.
    mutating func expire(_ token: Int) -> Bool {
        finish(token)
    }
}
