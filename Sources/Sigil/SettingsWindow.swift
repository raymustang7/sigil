import AppKit

/// Sigil's Settings window: appearance, hint budget, workspaces and shortcuts, laid out as a labelled grid so
/// further settings can be added as rows. Edits write straight through `SigilSettings`, which clamps and
/// persists them. Appearance and shortcuts apply immediately; the budget on the next hint-mode
/// activation; the workspace option on the next workspace switch.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: SigilSettings
    private var window: NSWindow?
    private var budgetField: NSTextField!
    private var budgetStepper: NSStepper!
    /// One radio button per appearance mode, in `appearanceModes` order.
    private var appearanceButtons: [NSButton] = []
    private var resaveCheckbox: NSButton!
    /// Asks for the next key press system-wide (through Sigil's keyboard tap, so a combination
    /// that is currently one of Sigil's shortcuts can be recorded). Returns `false` when the
    /// tap is not running. Set by the app delegate.
    var captureNextKey: ((@escaping (KeyStroke) -> Void) -> Bool)?
    /// Withdraws a pending `captureNextKey`.
    var cancelKeyCapture: (() -> Void)?

    /// Per shortcut row, in `ShortcutAction.allCases` order.
    private var shortcutFields: [NSTextField] = []
    private var recordButtons: [NSButton] = []
    private var shortcutStatus: NSTextField!
    /// The row waiting for a key press, if any.
    private var recording: ShortcutAction?

    /// Radio-button order for the appearance switcher.
    private let appearanceModes: [AppearanceMode] = [.system, .light, .dark]

    init(settings: SigilSettings = .shared) {
        self.settings = settings
        super.init()
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        refresh()
        // Sigil is an accessory (menu-bar) app, so it must activate to bring a window forward.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Construction

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 160),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Sigil Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self

        let content = NSView()
        let grid = makeGrid()
        grid.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        window.contentView = content
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
        window.center()
        return window
    }

    private func makeGrid() -> NSGridView {
        let range = SigilSettings.hintBudgetRange

        let appearanceLabel = NSTextField(labelWithString: "Appearance:")
        appearanceLabel.alignment = .right

        // Radio buttons sharing one action and one superview form a mutually exclusive group.
        appearanceButtons = appearanceModes.enumerated().map { index, mode in
            let button = NSButton(
                radioButtonWithTitle: Self.title(for: mode),
                target: self,
                action: #selector(appearanceChanged(_:))
            )
            button.tag = index
            return button
        }
        let appearance = NSStackView(views: appearanceButtons)
        appearance.orientation = .horizontal
        appearance.spacing = 14

        let appearanceCaption = NSTextField(wrappingLabelWithString:
            "Colour scheme for hints and Sigil's windows. System follows your Mac's Light/Dark setting.")
        appearanceCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        appearanceCaption.textColor = .secondaryLabelColor
        appearanceCaption.preferredMaxLayoutWidth = 300
        appearanceCaption.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true

        let label = NSTextField(labelWithString: "Hint budget:")
        label.alignment = .right

        let field = NSTextField(string: "")
        field.alignment = .right
        field.target = self
        field.action = #selector(fieldChanged(_:))
        field.widthAnchor.constraint(equalToConstant: 72).isActive = true
        budgetField = field

        let stepper = NSStepper()
        stepper.minValue = Double(range.lowerBound)
        stepper.maxValue = Double(range.upperBound)
        stepper.increment = 50
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(stepperChanged(_:))
        budgetStepper = stepper

        let control = NSStackView(views: [field, stepper])
        control.orientation = .horizontal
        control.spacing = 4

        let caption = NSTextField(wrappingLabelWithString:
            "Maximum hints shown at once (\(range.lowerBound)–\(range.upperBound), default \(SigilSettings.defaultHintBudget)). " +
            "Shared fairly across visible windows; higher values add a little scan time. " +
            "Applies on the next activation.")
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        caption.textColor = .secondaryLabelColor
        caption.preferredMaxLayoutWidth = 300
        caption.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true

        let reset = NSButton(title: "Reset to Default", target: self, action: #selector(resetBudget(_:)))
        reset.bezelStyle = .rounded

        let workspacesLabel = NSTextField(labelWithString: "Workspaces:")
        workspacesLabel.alignment = .right

        let resave = NSButton(
            checkboxWithTitle: "Update workspace when leaving it",
            target: self,
            action: #selector(resaveChanged(_:))
        )
        resaveCheckbox = resave

        let resaveCaption = NSTextField(wrappingLabelWithString:
            "Switching away from a workspace first updates its snapshot with the current tabs and " +
            "windows. Off: snapshots change only when you Save or Update.")
        resaveCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        resaveCaption.textColor = .secondaryLabelColor
        resaveCaption.preferredMaxLayoutWidth = 300
        resaveCaption.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true

        let shortcutsLabel = NSTextField(labelWithString: "Shortcuts:")
        shortcutsLabel.alignment = .right

        shortcutFields = []
        recordButtons = []
        let shortcutRows: [NSView] = ShortcutAction.allCases.enumerated().map { index, action in
            let name = NSTextField(labelWithString: action.title)
            name.widthAnchor.constraint(equalToConstant: 112).isActive = true

            let field = NSTextField(labelWithString: "")
            field.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            field.alignment = .center
            field.widthAnchor.constraint(equalToConstant: 96).isActive = true
            shortcutFields.append(field)

            let record = NSButton(title: "Record", target: self, action: #selector(recordShortcut(_:)))
            record.bezelStyle = .rounded
            record.tag = index
            record.widthAnchor.constraint(equalToConstant: 128).isActive = true
            recordButtons.append(record)

            let reset = NSButton(title: "Reset", target: self, action: #selector(resetShortcut(_:)))
            reset.bezelStyle = .rounded
            reset.tag = index

            let row = NSStackView(views: [name, field, record, reset])
            row.orientation = .horizontal
            row.spacing = 8
            return row
        }
        let shortcuts = NSStackView(views: shortcutRows)
        shortcuts.orientation = .vertical
        shortcuts.alignment = .leading
        shortcuts.spacing = 6

        let status = NSTextField(wrappingLabelWithString: "")
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .systemRed
        status.preferredMaxLayoutWidth = 380
        status.isHidden = true
        shortcutStatus = status

        let shortcutsCaption = NSTextField(wrappingLabelWithString:
            "Click Record, then press the keys (Esc cancels). A shortcut needs Control, Option or Command. " +
            "Sigil keeps these key presses for itself, so the app in front never receives them: " +
            "avoid a combination you use elsewhere.")
        shortcutsCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        shortcutsCaption.textColor = .secondaryLabelColor
        shortcutsCaption.preferredMaxLayoutWidth = 380
        shortcutsCaption.widthAnchor.constraint(lessThanOrEqualToConstant: 380).isActive = true

        let grid = NSGridView(views: [
            [appearanceLabel, appearance],
            [NSGridCell.emptyContentView, appearanceCaption],
            [label, control],
            [NSGridCell.emptyContentView, caption],
            [NSGridCell.emptyContentView, reset],
            [workspacesLabel, resave],
            [NSGridCell.emptyContentView, resaveCaption],
            [shortcutsLabel, shortcuts],
            [NSGridCell.emptyContentView, status],
            [NSGridCell.emptyContentView, shortcutsCaption],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        // Breathing room between the appearance group and the budget group.
        grid.row(at: 2).topPadding = 12
        // …and between the budget group and the workspaces group.
        grid.row(at: 5).topPadding = 12
        // …and between the workspaces group and the shortcuts group.
        grid.row(at: 7).topPadding = 12
        // The first shortcut row's name lines up with "Shortcuts:".
        grid.row(at: 7).rowAlignment = .none
        grid.cell(atColumnIndex: 0, rowIndex: 7).yPlacement = .top
        return grid
    }

    private static func title(for mode: AppearanceMode) -> String {
        switch mode {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    // MARK: - Actions

    @objc private func appearanceChanged(_ sender: NSButton) {
        guard appearanceModes.indices.contains(sender.tag) else { return }
        settings.appearanceMode = appearanceModes[sender.tag]
        refresh()
    }

    @objc private func fieldChanged(_ sender: NSTextField) {
        // Non-numeric input is ignored and the field snaps back to the stored value.
        if let value = Int(sender.stringValue.trimmingCharacters(in: .whitespaces)) {
            settings.hintBudget = value
        }
        refresh()
    }

    @objc private func stepperChanged(_ sender: NSStepper) {
        settings.hintBudget = sender.integerValue
        refresh()
    }

    @objc private func resetBudget(_ sender: Any?) {
        settings.resetHintBudget()
        refresh()
    }

    @objc private func resaveChanged(_ sender: NSButton) {
        settings.resaveWorkspaceOnLeave = sender.state == .on
        refresh()
    }

    // MARK: - Shortcuts

    @objc private func recordShortcut(_ sender: NSButton) {
        guard ShortcutAction.allCases.indices.contains(sender.tag) else { return }
        let action = ShortcutAction.allCases[sender.tag]
        if recording == action {
            stopRecording()
            return
        }
        stopRecording()
        showShortcutStatus(nil)
        let started = captureNextKey? { [weak self] stroke in
            guard let self, self.recording == action else { return }
            self.recording = nil
            switch ShortcutRecorder.record(stroke, for: action, in: self.settings) {
            case .saved, .cancelled: self.showShortcutStatus(nil)
            case .refused(let reason): self.showShortcutStatus(reason)
            }
            self.refresh()
        } ?? false
        guard started else {
            cancelKeyCapture?()
            showShortcutStatus("Sigil can't read the keyboard yet. Grant Accessibility access, then try again.")
            return
        }
        recording = action
        refresh()
    }

    @objc private func resetShortcut(_ sender: NSButton) {
        guard ShortcutAction.allCases.indices.contains(sender.tag) else { return }
        let action = ShortcutAction.allCases[sender.tag]
        stopRecording()
        switch ShortcutRecorder.outcome(of: settings.resetShortcut(for: action), shortcut: action.defaultShortcut) {
        case .saved, .cancelled: showShortcutStatus(nil)
        case .refused(let reason): showShortcutStatus(reason)
        }
        refresh()
    }

    private func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        cancelKeyCapture?()
        refresh()
    }

    private func showShortcutStatus(_ message: String?) {
        shortcutStatus.stringValue = message ?? ""
        shortcutStatus.isHidden = message == nil
        // The window is sized to its content; grow or shrink it for the status line.
        if let window, let content = window.contentView {
            content.layoutSubtreeIfNeeded()
            window.setContentSize(content.fittingSize)
        }
    }

    /// A row left recording must not swallow a key press after the window has gone, or once
    /// the user has moved on to another app.
    func windowWillClose(_ notification: Notification) {
        stopRecording()
    }

    func windowDidResignKey(_ notification: Notification) {
        stopRecording()
    }

    private func refresh() {
        for (index, action) in ShortcutAction.allCases.enumerated() {
            shortcutFields[index].stringValue = settings.shortcut(for: action).display
            recordButtons[index].title = recording == action ? "Press shortcut…" : "Record"
        }
        let selected = appearanceModes.firstIndex(of: settings.appearanceMode) ?? 0
        for button in appearanceButtons { button.state = button.tag == selected ? .on : .off }
        budgetField.stringValue = String(settings.hintBudget)
        budgetStepper.integerValue = settings.hintBudget
        resaveCheckbox.state = settings.resaveWorkspaceOnLeave ? .on : .off
    }
}
