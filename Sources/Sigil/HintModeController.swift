import AppKit

/// Drives the full hint-mode lifecycle: hotkey detection → scan → render → key capture →
/// execute. State lives on the main thread (the event tap is attached to the main run loop);
/// the two steps that talk to other apps, scanning and activating, run on background queues so
/// a slow app cannot stall the tap.
final class HintModeController {
    enum State {
        case idle
        /// Scan dispatched; swallow keys but ignore them until hints appear.
        case activating
        case active
    }

    private let overlay = OverlayController()
    private let scanner = AccessibilityScanner()
    private let hintGenerator = HintGenerator()

    private var state: State = .idle
    private var geometry = Geometry.snapshot()
    private var hintToElement: [String: ScannedElement] = [:]
    private var boxes: [HintBox] = []
    private var typedBuffer = ""
    /// Bumped on every activation and every close, so a scan started for an earlier activation
    /// cannot deliver its results into a later one.
    private var scanGeneration = 0
    private var activeFrontPID: pid_t = 0
    /// Hint budget captured from settings on the main thread at activation.
    private var activeBudget = SigilSettings.defaultHintBudget
    private let scanQueue = DispatchQueue(label: "com.sigil.scan", qos: .userInteractive)

    /// Closes hint mode when no key has been pressed for a while.
    private lazy var idleTimer = IdleTimer(seconds: SigilTimeouts.hints) { [weak self] in
        guard let self, self.state != .idle else { return }
        Log.write("hints: closed after \(Int(SigilTimeouts.hints)) s without a key")
        self.cancel()
    }

    init() {
        // Hints describe the screen as it was when they were drawn. Once the user switches app
        // or Space they point at the wrong things, so they go away.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.dismiss(reason: "app or Space changed")
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.dismiss(reason: "displays changed")
        }
    }

    /// Ends hint mode from outside the keyboard (mouse click, app switch, display change).
    func dismiss(reason: String) {
        guard state != .idle else { return }
        Log.write("hints: closed — \(reason)")
        cancel()
    }

    /// Keys accepted as hint characters; follows the alphabet the current labels were built with.
    private var hintAlphabet = Set(HintGenerator.defaultAlphabet)

    /// Whether hint mode is currently showing or preparing hints.
    var isActive: Bool { state != .idle }

    /// The Hints shortcut from Settings.
    func isActivationHotkey(_ stroke: KeyStroke) -> Bool {
        SigilSettings.shared.shortcut(for: .hints).matches(stroke)
    }

    // MARK: - Key handling

    /// Handle a key while this mode is active. Returns `true` to consume the event.
    func handle(_ stroke: KeyStroke) -> Bool {
        if state != .idle { idleTimer.restart() }
        switch state {
        case .idle:
            return false

        case .activating:
            // Hints not shown yet; swallow stray input so it doesn't leak to the app.
            if stroke.keyCode == KeyStroke.escape || isActivationHotkey(stroke) { cancel() }
            return true

        case .active:
            return handleActiveKey(stroke)
        }
    }

    private func handleActiveKey(_ stroke: KeyStroke) -> Bool {
        // The Hints shortcut hides the hints again. Checked first: the shortcut can be any key,
        // including one that would otherwise be typed as a hint letter.
        if isActivationHotkey(stroke) {
            cancel()
            return true
        }
        switch stroke.keyCode {
        case KeyStroke.escape:
            cancel()
            return true

        case KeyStroke.delete:
            if !typedBuffer.isEmpty {
                typedBuffer.removeLast()
                refreshOverlay()
            }
            return true

        default:
            guard let character = stroke.characters.first,
                  stroke.characters.count == 1,
                  hintAlphabet.contains(character) else {
                // Non-hint key while active: swallow it to keep capture exclusive.
                return true
            }
            appendHintCharacter(character)
            return true
        }
    }

    private func appendHintCharacter(_ character: Character) {
        let candidate = typedBuffer + String(character)

        let matches = hintToElement.keys.contains { $0.hasPrefix(candidate) }
        guard matches else {
            // Dead end — ignore the keystroke, keep current state.
            NSSound.beep()
            return
        }

        typedBuffer = candidate
        if let target = hintToElement[candidate] {
            execute(target)
        } else {
            refreshOverlay()
        }
    }

    // MARK: - Lifecycle

    func activate() {
        Log.write("hotkey: hints shortcut received — entering hint mode")
        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            state = .idle
            return
        }
        state = .activating
        scanGeneration += 1
        idleTimer.restart()
        activeFrontPID = frontApp.processIdentifier
        activeBudget = SigilSettings.shared.hintBudget
        // Capture display geometry on the main thread, then scan off-thread.
        geometry = Geometry.snapshot()
        scan(isRetry: false)
    }

    /// Runs the (potentially expensive) AX traversal on a background queue so the main run loop
    /// — which services the event tap — is never blocked. Results are handed back to the main
    /// thread to build the overlay.
    private func scan(isRetry: Bool) {
        let pid = activeFrontPID
        let bounds = geometry.axBounds
        let budget = activeBudget
        let generation = scanGeneration
        scanQueue.async { [weak self] in
            guard let self else { return }
            let start = DispatchTime.now()
            let elements = self.scanner.scanVisibleWindows(frontmostPID: pid, axBounds: bounds, budget: budget)
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
            DispatchQueue.main.async {
                guard self.scanGeneration == generation else { return }
                self.finishScan(elements: elements, isRetry: isRetry, elapsedMs: elapsedMs)
            }
        }
    }

    private func finishScan(elements: [ScannedElement], isRetry: Bool, elapsedMs: Double) {
        // The user may have cancelled (Esc) while the scan was in flight.
        guard state == .activating else { return }

        let frontName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        Log.write(String(format: "scan (retry=%@): frontmost=%@ elements=%d in %.0fms",
                         isRetry ? "true" : "false", frontName, elements.count, elapsedMs))

        guard !elements.isEmpty else {
            // A freshly-enabled Chromium/Electron accessibility tree may still be building.
            // Give it a beat and try once more before giving up.
            if !isRetry {
                let generation = scanGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    guard let self, self.state == .activating, self.scanGeneration == generation else { return }
                    self.scan(isRetry: true)
                }
            } else {
                reset()
            }
            return
        }

        let labels = hintGenerator.generate(count: elements.count)
        hintAlphabet = Set(HintGenerator.alphabet(forCount: labels.count))
        hintToElement.removeAll(keepingCapacity: true)
        boxes.removeAll(keepingCapacity: true)
        typedBuffer = ""

        for (label, element) in zip(labels, elements) {
            hintToElement[label] = element
            boxes.append(HintBox(
                cocoaRect: geometry.cocoaGlobalRect(fromAX: element.frame),
                label: label
            ))
        }

        // Never capture the keyboard for hints nobody can see (no display, or every element
        // lies outside all displays).
        guard !geometry.route(boxes).isEmpty else {
            Log.write("hints: nothing to draw on any display — not entering hint mode")
            reset()
            return
        }
        overlay.show(boxes: boxes, geometry: geometry, typedPrefix: "")
        state = .active
        // The five seconds count from the moment the hints can be read, not from the key press.
        idleTimer.restart()
    }

    private func refreshOverlay() {
        overlay.updatePrefix(typedBuffer, boxes: boxes, geometry: geometry)
    }

    private func execute(_ target: ScannedElement) {
        reset()
        // Off the main thread (see `ActionExecutor.queue`). The overlay is already ordered out
        // by `reset()`, so a synthetic click lands on the app.
        ActionExecutor.queue.async {
            ActionExecutor.execute(target)
        }
    }

    private func cancel() {
        reset()
    }

    private func reset() {
        scanGeneration += 1
        idleTimer.stop()
        overlay.hide()
        hintToElement.removeAll(keepingCapacity: true)
        boxes.removeAll(keepingCapacity: true)
        typedBuffer = ""
        state = .idle
    }
}
