import CoreGraphics
import XCTest
@testable import Sigil

final class ShortcutTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "ShortcutTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func stroke(_ keyCode: Int64, _ flags: CGEventFlags, _ characters: String = "") -> KeyStroke {
        KeyStroke(keyCode: keyCode, flags: flags, characters: characters)
    }

    // MARK: - Matching

    func testMatchesSameKeyAndModifiers() {
        let shortcut = Shortcut(keyCode: 49, modifiers: [.control, .shift], keyName: "Space")
        XCTAssertTrue(shortcut.matches(stroke(49, [.maskControl, .maskShift])))
    }

    func testDoesNotMatchWithAnExtraOrMissingModifier() {
        let shortcut = Shortcut(keyCode: 49, modifiers: [.control], keyName: "Space")
        XCTAssertFalse(shortcut.matches(stroke(49, [.maskControl, .maskShift])))
        XCTAssertFalse(shortcut.matches(stroke(49, [])))
        XCTAssertFalse(shortcut.matches(stroke(12, [.maskControl])))
    }

    func testIgnoresCapsLockAndOtherFlagBits() {
        let shortcut = Shortcut(keyCode: 49, modifiers: [.control], keyName: "Space")
        XCTAssertTrue(shortcut.matches(stroke(49, [.maskControl, .maskAlphaShift, .maskNumericPad, .maskSecondaryFn])))
    }

    // MARK: - Building from a key press

    func testBuiltFromStrokeTakesModifiersAndNamesTheKey() {
        let shortcut = Shortcut(stroke: stroke(13, [.maskControl, .maskAlternate, .maskAlphaShift], "W"))
        XCTAssertEqual(shortcut, Shortcut(keyCode: 13, modifiers: [.control, .option], keyName: "W"))
    }

    func testNamesSpecialKeys() {
        XCTAssertEqual(Shortcut.keyName(keyCode: 49, characters: " "), "Space")
        XCTAssertEqual(Shortcut.keyName(keyCode: 36, characters: "\r"), "Return")
        XCTAssertEqual(Shortcut.keyName(keyCode: 48, characters: "\t"), "Tab")
        XCTAssertEqual(Shortcut.keyName(keyCode: 123, characters: ""), "←")
        XCTAssertEqual(Shortcut.keyName(keyCode: 122, characters: ""), "F1")
        XCTAssertEqual(Shortcut.keyName(keyCode: 0, characters: "A"), "A")
        XCTAssertEqual(Shortcut.keyName(keyCode: 200, characters: ""), "Key 200")
    }

    func testDisplayPutsModifiersInMacOrder() {
        let all = Shortcut(keyCode: 13, modifiers: [.command, .shift, .option, .control], keyName: "W")
        XCTAssertEqual(all.display, "⌃⌥⇧⌘W")
        XCTAssertEqual(Shortcut(keyCode: 49, modifiers: [.control], keyName: "Space").display, "⌃Space")
    }

    // MARK: - Defaults

    func testDefaults() {
        let settings = SigilSettings(defaults: defaults)
        XCTAssertEqual(settings.shortcut(for: .hints).display, "⌃⌥Space")
        XCTAssertEqual(settings.shortcut(for: .switcher).display, "⌃⌥Tab")
        XCTAssertEqual(settings.shortcut(for: .workspaces).display, "⌃⌥W")
    }

    func testDefaultsFindTheirActions() {
        let settings = SigilSettings(defaults: defaults)
        XCTAssertEqual(settings.action(matching: stroke(49, [.maskControl, .maskAlternate])), .hints)
        XCTAssertEqual(settings.action(matching: stroke(48, [.maskControl, .maskAlternate])), .switcher)
        XCTAssertEqual(settings.action(matching: stroke(13, [.maskControl, .maskAlternate])), .workspaces)
        XCTAssertNil(settings.action(matching: stroke(49, [])))
    }

    // MARK: - Changing

    func testSavedShortcutAppliesAtOnceAndPersists() {
        let settings = SigilSettings(defaults: defaults)
        let custom = Shortcut(keyCode: 40, modifiers: [.command, .option], keyName: "K")
        XCTAssertEqual(settings.setShortcut(custom, for: .hints), .saved)
        XCTAssertEqual(settings.shortcut(for: .hints), custom)
        XCTAssertEqual(settings.action(matching: stroke(40, [.maskCommand, .maskAlternate])), .hints)
        XCTAssertNil(settings.action(matching: stroke(49, [.maskControl, .maskAlternate])), "the old shortcut is released")
        XCTAssertEqual(SigilSettings(defaults: defaults).shortcut(for: .hints), custom)
    }

    func testChangeNotifies() {
        let settings = SigilSettings(defaults: defaults)
        var fired = 0
        settings.onChange = { fired += 1 }
        _ = settings.setShortcut(Shortcut(keyCode: 40, modifiers: [.command], keyName: "K"), for: .hints)
        XCTAssertEqual(fired, 1)
    }

    func testRefusesShortcutWithoutControlOptionOrCommand() {
        let settings = SigilSettings(defaults: defaults)
        XCTAssertEqual(settings.setShortcut(Shortcut(keyCode: 40, modifiers: [], keyName: "K"), for: .hints), .needsModifier)
        XCTAssertEqual(
            settings.setShortcut(Shortcut(keyCode: 40, modifiers: [.shift], keyName: "K"), for: .hints), .needsModifier
        )
        XCTAssertEqual(settings.shortcut(for: .hints).display, "⌃⌥Space")
    }

    func testRefusesShortcutUsedByAnotherFunction() {
        let settings = SigilSettings(defaults: defaults)
        let switcherDefault = settings.shortcut(for: .switcher)
        XCTAssertEqual(settings.setShortcut(switcherDefault, for: .hints), .usedBy(.switcher))
        XCTAssertEqual(settings.shortcut(for: .hints).display, "⌃⌥Space")
    }

    func testSettingAFunctionsOwnShortcutAgainIsFine() {
        let settings = SigilSettings(defaults: defaults)
        XCTAssertEqual(settings.setShortcut(settings.shortcut(for: .hints), for: .hints), .saved)
    }

    func testResetRestoresTheDefault() {
        let settings = SigilSettings(defaults: defaults)
        _ = settings.setShortcut(Shortcut(keyCode: 40, modifiers: [.command], keyName: "K"), for: .switcher)
        XCTAssertEqual(settings.resetShortcut(for: .switcher), .saved)
        XCTAssertEqual(settings.shortcut(for: .switcher).display, "⌃⌥Tab")
    }

    func testResetIsRefusedWhileAnotherFunctionHoldsTheDefault() {
        let settings = SigilSettings(defaults: defaults)
        let hintsDefault = settings.shortcut(for: .hints)
        _ = settings.setShortcut(Shortcut(keyCode: 40, modifiers: [.command], keyName: "K"), for: .hints)
        XCTAssertEqual(settings.setShortcut(hintsDefault, for: .switcher), .saved)
        XCTAssertEqual(settings.resetShortcut(for: .hints), .usedBy(.switcher))
        XCTAssertEqual(settings.shortcut(for: .hints).display, "⌘K")
    }

    func testUnreadableStoredValueFallsBackToTheDefault() {
        defaults.set("garbage", forKey: SigilSettings.shortcutKey(for: .hints))
        XCTAssertEqual(SigilSettings(defaults: defaults).shortcut(for: .hints).display, "⌃⌥Space")
    }

    // MARK: - Recording

    func testRecordingAKeyPressSavesIt() {
        let settings = SigilSettings(defaults: defaults)
        let outcome = ShortcutRecorder.record(stroke(40, [.maskCommand, .maskShift], "K"), for: .workspaces, in: settings)
        XCTAssertEqual(outcome, .saved)
        XCTAssertEqual(settings.shortcut(for: .workspaces).display, "⇧⌘K")
    }

    func testPlainEscapeCancelsRecording() {
        let settings = SigilSettings(defaults: defaults)
        XCTAssertEqual(ShortcutRecorder.record(stroke(53, []), for: .hints, in: settings), .cancelled)
        XCTAssertEqual(settings.shortcut(for: .hints).display, "⌃⌥Space")
    }

    func testEscapeWithAModifierIsAShortcutLikeAnyOther() {
        let settings = SigilSettings(defaults: defaults)
        XCTAssertEqual(ShortcutRecorder.record(stroke(53, [.maskControl]), for: .hints, in: settings), .saved)
        XCTAssertEqual(settings.shortcut(for: .hints).display, "⌃Esc")
    }

    func testRefusalsSayWhy() {
        let settings = SigilSettings(defaults: defaults)
        XCTAssertEqual(
            ShortcutRecorder.record(stroke(40, [], "K"), for: .hints, in: settings),
            .refused("K alone can't be a shortcut. Hold Control, Option or Command with it.")
        )
        XCTAssertEqual(
            ShortcutRecorder.record(stroke(48, [.maskControl, .maskAlternate], "\t"), for: .hints, in: settings),
            .refused("⌃⌥Tab is already used by Window switcher.")
        )
    }

    // MARK: - Held keys

    func testAHeldShortcutIsRecognisedSoItCanBeSwallowed() {
        let settings = SigilSettings(defaults: defaults)
        let held = KeyStroke(keyCode: 49, flags: [.maskControl, .maskAlternate], characters: " ", isRepeat: true)
        XCTAssertTrue(settings.isHeldShortcut(held))
    }

    func testAFirstPressOrAHeldOrdinaryKeyIsNotAHeldShortcut() {
        let settings = SigilSettings(defaults: defaults)
        XCTAssertFalse(settings.isHeldShortcut(stroke(49, [.maskControl, .maskAlternate])))
        XCTAssertFalse(settings.isHeldShortcut(KeyStroke(keyCode: 0, flags: [], characters: "A", isRepeat: true)))
    }

    // MARK: - Stored values

    func testResetIsWrittenThrough() {
        let settings = SigilSettings(defaults: defaults)
        _ = settings.setShortcut(Shortcut(keyCode: 40, modifiers: [.command], keyName: "K"), for: .switcher)
        _ = settings.resetShortcut(for: .switcher)
        XCTAssertEqual(SigilSettings(defaults: defaults).shortcut(for: .switcher).display, "⌃⌥Tab")
    }

    func testStoredShortcutWithoutARequiredModifierIsIgnored() throws {
        let plain = Shortcut(keyCode: 40, modifiers: [.shift], keyName: "K")
        defaults.set(try JSONEncoder().encode(plain), forKey: SigilSettings.shortcutKey(for: .hints))
        XCTAssertEqual(SigilSettings(defaults: defaults).shortcut(for: .hints).display, "⌃⌥Space")
    }

    // MARK: - Modifiers going down (pre-capture trigger)

    func testTwoModifierShortcutNeedsBothHeld() {
        let shortcut = Shortcut(keyCode: 48, modifiers: [.control, .option], keyName: "Tab")
        XCTAssertFalse(shortcut.modifiersMostlyHeld([.control]), "one of two is half, not more than half")
        XCTAssertTrue(shortcut.modifiersMostlyHeld([.control, .option]))
    }

    func testThreeModifierShortcutNeedsTwoHeld() {
        let shortcut = Shortcut(keyCode: 48, modifiers: [.control, .option, .shift], keyName: "Tab")
        XCTAssertFalse(shortcut.modifiersMostlyHeld([.control]))
        XCTAssertTrue(shortcut.modifiersMostlyHeld([.control, .shift]))
        XCTAssertTrue(shortcut.modifiersMostlyHeld([.control, .option, .shift]))
    }

    func testOneModifierShortcutIsMostlyHeldByItsModifier() {
        let shortcut = Shortcut(keyCode: 48, modifiers: [.control], keyName: "Tab")
        XCTAssertTrue(shortcut.modifiersMostlyHeld([.control]))
        XCTAssertFalse(shortcut.modifiersMostlyHeld([]))
    }

    func testAModifierTheShortcutDoesNotUseRulesItOut() {
        let shortcut = Shortcut(keyCode: 48, modifiers: [.control, .option], keyName: "Tab")
        XCTAssertFalse(shortcut.modifiersMostlyHeld([.control, .option, .command]))
        XCTAssertFalse(shortcut.modifiersMostlyHeld([.command, .shift]))
    }

    func testPreparesOnceWhenTheThresholdIsCrossed() {
        let shortcut = Shortcut(keyCode: 48, modifiers: [.control, .option, .shift], keyName: "Tab")
        XCTAssertFalse(shortcut.shouldPrepare(previous: [], current: [.control]))
        XCTAssertTrue(shortcut.shouldPrepare(previous: [.control], current: [.control, .option]))
        XCTAssertFalse(shortcut.shouldPrepare(previous: [.control, .option], current: [.control, .option, .shift]),
                       "already past the threshold: no second capture")
        XCTAssertFalse(shortcut.shouldPrepare(previous: [.control, .option], current: [.control]))
    }
}
