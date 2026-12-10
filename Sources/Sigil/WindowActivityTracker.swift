import AppKit
import CoreGraphics

/// What Sigil remembers about windows between openings of the switcher. A plain value with no
/// system access, so its rules can be tested directly.
struct ActivityState {
    /// Most recently used first.
    private var mru: [CGWindowID] = []
    private var titles: [CGWindowID: String] = [:]
    private var titleChangedAt: [CGWindowID: TimeInterval] = [:]
    private var lastSignature: [CGWindowID: [UInt8]] = [:]
    /// Recent picture comparisons, oldest first; true = the picture changed.
    private var changes: [CGWindowID: [Bool]] = [:]

    /// Adds windows not seen before to the end of the list, in front-to-back order (which
    /// approximates recent use). Windows already in the list keep their place, so history is
    /// never overwritten; a window that comes back after leaving the screen gets a rank again.
    mutating func seed(zOrder: [CGWindowID]) {
        for id in zOrder where !mru.contains(id) { mru.append(id) }
    }

    mutating func noteFront(_ id: CGWindowID) {
        if mru.first == id { return }
        mru.removeAll { $0 == id }
        mru.insert(id, at: 0)
    }

    /// The first title seen for a window is a baseline, not a change.
    mutating func noteTitle(_ id: CGWindowID, _ title: String, now: TimeInterval) {
        if let previous = titles[id], previous != title {
            titleChangedAt[id] = now
        }
        titles[id] = title
    }

    mutating func noteSample(_ id: CGWindowID, signature: [UInt8]) {
        if let previous = lastSignature[id] {
            var recent = changes[id] ?? []
            recent.append(ImageDiff.differs(previous, signature))
            if recent.count > WindowScoreConfig.contentSampleWindow {
                recent.removeFirst(recent.count - WindowScoreConfig.contentSampleWindow)
            }
            changes[id] = recent
        }
        lastSignature[id] = signature
    }

    /// Forgets windows that no longer exist.
    mutating func prune(live: Set<CGWindowID>) {
        mru.removeAll { !live.contains($0) }
        titles = titles.filter { live.contains($0.key) }
        titleChangedAt = titleChangedAt.filter { live.contains($0.key) }
        lastSignature = lastSignature.filter { live.contains($0.key) }
        changes = changes.filter { live.contains($0.key) }
    }

    func signals(for id: CGWindowID, current: CGWindowID?, audio: Bool, now: TimeInterval) -> WindowSignals {
        let others = mru.filter { $0 != current }
        let changed = (changes[id] ?? []).filter { $0 }.count
        return WindowSignals(
            recencyRank: others.firstIndex(of: id),
            audio: audio,
            contentChangeShare: Double(changed) / Double(WindowScoreConfig.contentSampleWindow),
            secondsSinceTitleChange: titleChangedAt[id].map { max(0, now - $0) }
        )
    }
}

/// Runs in the background and keeps `ActivityState` current, so the switcher can rank windows
/// the instant it opens. Does nothing until Screen Recording is granted, and rests while the
/// screen is asleep or the session is switched out.
// `@unchecked Sendable`: mutable state is confined to `queue` (or to main where marked).
final class WindowActivityTracker: @unchecked Sendable {
    struct Snapshot {
        /// Fresh list, front to back.
        let windows: [WindowInfo]
        let signals: [CGWindowID: WindowSignals]
        let currentID: CGWindowID?
        /// Most recent background pictures; empty when background sampling is off.
        let thumbnails: [CGWindowID: CGImage]
    }

    /// Height of the pictures kept for showing as tiles before fresh ones arrive.
    static let thumbnailPixelHeight = 360
    /// Keystrokes refresh "the front window was just used" at most this often.
    private static let keystrokeRefreshInterval: TimeInterval = 1.0

    private let queue = DispatchQueue(label: "com.sigil.activity", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []

    // Touched only on `queue`.
    private var state = ActivityState()
    private var thumbnails: [CGWindowID: CGImage] = [:]
    private var capturing = false
    private var paused = false

    /// The frontmost app, as AppKit reports it on the main thread.
    private var frontPID: pid_t?

    // Touched only on the main thread.
    private var lastKeystrokeRefresh: TimeInterval = 0

    /// The window the user is in: the frontmost app's first window in the front-to-back list.
    /// nil when that app has no listed window (Finder showing only the desktop, Sigil's own
    /// Settings), so that no other app's window is mistaken for the current one.
    static func currentWindow(in windows: [WindowInfo], frontPID: pid_t?) -> CGWindowID? {
        guard let frontPID else { return nil }
        return windows.first { $0.pid == frontPID }?.id
    }

    /// Safe to call repeatedly; starts once Screen Recording has been granted.
    func start() {
        guard timer == nil, WindowCapture.hasPermission else { return }

        let center = NSWorkspace.shared.notificationCenter
        let initialFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async { [weak self] in self?.frontPID = initialFront }
        let pause: (Notification) -> Void = { [weak self] _ in self?.queue.async { self?.paused = true } }
        let resume: (Notification) -> Void = { [weak self] _ in self?.queue.async { self?.paused = false } }
        observers = [
            center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: nil, using: pause),
            center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: nil, using: pause),
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: nil, using: resume),
            center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: nil, using: resume),
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                self?.queue.async { self?.frontPID = pid }
            },
        ]

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: WindowScoreConfig.sampleInterval, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
        Log.write("activity: tracker started (backgroundSampling=\(WindowScoreConfig.backgroundSampling))")
    }

    func stop() {
        timer?.cancel()
        timer = nil
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0) }
        observers = []
    }

    /// Call for keys Sigil lets through: the window being typed into was just used.
    func noteKeystroke() {
        guard timer != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastKeystrokeRefresh >= Self.keystrokeRefreshInterval else { return }
        lastKeystrokeRefresh = now
        queue.async { [weak self] in
            guard let self, !self.paused else { return }
            _ = self.observe()
        }
    }

    /// A fresh window list with everything known about each window. `completion` runs on main.
    func snapshot(completion: @escaping (Snapshot) -> Void) {
        // The user is waiting on this one: run it ahead of the background ticks.
        queue.async(qos: .userInteractive) { [weak self] in
            guard let self else { return }
            let (windows, currentID) = self.observe()
            let playing = AudioActivity.pidsPlayingAudio(windowOwners: Set(windows.map(\.pid)))
            let now = ProcessInfo.processInfo.systemUptime
            var signals: [CGWindowID: WindowSignals] = [:]
            for window in windows {
                signals[window.id] = self.state.signals(
                    for: window.id, current: currentID, audio: playing.contains(window.pid), now: now
                )
            }
            let snapshot = Snapshot(
                windows: windows, signals: signals, currentID: currentID, thumbnails: self.thumbnails
            )
            DispatchQueue.main.async { completion(snapshot) }
        }
    }

    // MARK: - On `queue`

    private func tick() {
        guard !paused else { return }
        let (windows, _) = observe()
        guard WindowScoreConfig.backgroundSampling, !capturing, !windows.isEmpty else { return }
        capturing = true
        let ids = windows.map(\.id)
        Task { [weak self] in
            let images = await WindowCapture.capture(windowIDs: ids, maxPixelHeight: Self.thumbnailPixelHeight)
            self?.queue.async {
                guard let self else { return }
                for (id, image) in images {
                    self.thumbnails[id] = image
                    self.state.noteSample(id, signature: ImageDiff.signature(image))
                }
                self.capturing = false
            }
        }
    }

    /// Reads the window list and folds titles, the front window, and closures into the state.
    /// Returns the list and the window the user is in.
    private func observe() -> ([WindowInfo], CGWindowID?) {
        let windows = WindowCatalog.onScreenWindows()
        // Forget only windows that no longer exist anywhere. One that is merely off screen
        // (another Space, a hidden app, minimized) keeps its history for when it returns.
        let live = WindowCatalog.existingWindowIDs().union(windows.map(\.id))
        state.prune(live: live)
        let onScreen = Set(windows.map(\.id))
        thumbnails = thumbnails.filter { onScreen.contains($0.key) }
        state.seed(zOrder: windows.map(\.id))

        let now = ProcessInfo.processInfo.systemUptime
        for window in windows {
            state.noteTitle(window.id, window.title, now: now)
        }

        let current = Self.currentWindow(in: windows, frontPID: frontPID)
        if let current { state.noteFront(current) }
        return (windows, current)
    }
}
