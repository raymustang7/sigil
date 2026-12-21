import Foundation

/// Which colour scheme Sigil's own windows (hints, switcher, Settings) use.
enum AppearanceMode: String, CaseIterable {
    /// Follow the macOS Light/Dark setting.
    case system
    case light
    case dark
}

/// User-tunable settings, persisted in `UserDefaults`. Read on the main thread (at hint-mode
/// activation, in the Settings window) and handed to background work as plain values.
final class SigilSettings {
    static let shared = SigilSettings()

    /// Visual mode is switched off for now: its hotkey is ignored and its menu item hidden while
    /// it is evaluated. The code stays in place so it can be re-enabled by flipping this flag.
    static let visualModeEnabled = false

    /// Maximum hints shown at once, shared fairly across visible windows (see `HintBudget`).
    static let defaultHintBudget = 800
    /// Lower bound keeps hint mode useful; upper bound is the number of two-character labels the
    /// 35-character alphabet can produce (35 × 35), so every hint stays two keystrokes.
    static let hintBudgetRange = 100...1225
    static let hintBudgetKey = "com.sigil.hintBudget"

    static let appearanceModeKey = "com.sigil.appearanceMode"

    static let resaveWorkspaceOnLeaveKey = "com.sigil.workspaces.resaveOnLeave"

    /// Fired after any setting changes value.
    var onChange: (() -> Void)?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hintBudget: Int {
        get {
            guard defaults.object(forKey: Self.hintBudgetKey) != nil else { return Self.defaultHintBudget }
            return Self.clampBudget(defaults.integer(forKey: Self.hintBudgetKey))
        }
        set {
            let clamped = Self.clampBudget(newValue)
            guard clamped != hintBudget else { return }
            defaults.set(clamped, forKey: Self.hintBudgetKey)
            onChange?()
        }
    }

    var appearanceMode: AppearanceMode {
        get {
            defaults.string(forKey: Self.appearanceModeKey).flatMap(AppearanceMode.init(rawValue:)) ?? .system
        }
        set {
            guard newValue != appearanceMode else { return }
            defaults.set(newValue.rawValue, forKey: Self.appearanceModeKey)
            onChange?()
        }
    }

    /// When on, the workspace being left is re-snapshotted on every switch, so changes made while
    /// in it (new tabs, moved windows) carry over. Off by default: snapshots change only on an
    /// explicit Save or Update.
    var resaveWorkspaceOnLeave: Bool {
        get { defaults.bool(forKey: Self.resaveWorkspaceOnLeaveKey) }
        set {
            guard newValue != resaveWorkspaceOnLeave else { return }
            defaults.set(newValue, forKey: Self.resaveWorkspaceOnLeaveKey)
            onChange?()
        }
    }

    // MARK: - Shortcuts

    static func shortcutKey(for action: ShortcutAction) -> String {
        "com.sigil.shortcut.\(action.rawValue)"
    }

    /// Decoded shortcuts. The keyboard tap asks on every key press, so they are not re-read
    /// from `UserDefaults` each time.
    private var shortcutCache: [ShortcutAction: Shortcut] = [:]

    func shortcut(for action: ShortcutAction) -> Shortcut {
        if let cached = shortcutCache[action] { return cached }
        var value = action.defaultShortcut
        if let data = defaults.data(forKey: Self.shortcutKey(for: action)),
           let stored = try? JSONDecoder().decode(Shortcut.self, from: data), stored.hasRequiredModifier {
            value = stored
        }
        shortcutCache[action] = value
        return value
    }

    /// The function `stroke` starts, if any.
    func action(matching stroke: KeyStroke) -> ShortcutAction? {
        ShortcutAction.allCases.first { shortcut(for: $0).matches(stroke) }
    }

    /// A shortcut still held down. Its repeats are swallowed and do nothing; otherwise holding
    /// one would open and close its mode over and over, or type into the mode it just opened.
    func isHeldShortcut(_ stroke: KeyStroke) -> Bool {
        stroke.isRepeat && action(matching: stroke) != nil
    }

    /// Saves `shortcut` for `action` unless it lacks a modifier or another function has it.
    @discardableResult
    func setShortcut(_ shortcut: Shortcut, for action: ShortcutAction) -> ShortcutChange {
        guard shortcut.hasRequiredModifier else { return .needsModifier }
        if let holder = ShortcutAction.allCases.first(where: { $0 != action && self.shortcut(for: $0).sameKeys(as: shortcut) }) {
            return .usedBy(holder)
        }
        let changed = shortcut != self.shortcut(for: action)
        if shortcut == action.defaultShortcut {
            defaults.removeObject(forKey: Self.shortcutKey(for: action))
        } else if let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: Self.shortcutKey(for: action))
        }
        shortcutCache[action] = shortcut
        if changed { onChange?() }
        return .saved
    }

    @discardableResult
    func resetShortcut(for action: ShortcutAction) -> ShortcutChange {
        setShortcut(action.defaultShortcut, for: action)
    }

    func resetHintBudget() {
        let changed = hintBudget != Self.defaultHintBudget
        defaults.removeObject(forKey: Self.hintBudgetKey)
        if changed { onChange?() }
    }

    static func clampBudget(_ value: Int) -> Int {
        min(max(value, hintBudgetRange.lowerBound), hintBudgetRange.upperBound)
    }
}
