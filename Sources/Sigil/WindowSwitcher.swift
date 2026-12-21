import AppKit
import ApplicationServices

/// Pairs a window-server window with its Accessibility counterpart. The two APIs share no
/// public identifier, so the pairing is by frame, with the title settling ties.
enum WindowMatch {
    /// Largest summed difference (|Δx| + |Δy| + |Δw| + |Δh|) still accepted as the same window.
    static let maxFrameDelta: CGFloat = 12
    /// Candidates this close to the best frame match are treated as equally good.
    private static let tieTolerance: CGFloat = 1

    /// Index of the candidate that is the window with these `bounds` and `title`, or nil when
    /// none is close enough (the window has closed or moved).
    static func best(candidates: [(frame: CGRect, title: String)], bounds: CGRect, title: String) -> Int? {
        let deltas = candidates.map { candidate -> CGFloat in
            abs(candidate.frame.minX - bounds.minX) + abs(candidate.frame.minY - bounds.minY)
                + abs(candidate.frame.width - bounds.width) + abs(candidate.frame.height - bounds.height)
        }
        guard let smallest = deltas.min(), smallest <= maxFrameDelta else { return nil }
        let tied = deltas.indices.filter { deltas[$0] - smallest <= tieTolerance }
        return tied.first { candidates[$0].title == title } ?? tied.first
    }
}

enum WindowSwitcher {
    /// Brings a window to the foreground: activates its app, then raises that window. Returns
    /// false when the app is no longer running. If the window itself can no longer be found,
    /// activating the app is all that happens.
    @discardableResult
    static func focus(_ window: WindowInfo) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: window.pid), !app.isTerminated else {
            Log.write("switcher: focus skipped — app is gone")
            return false
        }
        app.activate()
        // Raising the window talks to the app over Accessibility, which blocks until it
        // answers: keep that off the main thread, where the keyboard tap lives.
        ActionExecutor.queue.async { raise(window) }
        Log.write("switcher: focus \(window.appName)")
        return true
    }

    private static func raise(_ window: WindowInfo) {
        let appElement = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        let axWindows = AX.windows(appElement)
        var elements: [AXUIElement] = []
        var candidates: [(frame: CGRect, title: String)] = []
        for element in axWindows {
            AXUIElementSetMessagingTimeout(element, 0.5)
            guard let frame = AX.frame(element) else { continue }
            elements.append(element)
            candidates.append((frame, AX.string(element, kAXTitleAttribute as String) ?? ""))
        }
        if let index = WindowMatch.best(candidates: candidates, bounds: window.bounds, title: window.title) {
            AX.perform(elements[index], kAXRaiseAction as String)
            AX.setBool(elements[index], kAXMainAttribute as String, true)
        }
    }
}
