import CoreGraphics
import Foundation

/// The modifier keys a shortcut can require.
struct ShortcutModifiers: OptionSet, Codable, Hashable {
    let rawValue: Int

    static let control = ShortcutModifiers(rawValue: 1 << 0)
    static let option = ShortcutModifiers(rawValue: 1 << 1)
    static let shift = ShortcutModifiers(rawValue: 1 << 2)
    static let command = ShortcutModifiers(rawValue: 1 << 3)

    /// The four modifiers held in `flags`; every other flag bit (Caps Lock, Fn, keypad) is ignored.
    init(flags: CGEventFlags) {
        var value: ShortcutModifiers = []
        if flags.contains(.maskControl) { value.insert(.control) }
        if flags.contains(.maskAlternate) { value.insert(.option) }
        if flags.contains(.maskShift) { value.insert(.shift) }
        if flags.contains(.maskCommand) { value.insert(.command) }
        self = value
    }

    init(rawValue: Int) {
        self.rawValue = rawValue
    }
}

/// A key plus modifiers that starts one of Sigil's functions.
struct Shortcut: Equatable, Codable {
    let keyCode: Int64
    let modifiers: ShortcutModifiers
    /// What to show for the key ("Space", "W"), captured when the shortcut was recorded so the
    /// name follows the keyboard layout in use at that time.
    let keyName: String

    init(keyCode: Int64, modifiers: ShortcutModifiers, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }

    /// The shortcut a key press would record.
    init(stroke: KeyStroke) {
        self.init(
            keyCode: stroke.keyCode,
            modifiers: ShortcutModifiers(flags: stroke.flags),
            keyName: Self.keyName(keyCode: stroke.keyCode, characters: stroke.characters)
        )
    }

    /// Same key, and exactly these modifiers: one more or one fewer is a different shortcut.
    func matches(_ stroke: KeyStroke) -> Bool {
        stroke.keyCode == keyCode && ShortcutModifiers(flags: stroke.flags) == modifiers
    }

    /// More than half of this shortcut's modifiers are held, and none it does not use. With
    /// two modifiers that means both; with three, any two.
    func modifiersMostlyHeld(_ held: ShortcutModifiers) -> Bool {
        guard held.isSubset(of: modifiers) else { return false }
        return held.rawValue.nonzeroBitCount * 2 > modifiers.rawValue.nonzeroBitCount
    }

    /// True at the moment the held modifiers cross that threshold: the key itself is likely to
    /// follow, so work for the shortcut can start early. Requiring most of the modifiers keeps
    /// an everyday single modifier press from triggering it.
    func shouldPrepare(previous: ShortcutModifiers, current: ShortcutModifiers) -> Bool {
        modifiersMostlyHeld(current) && !modifiersMostlyHeld(previous)
    }

    /// Same key and modifiers, whatever name the key was recorded under.
    func sameKeys(as other: Shortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    /// A shortcut must hold Control, Option or Command; otherwise a plain (or shifted) key
    /// could no longer be typed anywhere.
    var hasRequiredModifier: Bool {
        !modifiers.isDisjoint(with: [.control, .option, .command])
    }

    /// For display, in the order macOS menus use: ⌃⌥⇧⌘ then the key.
    var display: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + keyName
    }

    static func keyName(keyCode: Int64, characters: String) -> String {
        if let special = specialKeyNames[keyCode] { return special }
        let trimmed = characters.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed.count == 1, let scalar = trimmed.unicodeScalars.first, scalar.value > 0x20, scalar.value != 0x7F,
           !(0xF700...0xF8FF).contains(scalar.value) {
            return trimmed
        }
        return "Key \(keyCode)"
    }

    private static let specialKeyNames: [Int64: String] = [
        49: "Space", 36: "Return", 76: "Enter", 48: "Tab", 51: "Delete", 117: "Forward Delete", 53: "Esc",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
}

/// Sigil's functions that are started by a shortcut.
enum ShortcutAction: String, CaseIterable {
    case hints
    case switcher
    case workspaces

    var title: String {
        switch self {
        case .hints: return "Hints"
        case .switcher: return "Window switcher"
        case .workspaces: return "Workspaces"
        }
    }

    var defaultShortcut: Shortcut {
        switch self {
        case .hints: return Shortcut(keyCode: 49, modifiers: [.control, .option], keyName: "Space")
        case .switcher: return Shortcut(keyCode: 48, modifiers: [.control, .option], keyName: "Tab")
        case .workspaces: return Shortcut(keyCode: 13, modifiers: [.control, .option], keyName: "W")
        }
    }
}

/// What happened when a shortcut was set or reset.
enum ShortcutChange: Equatable {
    case saved
    /// Refused: it holds none of Control, Option, Command.
    case needsModifier
    /// Refused: another function already uses these keys.
    case usedBy(ShortcutAction)
}

/// Turns the key press made while a Settings row is recording into a saved shortcut, a
/// cancellation, or a refusal with the reason to show.
enum ShortcutRecorder {
    enum Outcome: Equatable {
        case saved
        case cancelled
        case refused(String)
    }

    static func record(_ stroke: KeyStroke, for action: ShortcutAction, in settings: SigilSettings) -> Outcome {
        let shortcut = Shortcut(stroke: stroke)
        if stroke.keyCode == KeyStroke.escape, shortcut.modifiers.isEmpty { return .cancelled }
        return outcome(of: settings.setShortcut(shortcut, for: action), shortcut: shortcut)
    }

    static func outcome(of change: ShortcutChange, shortcut: Shortcut) -> Outcome {
        switch change {
        case .saved:
            return .saved
        case .needsModifier:
            return .refused("\(shortcut.display) alone can't be a shortcut. Hold Control, Option or Command with it.")
        case .usedBy(let other):
            return .refused("\(shortcut.display) is already used by \(other.title).")
        }
    }
}
