import AppKit
import ApplicationServices

/// Activates a resolved element. Prefers semantic Accessibility actions and falls back to a
/// synthetic mouse click at the element's centre when no usable action is exposed.
enum ActionExecutor {
    private static let textRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
        "AXSearchField",
    ]

    /// Everything here talks to other apps over Accessibility, which blocks until the app
    /// answers. It runs on this queue, never on the main thread: the keyboard tap lives there,
    /// and a slow app would otherwise freeze typing system-wide.
    static let queue = DispatchQueue(label: "com.sigil.activate", qos: .userInteractive)

    /// How long one Accessibility call may wait for the target app.
    static let messagingTimeout: Float = 2.0

    enum ActionResult: Equatable {
        /// The action was performed.
        case done
        /// The app refused quickly; another action or a click may work.
        case tryNext
        /// The app took the request but did not answer in time. Do nothing more.
        case stop
    }

    /// What to do after asking an element to perform an action.
    static func afterAction(error: AXError, elapsed: TimeInterval) -> ActionResult {
        if error == .success { return .done }
        if error == .cannotComplete, timedOut(elapsed: elapsed) { return .stop }
        return .tryNext
    }

    /// A call that used (nearly) the whole timeout: the app is not answering.
    static func timedOut(elapsed: TimeInterval) -> Bool {
        elapsed >= Double(messagingTimeout) * 0.9
    }

    private static func perform(_ element: AXUIElement, _ action: String) -> ActionResult {
        let start = CFAbsoluteTimeGetCurrent()
        let error = AXUIElementPerformAction(element, action as CFString)
        return afterAction(error: error, elapsed: CFAbsoluteTimeGetCurrent() - start)
    }

    /// Call on `queue`.
    static func execute(_ scanned: ScannedElement) {
        let element = scanned.element
        // The timeout set on an app element does not carry over to its children.
        AXUIElementSetMessagingTimeout(element, messagingTimeout)

        // One cheap question first. If the app does not answer it, do nothing at all: every
        // further call would wait out its own timeout, and a click arriving seconds later would
        // land on whatever is under that spot by then.
        let asked = CFAbsoluteTimeGetCurrent()
        _ = AX.copyValue(element, kAXRoleAttribute as String)
        if timedOut(elapsed: CFAbsoluteTimeGetCurrent() - asked) {
            Log.write("execute: role=\(scanned.role) app is not responding — nothing done")
            return
        }

        // Semantic AX actions (AXPress, focus) operate on the element directly regardless of
        // z-order and activate it in place. A synthetic click is a real click — macOS won't
        // deliver it to a non-focused window without activating that window first — so it is
        // used only when no AX action applies, and raises the target window when needed.

        // Text inputs: focusing is the useful action, not "pressing". Make the owning app/window
        // key first; some apps accept AXFocused visually while keyboard events still belong
        // elsewhere until the window has been activated.
        if textRoles.contains(scanned.role) {
            focusTextInput(scanned)
            return
        }

        if scanned.prefersSyntheticClick {
            Log.write("execute: web content role=\(scanned.role) via synthetic click")
            click(scanned)
            return
        }

        let actions = AX.actions(element)
        // AXPress first; some controls expose more specific actions.
        let candidates = [kAXPressAction as String, kAXConfirmAction as String, kAXPickAction as String,
                          kAXIncrementAction as String]
        for action in candidates where actions.contains(action) {
            switch perform(element, action) {
            case .done:
                Log.write("execute: role=\(scanned.role) via \(action)")
                return
            case .stop:
                Log.write("execute: role=\(scanned.role) \(action) got no answer in time — not clicking as well")
                return
            case .tryNext:
                continue
            }
        }

        Log.write("execute: role=\(scanned.role) via fallback synthetic click")
        click(scanned)
    }

    private static func focusTextInput(_ scanned: ScannedElement) {
        let focus = {
            if AX.setBool(scanned.element, kAXFocusedAttribute as String, true) {
                Log.write("execute: role=\(scanned.role) via AXFocused")
                return
            }
            Log.write("execute: role=\(scanned.role) via fallback synthetic click")
            syntheticClick(atAX: CGPoint(x: scanned.frame.midX, y: scanned.frame.midY))
        }

        if activateOwningWindowIfNeeded(scanned) {
            queue.asyncAfter(deadline: .now() + 0.05, execute: focus)
        } else {
            focus()
        }
    }

    /// Posts a synthetic click at the element centre. If the element's window isn't the focused
    /// window, it is raised first and the click deferred a beat, since a coordinate click only
    /// registers in the focused window.
    private static func click(_ scanned: ScannedElement) {
        let point = CGPoint(x: scanned.frame.midX, y: scanned.frame.midY)

        guard activateOwningWindowIfNeeded(scanned) else {
            syntheticClick(atAX: point)
            return
        }

        queue.asyncAfter(deadline: .now() + 0.05) {
            syntheticClick(atAX: point)
        }
    }

    /// Activates and raises the element's owning window when it is not already the focused window.
    /// Returns `true` when activation was requested and callers should defer coordinate/AX actions
    /// a beat for AppKit and the target app to settle.
    private static func activateOwningWindowIfNeeded(_ scanned: ScannedElement) -> Bool {
        guard let window = windowElement(of: scanned.element), !isFocusedWindow(window) else {
            return false
        }

        var pid: pid_t = 0
        if AXUIElementGetPid(scanned.element, &pid) == .success,
           let app = NSRunningApplication(processIdentifier: pid) {
            app.activate()
        }
        AX.perform(window, kAXRaiseAction as String)
        Log.write("execute: raised target window before activation")
        return true
    }

    /// The AX window an element belongs to, if it exposes one.
    private static func windowElement(of element: AXUIElement) -> AXUIElement? {
        guard let value = AX.copyValue(element, kAXWindowAttribute as String),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let window = value as! AXUIElement
        AXUIElementSetMessagingTimeout(window, messagingTimeout)
        return window
    }

    /// Whether `window` is the currently focused window of the frontmost app.
    private static func isFocusedWindow(_ window: AXUIElement) -> Bool {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return false }
        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
        guard let focused = AX.copyValue(appElement, kAXFocusedWindowAttribute as String),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        return CFEqual(window, focused)
    }

    /// Posts a left mouse down/up at the given point. `point` is in Accessibility/Quartz global
    /// coordinates (top-left origin), which is exactly what `CGEvent` mouse posting expects.
    private static func syntheticClick(atAX point: CGPoint) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: point,
            mouseButton: .left
        )
        let up = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: point,
            mouseButton: .left
        )
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
