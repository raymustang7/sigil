import AppKit

/// Owns the global keyboard tap and routes each keystroke to whichever feature mode is active,
/// or starts a mode when its activation hotkey is pressed.
final class InputCoordinator {
    private let inputTap = InputTap()
    private let hintMode = HintModeController()
    /// Watches window activity in the background so the switcher can rank windows instantly.
    private let tracker = WindowActivityTracker()
    private lazy var switcher = WindowSwitcherController(tracker: tracker)
    private let workspacePicker = WorkspacePickerController()
    private let settings = SigilSettings.shared

    /// Called with the workspace chosen in the workspace picker.
    var onWorkspaceChosen: ((Workspace, WorkspaceDisplay) -> Void)? {
        didSet { workspacePicker.onChoose = onWorkspaceChosen }
    }

    /// Whether a workspace switch or snapshot is running. The picker does not open then: its
    /// choice would be ignored.
    var isWorkspaceBusy: (() -> Bool)?

    /// While set, the next key press goes here instead of to any mode or shortcut, and is
    /// consumed. Settings uses it to record a shortcut, so a combination that is currently one
    /// of Sigil's own can be recorded too.
    private var keyCapture: ((KeyStroke) -> Void)?

    /// Hands the next key press to `handler` (once). Returns `false` if the keyboard tap is
    /// not running, in which case nothing will arrive.
    @discardableResult
    func captureNextKey(_ handler: @escaping (KeyStroke) -> Void) -> Bool {
        keyCapture = handler
        return inputTap.isRunning
    }

    func cancelKeyCapture() {
        keyCapture = nil
    }

    /// Shared list of apps/sites where Visual mode stays transparent. Owned here so both the mode
    /// controller (reads it) and the menu (mutates it) work off the same instance.
    let blocklist = Blocklist()
    private lazy var visualMode = VisualModeController(blocklist: blocklist)

    /// Forwarded from Visual mode: `true` when it turns on, `false` when it turns off.
    var onVisualModeActiveChange: ((Bool) -> Void)? {
        didSet { visualMode.onActiveChange = onVisualModeActiveChange }
    }

    /// Forwarded from Visual mode: the current typed query (empty when cleared).
    var onVisualQueryChange: ((String) -> Void)? {
        didSet { visualMode.onQueryChange = onVisualQueryChange }
    }

    /// Forwarded from Visual mode: the current number of matching elements.
    var onVisualMatchesChange: ((Int) -> Void)? {
        didSet { visualMode.onMatchesChange = onVisualMatchesChange }
    }

    /// Forwarded from Visual mode: `true` (with the app/site label) when it's paused on a blocked
    /// destination, `false`/`nil` when it resumes.
    var onVisualSuppressionChange: ((Bool, String?) -> Void)? {
        didSet { visualMode.onSuppressionChange = onVisualSuppressionChange }
    }

    /// Leave Visual mode (used by the menu-bar "Exit Visual Mode" item).
    func exitVisualMode() {
        visualMode.exit()
    }

    /// Toggle Visual mode from the menu bar — same as pressing the activation chord.
    func toggleVisualMode() {
        guard SigilSettings.visualModeEnabled else { return }
        if visualMode.isActive {
            visualMode.exit()
        } else {
            visualMode.activate()
        }
    }

    /// Re-evaluate Visual mode's suppression now (e.g. right after the blocklist is edited), so a
    /// just-blocked site/app takes effect without waiting for the safety poll.
    func refreshVisualSuppression() {
        visualMode.refreshSuppression()
    }

    /// Starts intercepting input. Returns `false` if the event tap could not be created
    /// (Accessibility permission missing).
    @discardableResult
    func start() -> Bool {
        inputTap.onKeyDown = { [weak self] stroke in
            self?.route(stroke) ?? false
        }
        inputTap.onMouseDown = { [weak self] location in
            self?.mouseDown(at: location) ?? false
        }
        inputTap.onFlagsChanged = { [weak self] flags in
            self?.modifiersChanged(to: ShortcutModifiers(flags: flags))
        }
        let started = inputTap.start()
        // Does nothing until Screen Recording is granted; the switcher starts it again then.
        if started { tracker.start() }
        return started
    }

    func stop() {
        inputTap.stop()
        tracker.stop()
    }

    /// A click while hints are showing closes them. A click anywhere outside an open switcher or
    /// picker closes it and still reaches whatever was clicked. A click on the panel itself does nothing and goes no further (the panel is
    /// click-through, so it would otherwise land on the window underneath). Returns `true` to
    /// consume the click.
    private func mouseDown(at location: CGPoint) -> Bool {
        if hintMode.isActive {
            // The click goes through to what was clicked; the hints are stale from here on.
            hintMode.dismiss(reason: "mouse click")
            return false
        }
        if switcher.isActive { return switcher.handleClick(at: location) }
        if workspacePicker.isActive { return workspacePicker.handleClick(at: location) }
        return false
    }

    /// Modifiers held after the last modifier key event.
    private var heldModifiers: ShortcutModifiers = []

    /// Once most of the switcher's modifiers are down, its key usually follows within a
    /// fraction of a second: start capturing previews now so they are ready when it opens.
    private func modifiersChanged(to current: ShortcutModifiers) {
        let previous = heldModifiers
        heldModifiers = current
        guard keyCapture == nil, !hintMode.isActive, !switcher.isActive, !workspacePicker.isActive,
              !visualMode.isActive,
              settings.shortcut(for: .switcher).shouldPrepare(previous: previous, current: current)
        else { return }
        switcher.prepare()
    }

    /// Returns `true` to consume the event.
    private func route(_ stroke: KeyStroke) -> Bool {
        if let capture = keyCapture {
            // Wait for a fresh press: a key still held from before Record was clicked is not it.
            guard !stroke.isRepeat else { return true }
            keyCapture = nil
            capture(stroke)
            return true
        }
        if settings.isHeldShortcut(stroke) { return true }
        if hintMode.isActive { return hintMode.handle(stroke) }
        if switcher.isActive { return switcher.handle(stroke) }
        if workspacePicker.isActive { return workspacePicker.handle(stroke) }
        if visualMode.isActive { return visualMode.handle(stroke) }

        // A shortcut is always consumed: the app underneath never sees it.
        switch settings.action(matching: stroke) {
        case .hints:
            hintMode.activate()
            return true
        case .switcher:
            switcher.activate()
            return true
        case .workspaces:
            if isWorkspaceBusy?() != true { workspacePicker.activate() }
            return true
        case nil:
            break
        }
        if SigilSettings.visualModeEnabled, visualMode.isActivationHotkey(stroke) {
            visualMode.activate()
            return true
        }
        // A key going through to an app means the front window is in use right now.
        tracker.noteKeystroke()
        return false
    }
}
