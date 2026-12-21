import AppKit

/// Drives the window switcher: hotkey → ranked previews of every on-screen window → type a
/// tile's letters to jump to that window.
// `@unchecked Sendable`: only ever touched on the main thread.
final class WindowSwitcherController: @unchecked Sendable {
    private enum State {
        case idle
        /// Waiting for the tracker's snapshot; keys are swallowed.
        case loading
        case active
        /// Showing the "needs Screen Recording" notice.
        case notice
    }

    private let tracker: WindowActivityTracker
    private let panel = SwitcherPanelController()

    private var state: State = .idle
    /// Bumped on every open and close so late previews from an earlier opening are ignored.
    private var session = 0
    /// Previews from earlier openings, shown at once while fresh ones are captured.
    private var previews = PreviewCache()
    private var pacing = CapturePacing()
    /// Closes the switcher when no key has been pressed for a while. Not used for the
    /// permission notice, which has to be read.
    private lazy var idleTimer = IdleTimer(seconds: SigilTimeouts.windowSwitcher) { [weak self] in
        guard let self, self.state == .loading || self.state == .active else { return }
        Log.write("switcher: closed after \(Int(SigilTimeouts.windowSwitcher)) s without a key")
        self.close()
    }
    /// Twice the tallest tile, so previews stay sharp on Retina displays at any grid size.
    private static let previewPixelHeight = Int(SwitcherGridLayout.maxTileHeight * 2)
    private var shown: [WindowInfo] = []
    private var labels: [String] = []
    private var typed = ""

    init(tracker: WindowActivityTracker) {
        self.tracker = tracker
    }

    var isActive: Bool { state != .idle }

    /// The Window switcher shortcut from Settings.
    func isActivationHotkey(_ stroke: KeyStroke) -> Bool {
        SigilSettings.shared.shortcut(for: .switcher).matches(stroke)
    }

    func activate() {
        // Always the primary display (the one set as "Main display" in System Settings), not the
        // display that currently has keyboard focus: the panel then opens in one known place.
        guard let screen = NSScreen.screens.first else { return }
        session += 1

        guard WindowCapture.hasPermission else {
            Log.write("switcher: Screen Recording not granted — showing notice")
            WindowCapture.requestPermission()
            panel.showPermissionNotice(on: screen)
            state = .notice
            return
        }

        // The tracker cannot start before the permission exists; make sure it runs from now on.
        tracker.start()
        state = .loading
        idleTimer.restart()
        let opening = session
        tracker.snapshot { [weak self] snapshot in
            guard let self, self.state == .loading, self.session == opening else { return }
            self.present(snapshot, on: screen)
        }
    }

    private func present(_ snapshot: WindowActivityTracker.Snapshot, on screen: NSScreen) {
        previews.prune(live: WindowCatalog.existingWindowIDs())
        let byID = Dictionary(uniqueKeysWithValues: snapshot.windows.map { ($0.id, $0) })
        let candidates = snapshot.windows.map { window in
            WindowCandidate(
                id: window.id,
                part: window.part,
                isCurrent: window.id == snapshot.currentID,
                zIndex: window.zIndex,
                signals: snapshot.signals[window.id]
                    ?? WindowSignals(recencyRank: nil, audio: false, contentChangeShare: 0, secondsSinceTitleChange: nil)
            )
        }
        let ranked = WindowScore.listable(candidates)
        let rankedWindows = ranked.compactMap { byID[$0.id] }

        let layout = SwitcherGridLayout.layout(
            aspects: rankedWindows.map { $0.bounds.width / $0.bounds.height },
            displaySize: screen.visibleFrame.size
        )
        shown = Array(rankedWindows.prefix(layout.previewFrames.count))
        labels = SwitcherLabels.assign(count: shown.count)
        typed = ""

        var icons: [pid_t: NSImage] = [:]
        let tiles: [SwitcherTile] = zip(shown, labels).enumerated().map { index, pair in
            let (window, label) = pair
            if icons[window.pid] == nil {
                icons[window.pid] = NSRunningApplication(processIdentifier: window.pid)?.icon
            }
            let markers = WindowScore.markers(ranked[index].signals)
            return SwitcherTile(
                id: window.id,
                label: label,
                title: window.title.isEmpty ? window.appName : window.title,
                appIcon: icons[window.pid],
                preview: snapshot.thumbnails[window.id] ?? previews.preview(for: window.id),
                part: window.part,
                audio: markers.audio,
                activity: markers.activity
            )
        }

        panel.show(tiles: tiles, layout: layout, typed: typed, on: screen)
        state = .active
        // The two seconds count from the moment the panel is up.
        idleTimer.restart()
        Log.write("switcher: opened with \(shown.count) windows (\(layout.hiddenCount) not shown)")

        // Usually the previews were captured a moment ago, when the shortcut's modifiers went
        // down. If not (first press was the whole chord at once, or a slow start), capture now.
        if !shown.isEmpty, !pacing.isFresh(now: CFAbsoluteTimeGetCurrent()) {
            capturePreviews()
        }
    }

    // MARK: - Previews

    /// Called when the shortcut's modifiers have just been pressed: the switcher is probably
    /// about to open, so its previews are captured ahead of time.
    func prepare() {
        guard state == .idle, WindowCapture.hasPermission else { return }
        capturePreviews()
    }

    /// Captures every on-screen window, keeps the pictures for this and later openings, and
    /// puts them on the panel if it is open when they arrive.
    private func capturePreviews() {
        guard pacing.begin(now: CFAbsoluteTimeGetCurrent()) else { return }
        Task { [weak self] in
            let ids = WindowCatalog.onScreenWindows().map(\.id)
            let images = await WindowCapture.capture(windowIDs: ids, maxPixelHeight: Self.previewPixelHeight)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pacing.finish(now: CFAbsoluteTimeGetCurrent())
                self.previews.store(images)
                guard self.state == .active else { return }
                for (id, image) in images {
                    self.panel.setPreview(image, for: id)
                }
            }
        }
    }

    // MARK: - Mouse

    /// A click outside the panel closes the switcher and is passed on; a click on the panel is
    /// swallowed. Returns `true` to consume the click.
    func handleClick(at location: CGPoint) -> Bool {
        guard state != .idle else { return false }
        if PanelClick.isInside(eventLocation: location, panelFrame: panel.visibleFrame) { return true }
        close()
        return false
    }

    // MARK: - Key handling

    /// Every key is swallowed while the switcher is up.
    func handle(_ stroke: KeyStroke) -> Bool {
        if state == .loading || state == .active { idleTimer.restart() }
        switch state {
        case .idle:
            return false
        case .loading, .notice:
            if stroke.keyCode == KeyStroke.escape || isActivationHotkey(stroke) { close() }
            return true
        case .active:
            handleActiveKey(stroke)
            return true
        }
    }

    private func handleActiveKey(_ stroke: KeyStroke) {
        if stroke.keyCode == KeyStroke.escape || isActivationHotkey(stroke) {
            close()
            return
        }
        switch stroke.keyCode {
        case KeyStroke.returnKey, KeyStroke.enterKey:
            if !shown.isEmpty { select(0) }
        case KeyStroke.delete:
            guard !typed.isEmpty else { return }
            typed.removeLast()
            panel.setTyped(typed)
        default:
            guard stroke.characters.count == 1, let character = stroke.characters.first, character.isLetter else {
                return
            }
            let attempt = typed + String(character)
            switch SwitcherLabels.resolve(typed: attempt, labels: labels) {
            case .exact(let index):
                select(index)
            case .partial:
                typed = attempt
                panel.setTyped(typed)
            case .none:
                break
            }
        }
    }

    // MARK: - Lifecycle

    private func select(_ index: Int) {
        guard shown.indices.contains(index) else { return }
        let window = shown[index]
        close()
        // Take the panel down before focusing so it is not fighting the window being raised.
        DispatchQueue.main.async {
            WindowSwitcher.focus(window)
        }
    }

    private func close() {
        idleTimer.stop()
        session += 1
        panel.hide()
        shown = []
        labels = []
        typed = ""
        state = .idle
    }
}
