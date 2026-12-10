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
    private var shown: [WindowInfo] = []
    private var labels: [String] = []
    private var typed = ""

    init(tracker: WindowActivityTracker) {
        self.tracker = tracker
    }

    var isActive: Bool { state != .idle }

    /// Ctrl + Shift + Space.
    func isActivationHotkey(_ stroke: KeyStroke) -> Bool {
        stroke.keyCode == KeyStroke.space
            && stroke.hasControl
            && stroke.hasShift
            && !stroke.hasCommand
            && !stroke.hasOption
    }

    func activate() {
        guard let screen = NSScreen.main else { return }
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
        let opening = session
        tracker.snapshot { [weak self] snapshot in
            guard let self, self.state == .loading, self.session == opening else { return }
            self.present(snapshot, on: screen)
        }
    }

    private func present(_ snapshot: WindowActivityTracker.Snapshot, on screen: NSScreen) {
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
                preview: snapshot.thumbnails[window.id],
                part: window.part,
                audio: markers.audio,
                activity: markers.activity
            )
        }

        panel.show(tiles: tiles, layout: layout, typed: typed, on: screen)
        state = .active
        Log.write("switcher: opened with \(shown.count) windows (\(layout.hiddenCount) not shown)")

        // Fresh, sharper previews replace the cached ones as they arrive.
        let opening = session
        let ids = shown.map(\.id)
        let pixelHeight = Int(layout.tileHeight * 2)
        guard !ids.isEmpty else { return }
        Task { [weak self] in
            let images = await WindowCapture.capture(windowIDs: ids, maxPixelHeight: pixelHeight)
            DispatchQueue.main.async {
                guard let self, self.state == .active, self.session == opening else { return }
                for (id, image) in images {
                    self.panel.setPreview(image, for: id)
                }
            }
        }
    }

    // MARK: - Key handling

    /// Every key is swallowed while the switcher is up.
    func handle(_ stroke: KeyStroke) -> Bool {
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
        session += 1
        panel.hide()
        shown = []
        labels = []
        typed = ""
        state = .idle
    }
}
