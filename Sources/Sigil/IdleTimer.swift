import Foundation

/// How long each mode stays up with no key pressed before it closes itself. A mode swallows the
/// whole keyboard while it is open, so one left open by accident must not stay that way.
enum SigilTimeouts {
    static let hints: TimeInterval = 5
    static let windowSwitcher: TimeInterval = 10
    static let workspacePicker: TimeInterval = 2
}

/// Calls `onFire` once, `seconds` after the last `restart()`. Main thread only.
final class IdleTimer {
    private let seconds: TimeInterval
    private let onFire: () -> Void
    private var timer: Timer?

    init(seconds: TimeInterval, onFire: @escaping () -> Void) {
        self.seconds = seconds
        self.onFire = onFire
    }

    /// Starts the countdown, or starts it over.
    func restart() {
        timer?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            self?.timer = nil
            self?.onFire()
        }
        // Common modes: it must also fire while a menu or a modal alert is tracking.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}
