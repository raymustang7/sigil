import AppKit

/// One workspace in the picker, with the letter that selects it.
struct WorkspacePickerEntry {
    let label: String
    let workspace: Workspace
    let display: WorkspaceDisplay
    let isActive: Bool
}

/// The workspaces of one display.
struct WorkspacePickerSection {
    let displayName: String
    let entries: [WorkspacePickerEntry]
}

enum WorkspacePickerModel {
    /// Saved workspaces grouped by display, in display order; displays without any are left
    /// out. Labels run across all sections, so each workspace has its own letter.
    static func sections(
        displays: [WorkspaceDisplay],
        workspaces: (String) -> [Workspace],
        activeID: (String) -> UUID?
    ) -> [WorkspacePickerSection] {
        let groups = displays.map { ($0, workspaces($0.key)) }.filter { !$0.1.isEmpty }
        var labels = SwitcherLabels.assign(count: groups.reduce(0) { $0 + $1.1.count }).makeIterator()
        return groups.map { display, saved in
            let active = activeID(display.key)
            return WorkspacePickerSection(displayName: display.name, entries: saved.map { ws in
                WorkspacePickerEntry(label: labels.next() ?? "", workspace: ws, display: display, isActive: ws.id == active)
            })
        }
    }
}

enum WorkspacePickerLayout {
    static let width: CGFloat = 380
    static let padding: CGFloat = 20
    static let headerHeight: CGFloat = 24
    static let rowHeight: CGFloat = 34
    static let sectionGap: CGFloat = 10
    static let footerHeight: CGFloat = 26
    static let emptyPanelSize = CGSize(width: 420, height: 112)

    static func panelSize(sections: [WorkspacePickerSection]) -> CGSize {
        panelSize(sectionRowCounts: sections.map(\.entries.count))
    }

    static func panelSize(sectionRowCounts counts: [Int]) -> CGSize {
        guard !counts.isEmpty else { return emptyPanelSize }
        let rows = counts.reduce(CGFloat(0)) { $0 + headerHeight + CGFloat($1) * rowHeight }
        let gaps = CGFloat(counts.count - 1) * sectionGap
        return CGSize(width: width, height: padding * 2 + rows + gaps + footerHeight)
    }
}

/// Drives the workspace picker: shortcut → list of saved workspaces → type a letter → switch.
/// Like the window switcher, typing arrives from the global `InputTap`; the panel never takes
/// keyboard focus.
final class WorkspacePickerController {
    /// Called with the chosen workspace after the panel has closed.
    var onChoose: ((Workspace, WorkspaceDisplay) -> Void)?

    private let store: WorkspaceStore
    private let settings: SigilSettings
    private let panel = WorkspacePickerPanel()
    private var entries: [WorkspacePickerEntry] = []
    private var typed = ""
    private(set) var isActive = false
    /// Closes the picker when no key has been pressed for a while.
    private lazy var idleTimer = IdleTimer(seconds: SigilTimeouts.workspacePicker) { [weak self] in
        guard let self, self.isActive else { return }
        self.close()
    }

    init(store: WorkspaceStore = .shared, settings: SigilSettings = .shared) {
        self.store = store
        self.settings = settings
    }

    func activate() {
        // The main display, always: the same place the window switcher opens.
        guard !isActive, let screen = NSScreen.screens.first else { return }
        let sections = WorkspacePickerModel.sections(
            displays: WorkspaceDisplays.all(),
            workspaces: { self.store.workspaces(for: $0) },
            activeID: { self.store.activeWorkspace(for: $0)?.id }
        )
        entries = sections.flatMap(\.entries)
        typed = ""
        isActive = true
        idleTimer.restart()
        panel.show(sections: sections, on: screen)
    }

    /// Every key is swallowed while the picker is up.
    func handle(_ stroke: KeyStroke) -> Bool {
        guard isActive else { return false }
        idleTimer.restart()
        if stroke.keyCode == KeyStroke.escape || settings.shortcut(for: .workspaces).matches(stroke) {
            close()
            return true
        }
        if stroke.keyCode == KeyStroke.delete {
            if !typed.isEmpty {
                typed.removeLast()
                panel.setTyped(typed)
            }
            return true
        }
        guard stroke.characters.count == 1, let character = stroke.characters.first, character.isLetter else {
            return true
        }
        let attempt = typed + String(character)
        switch SwitcherLabels.resolve(typed: attempt, labels: entries.map(\.label)) {
        case .exact(let index):
            let entry = entries[index]
            close()
            onChoose?(entry.workspace, entry.display)
        case .partial:
            typed = attempt
            panel.setTyped(typed)
        case .none:
            break
        }
        return true
    }

    /// A click outside the panel closes the picker and is passed on; a click on the panel is
    /// swallowed. Returns `true` to consume the click.
    func handleClick(at location: CGPoint) -> Bool {
        guard isActive else { return false }
        if PanelClick.isInside(eventLocation: location, panelFrame: panel.visibleFrame) { return true }
        close()
        return false
    }

    func close() {
        idleTimer.stop()
        isActive = false
        entries = []
        typed = ""
        panel.hide()
    }
}

/// The picker's glass panel, in the window switcher's style.
final class WorkspacePickerPanel {
    private var panel: NSPanel?
    private var tint: NSPanel?
    private var listView: WorkspacePickerView?

    func show(sections: [WorkspacePickerSection], on screen: NSScreen) {
        ensureWindows()
        guard let panel, let listView else { return }
        listView.update(sections: sections, typed: "")
        let size = WorkspacePickerLayout.panelSize(sections: sections)
        let area = screen.visibleFrame
        let origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        panel.setFrame(CGRect(origin: origin, size: size).integral, display: true)
        tint?.setFrame(screen.frame, display: true)
        tint?.orderFrontRegardless()
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func setTyped(_ typed: String) {
        listView?.setTyped(typed)
    }

    /// The panel's frame on screen while it is showing.
    var visibleFrame: CGRect? {
        guard let panel, panel.isVisible else { return nil }
        return panel.frame
    }

    func hide() {
        panel?.orderOut(nil)
        tint?.orderOut(nil)
    }

    private func makePanel(shadow: Bool) -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = shadow
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    private func ensureWindows() {
        guard panel == nil else { return }
        let tint = makePanel(shadow: false)
        tint.backgroundColor = NSColor.black.withAlphaComponent(0.12)
        self.tint = tint

        let panel = makePanel(shadow: true)
        let effect = NSVisualEffectView(frame: .zero)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = GlassMask.roundedRect(radius: 16)
        panel.contentView = effect

        let list = WorkspacePickerView(frame: .zero)
        list.autoresizingMask = [.width, .height]
        effect.addSubview(list)

        self.panel = panel
        self.listView = list
    }
}

/// Draws the picker: a heading per display, then one row per workspace (hint chip, name, and a
/// tick on the active one).
final class WorkspacePickerView: NSView {
    private var sections: [WorkspacePickerSection] = []
    private var typed = ""

    private let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private let nameFont = NSFont.systemFont(ofSize: 14, weight: .medium)
    private let noteFont = NSFont.systemFont(ofSize: 11, weight: .regular)
    private let labelFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .bold)
    private let unmatchedOpacity: CGFloat = 0.3

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    func update(sections: [WorkspacePickerSection], typed: String) {
        self.sections = sections
        self.typed = typed
        needsDisplay = true
    }

    func setTyped(_ typed: String) {
        self.typed = typed
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let layout = WorkspacePickerLayout.self
        let inset = layout.padding
        guard !sections.isEmpty else {
            draw("No workspaces saved yet", font: nameFont, color: .labelColor, at: CGPoint(x: inset, y: 22))
            draw("Save one from the Sigil menu → Workspaces.", font: noteFont, color: .secondaryLabelColor,
                 at: CGPoint(x: inset, y: 48))
            draw("Esc to close", font: noteFont, color: .secondaryLabelColor, at: CGPoint(x: inset, y: bounds.height - 30))
            return
        }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let palette = isDark ? HintPalette.dark : HintPalette.light

        var y = inset
        for (index, section) in sections.enumerated() {
            if index > 0 { y += layout.sectionGap }
            draw(section.displayName.uppercased(), font: headerFont, color: .secondaryLabelColor,
                 at: CGPoint(x: inset, y: y + 4))
            y += layout.headerHeight
            for entry in section.entries {
                let opacity: CGFloat = (typed.isEmpty || entry.label.hasPrefix(typed)) ? 1 : unmatchedOpacity
                let chipWidth = drawLabel(entry.label, at: CGPoint(x: inset, y: y + 5), palette: palette, opacity: opacity)
                let nameX = inset + max(chipWidth, 30) + 12
                let tickWidth: CGFloat = entry.isActive ? 22 : 0
                let name = NSAttributedString(string: entry.workspace.name, attributes: [
                    .font: nameFont, .foregroundColor: NSColor.labelColor.withAlphaComponent(opacity),
                    .paragraphStyle: Self.truncating,
                ])
                name.draw(in: CGRect(x: nameX, y: y + 7, width: bounds.width - inset - tickWidth - nameX, height: 20))
                if entry.isActive {
                    draw("✓", font: nameFont, color: NSColor.labelColor.withAlphaComponent(opacity),
                         at: CGPoint(x: bounds.width - inset - 14, y: y + 7))
                }
                y += layout.rowHeight
            }
        }
        draw("Type a letter to switch · Esc to close", font: noteFont, color: .secondaryLabelColor,
             at: CGPoint(x: inset, y: bounds.height - inset - 10))
    }

    private static let truncating: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    private func draw(_ string: String, font: NSFont, color: NSColor, at point: CGPoint) {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]).draw(at: point)
    }

    /// The hint chip, in the same style as hint mode's labels. Returns its width.
    private func drawLabel(_ label: String, at origin: CGPoint, palette: HintPalette, opacity: CGFloat) -> CGFloat {
        let matchedCount = (typed.isEmpty || !label.hasPrefix(typed)) ? 0 : min(typed.count, label.count)
        let text = NSMutableAttributedString()
        text.append(NSAttributedString(string: String(label.prefix(matchedCount)), attributes: [
            .font: labelFont, .foregroundColor: palette.matchedText.withAlphaComponent(opacity),
        ]))
        text.append(NSAttributedString(string: String(label.dropFirst(matchedCount)), attributes: [
            .font: labelFont, .foregroundColor: palette.text.withAlphaComponent(opacity),
        ]))
        let size = text.size()
        let chip = CGRect(x: origin.x, y: origin.y, width: (size.width + 12).rounded(), height: (size.height + 6).rounded())
        NSGraphicsContext.saveGraphicsState()
        palette.shadow.set()
        palette.fill.withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: chip, xRadius: 5, yRadius: 5).fill()
        NSGraphicsContext.restoreGraphicsState()
        palette.edge.withAlphaComponent(opacity).setStroke()
        let edge = NSBezierPath(roundedRect: chip.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5)
        edge.lineWidth = 1
        edge.stroke()
        text.draw(at: CGPoint(x: chip.minX + 6, y: chip.minY + 3))
        return chip.width
    }
}
