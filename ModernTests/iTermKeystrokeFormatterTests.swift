//
//  iTermKeystrokeFormatterTests.swift
//  ModernTests
//
//  Characterization tests for iTermKeystrokeFormatter, which turns a
//  keystroke (a character, modifier flags and an optional virtual key code)
//  into the text the settings and the workgroup toolbar show for it, such as
//  “^⇧A”, “num-5” or “Page Down”.
//
//  The formatter has two entry points. stringForKeystroke: first asks the
//  current keyboard layout what the key code types and falls back to the
//  keystroke's character when there is no key code or the layout gives a
//  control character. stringForKeystrokeIgnoringKeycode: always uses the
//  character. What a layout types for a printable key differs from layout
//  to layout, so the tests that give a key code check only facts that hold
//  for every layout: that the layout's answer replaces the character, that
//  the modifiers do not change it, and that keys every layout maps to a
//  control character (Return, Tab, Space, Escape, the delete keys and the
//  arrows) fall back to the character.
//
//  Every expected string is compared as UTF-16 code units, so that a
//  combining mark or a precomposed letter is pinned exactly rather than up to
//  canonical equivalence.
//

import XCTest
import Carbon.HIToolbox
@testable import iTerm2SharedARC

final class iTermKeystrokeFormatterTests: XCTestCase {
    // A key code that types a printable character on every keyboard layout
    // (the key labelled 1 on an ANSI keyboard; it types “1” on US layouts and
    // “&” on French ones).
    private let printableKeyCode = Int32(kVK_ANSI_1)

    // Makes a keystroke with exactly the given modifier flags. The
    // initializer drops some flags (such as Function) and adds the numeric
    // keypad flag to arrows, so the flags are set again after it returns.
    private func keystroke(_ character: UInt32,
                           _ flags: NSEvent.ModifierFlags = [],
                           keyCode: Int32? = nil) -> iTermKeystroke {
        let result = iTermKeystroke(virtualKeyCode: keyCode ?? 0,
                                    hasKeyCode: keyCode != nil,
                                    modifierFlags: flags,
                                    character: character,
                                    modifiedCharacter: character)
        result.modifierFlags = flags
        return result
    }

    // The key code tests need the current input source to be a keyboard
    // layout. An input method such as a Japanese or Chinese one has no
    // Unicode key layout data, and the formatter then always uses the
    // character.
    private func requireKeyboardLayout() throws {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) != nil else {
            throw XCTSkip("The current input source has no Unicode key layout data")
        }
    }

    private func assertSame(_ actual: String,
                            _ expected: String,
                            _ message: String,
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        XCTAssertEqual(Array(actual.utf16), Array(expected.utf16),
                       "\(message): got “\(actual)”, expected “\(expected)”",
                       file: file, line: line)
    }

    // Checks a keystroke with no key code through stringForKeystroke:, and
    // the same character and flags through stringForKeystrokeIgnoringKeycode:
    // with a key code that the latter must not consult.
    private func assertFormats(_ character: UInt32,
                               _ flags: NSEvent.ModifierFlags = [],
                               _ expected: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        let hex = String(character, radix: 16)
        assertSame(iTermKeystrokeFormatter.string(for: keystroke(character, flags)),
                   expected,
                   "stringForKeystroke: 0x\(hex) flags 0x\(String(flags.rawValue, radix: 16))",
                   file: file, line: line)
        assertSame(iTermKeystrokeFormatter.string(forKeystrokeIgnoringKeycode: keystroke(character, flags, keyCode: printableKeyCode)),
                   expected,
                   "stringForKeystrokeIgnoringKeycode: 0x\(hex) flags 0x\(String(flags.rawValue, radix: 16))",
                   file: file, line: line)
    }

    private func fk(_ key: Int) -> UInt32 {
        return UInt32(key)
    }

    // MARK: - Printable characters

    func testPrintableASCIIFormatsAsItself() {
        // Every printable ASCII character appears unchanged. The digits and
        // the keypad symbols reach that result through cases of their own.
        for character in UInt32(0x21)...UInt32(0x7e) {
            let expected = String(UnicodeScalar(UInt8(character)))
            assertFormats(character, [], expected)
        }
    }

    func testNonASCIICharactersFormatAsThemselves() {
        assertFormats(0xe9, [], "\u{e9}")      // é, precomposed
        assertFormats(0xdf, [], "\u{df}")      // ß
        assertFormats(0xa0, [], "\u{a0}")      // no-break space
        assertFormats(0x80, [], "\u{80}")      // a C1 control, above space
        assertFormats(0x65e5, [], "\u{65e5}")  // 日
        assertFormats(0xe7ff, [], "\u{e7ff}")  // the last code before the function key range
        assertFormats(0xfffe, [], "\u{fffe}")  // the last code that formats as itself
    }

    func testCombiningCharactersFormatAsTheBareMark() {
        // A combining mark is not composed with anything: the result is the
        // single code unit.
        assertFormats(0x301, [], "\u{301}")
        assertFormats(0x308, [.shift], "⇧\u{308}")
        // Variation selectors sit just above the excluded range.
        assertFormats(0xfe00, [], "\u{fe00}")
        assertFormats(0xfe0f, [], "\u{fe0f}")
    }

    // MARK: - Modifiers

    func testEachModifierAlone() {
        assertFormats(0x61, [.control], "^a")
        assertFormats(0x61, [.option], "⌥a")
        assertFormats(0x61, [.shift], "⇧a")
        assertFormats(0x61, [.command], "⌘a")
        assertFormats(0x61, [.function], "fna")
        assertFormats(0x61, [.numericPad], "num-a")
        // Caps Lock and Help do not appear.
        assertFormats(0x61, [.capsLock], "a")
        assertFormats(0x61, [.help], "a")
    }

    func testModifierCombinationsAppearInAFixedOrder() {
        assertFormats(0x61, [.command, .shift], "⇧⌘a")
        assertFormats(0x61, [.command, .control], "^⌘a")
        assertFormats(0x61, [.option, .control], "^⌥a")
        assertFormats(0x61, [.function, .command, .option], "⌥⌘fna")
        assertFormats(0x61, [.control, .option, .shift, .command, .function], "^⌥⇧⌘fna")
        assertFormats(0x61, [.control, .option, .shift, .command, .function, .numericPad], "^⌥⇧⌘fnnum-a")
        assertFormats(0x61, [.control, .shift, .numericPad, .capsLock], "^⇧num-a")

        // Every subset of the five shown modifiers, in the order control,
        // option, shift, command, function.
        let ordered: [(NSEvent.ModifierFlags, String)] = [(.control, "^"),
                                                          (.option, "⌥"),
                                                          (.shift, "⇧"),
                                                          (.command, "⌘"),
                                                          (.function, "fn")]
        for mask in 0..<32 {
            var flags: NSEvent.ModifierFlags = []
            var prefix = ""
            for (i, pair) in ordered.enumerated() where mask & (1 << i) != 0 {
                flags.insert(pair.0)
                prefix += pair.1
            }
            assertFormats(0x5a, flags, prefix + "Z")
        }
    }

    // MARK: - Function keys and named keys

    func testFunctionKeys() {
        for n in 1...20 {
            assertFormats(fk(NSF1FunctionKey + n - 1), [], "F\(n)")
        }
        assertFormats(fk(NSF5FunctionKey), [.command, .shift], "⇧⌘F5")
        // F21 and later have no name.
        assertFormats(fk(NSF21FunctionKey), [], "Hex Code 0xf718")
        assertFormats(fk(NSF35FunctionKey), [], "Hex Code 0xf726")
    }

    func testArrows() {
        assertFormats(fk(NSUpArrowFunctionKey), [], "↑")
        assertFormats(fk(NSDownArrowFunctionKey), [], "↓")
        assertFormats(fk(NSLeftArrowFunctionKey), [], "←")
        assertFormats(fk(NSRightArrowFunctionKey), [], "→")
        assertFormats(fk(NSLeftArrowFunctionKey), [.control, .shift], "^⇧←")
    }

    func testArrowsNeverGetTheNumericKeypadPrefix() {
        // Arrow keys carry the numeric keypad flag, but it is not shown.
        assertFormats(fk(NSUpArrowFunctionKey), [.numericPad], "↑")
        assertFormats(fk(NSDownArrowFunctionKey), [.numericPad], "↓")
        assertFormats(fk(NSLeftArrowFunctionKey), [.numericPad], "←")
        assertFormats(fk(NSRightArrowFunctionKey), [.numericPad, .option], "⌥→")
        // The initializer adds the flag itself; the result is the same.
        let made = iTermKeystroke(virtualKeyCode: 0,
                                  hasKeyCode: false,
                                  modifierFlags: [],
                                  character: fk(NSUpArrowFunctionKey),
                                  modifiedCharacter: fk(NSUpArrowFunctionKey))
        XCTAssertTrue(made.modifierFlags.contains(.numericPad))
        assertSame(iTermKeystrokeFormatter.string(for: made), "↑", "arrow from the initializer")
    }

    func testNamedNavigationAndEditingKeys() {
        assertFormats(fk(NSDeleteFunctionKey), [], "Del→")
        assertFormats(0x7f, [], "←Delete")
        assertFormats(fk(NSEndFunctionKey), [], "End")
        assertFormats(fk(NSHomeFunctionKey), [], "Home")
        assertFormats(fk(NSHelpFunctionKey), [], "Help")
        assertFormats(fk(NSPageUpFunctionKey), [], "Page Up")
        assertFormats(fk(NSPageDownFunctionKey), [], "Page Down")
        assertFormats(fk(NSInsertFunctionKey), [], "Insert")
        assertFormats(fk(NSInsertCharFunctionKey), [], "Insert")
        assertFormats(fk(NSClearLineFunctionKey), [], "Numlock")
        assertFormats(0x7f, [.option], "⌥←Delete")
        assertFormats(fk(NSPageDownFunctionKey), [.shift], "⇧Page Down")
        // Other function key codes have no name.
        assertFormats(fk(NSBeginFunctionKey), [], "Hex Code 0xf72a")
        assertFormats(fk(NSPrintScreenFunctionKey), [], "Hex Code 0xf72e")
    }

    func testSpaceReturnEscapeAndTabs() {
        assertFormats(0x20, [], "Space")
        assertFormats(0x0d, [], "Return ↩")
        assertFormats(0x1b, [], "Esc ⎋")
        assertFormats(0x09, [], "Tab ↦")
        assertFormats(0x19, [], "Tab ↤")
        assertFormats(0x20, [.control], "^Space")
        assertFormats(0x0d, [.command, .shift], "⇧⌘Return ↩")
    }

    func testSectionAndPlusMinusSigns() {
        assertFormats(0xa7, [], "§")
        assertFormats(0xb1, [], "±")
        assertFormats(0xb1, [.shift], "⇧±")
    }

    // MARK: - Numeric keypad

    func testNumericKeypadKeys() {
        for digit in 0...9 {
            assertFormats(UInt32(0x30 + digit), [.numericPad], "num-\(digit)")
            assertFormats(UInt32(0x30 + digit), [], "\(digit)")
        }
        assertFormats(0x3d, [.numericPad], "num-=")
        assertFormats(0x2f, [.numericPad], "num-/")
        assertFormats(0x2a, [.numericPad], "num-*")
        assertFormats(0x2d, [.numericPad], "num--")
        assertFormats(0x2b, [.numericPad], "num-+")
        assertFormats(0x2e, [.numericPad], "num-.")
        assertFormats(0x03, [.numericPad], "num-↩")
        assertFormats(0x03, [], "↩")
        assertFormats(fk(NSClearLineFunctionKey), [.numericPad], "num-Numlock")
        assertFormats(0x35, [.control, .numericPad], "^num-5")
    }

    // MARK: - Control characters and unnamed codes

    func testControlCharactersFormatAsHexCodes() {
        assertFormats(0x00, [], "Hex Code 0x0")
        assertFormats(0x01, [], "Hex Code 0x1")
        assertFormats(0x08, [], "Hex Code 0x8")
        assertFormats(0x0a, [], "Hex Code 0xa")
        assertFormats(0x1a, [], "Hex Code 0x1a")
        assertFormats(0x1f, [.control], "^Hex Code 0x1f")
    }

    func testFunctionKeyRangeAndCodesAboveTheBasicPlaneFormatAsHexCodes() {
        // Codes from 0xe800 through 0xfdff, and 0xffff, have no printable
        // form here.
        assertFormats(0xe800, [], "Hex Code 0xe800")
        assertFormats(0xf8ff, [], "Hex Code 0xf8ff")
        assertFormats(0xfdff, [], "Hex Code 0xfdff")
        assertFormats(0xffff, [], "Hex Code 0xffff")
    }

    func testCharactersAboveSixteenBits() {
        // stringForKeystroke: keeps only the low 16 bits of the character,
        // so a code above the basic multilingual plane formats as whatever
        // its low 16 bits name.
        func viaKeystroke(_ character: UInt32, _ flags: NSEvent.ModifierFlags = []) -> String {
            return iTermKeystrokeFormatter.string(for: keystroke(character, flags))
        }
        assertSame(viaKeystroke(0x10000), "Hex Code 0x0", "0x10000")
        assertSame(viaKeystroke(0x1f600, [.command]), "⌘Hex Code 0xf600", "0x1f600")
        assertSame(viaKeystroke(0x1000d), "Return ↩", "0x1000d")
        assertSame(viaKeystroke(0x10061), "a", "0x10061")

        // stringForKeystrokeIgnoringKeycode: keeps the whole character.
        func ignoringKeycode(_ character: UInt32, _ flags: NSEvent.ModifierFlags = []) -> String {
            return iTermKeystrokeFormatter.string(forKeystrokeIgnoringKeycode: keystroke(character, flags))
        }
        assertSame(ignoringKeycode(0x10000), "Hex Code 0x10000", "0x10000")
        assertSame(ignoringKeycode(0x1f600, [.command]), "⌘Hex Code 0x1f600", "0x1f600")
        assertSame(ignoringKeycode(0x1000d), "Hex Code 0x1000d", "0x1000d")
    }

    // MARK: - Nil and empty keystrokes

    func testEmptyKeystrokeFormatsAsHexCodeZero() {
        assertFormats(0, [], "Hex Code 0x0")
    }

    func testNilKeystrokeFormatsAsHexCodeZero() {
        // An Objective-C caller that passes nil gets the result for a
        // keystroke whose every field is zero.
        let formatter: AnyObject = iTermKeystrokeFormatter.self
        for selector in ["stringForKeystroke:", "stringForKeystrokeIgnoringKeycode:"] {
            let result = formatter.perform(NSSelectorFromString(selector), with: nil)?
                .takeUnretainedValue() as? String
            XCTAssertNotNil(result, selector)
            assertSame(result ?? "", "Hex Code 0x0", selector)
        }
    }

    // MARK: - Virtual key codes

    func testKeyCodeTranslationReplacesTheCharacter() throws {
        try requireKeyboardLayout()
        let withZ = iTermKeystrokeFormatter.string(for: keystroke(0x5a, keyCode: printableKeyCode))
        let withQ = iTermKeystrokeFormatter.string(for: keystroke(0x51, keyCode: printableKeyCode))
        XCTAssertFalse(withZ.isEmpty)
        assertSame(withZ, withQ, "the character does not matter when the layout types something")
        XCTAssertNotEqual(withZ, "Z")

        // A key code of zero is a real key (A on an ANSI keyboard), not a
        // missing one.
        let zeroZ = iTermKeystrokeFormatter.string(for: keystroke(0x5a, keyCode: 0))
        let zeroQ = iTermKeystrokeFormatter.string(for: keystroke(0x51, keyCode: 0))
        assertSame(zeroZ, zeroQ, "key code zero is translated")
        XCTAssertNotEqual(zeroZ, "Z")
    }

    func testKeyCodeTranslationIgnoresModifiers() throws {
        try requireKeyboardLayout()
        // The layout is asked for the key with no modifiers, so Shift adds
        // its symbol but does not change the character.
        let plain = iTermKeystrokeFormatter.string(for: keystroke(0x5a, keyCode: printableKeyCode))
        let shifted = iTermKeystrokeFormatter.string(for: keystroke(0x5a, [.shift, .option], keyCode: printableKeyCode))
        assertSame(shifted, "⌥⇧" + plain, "modifiers on a translated key")
    }

    func testTranslatedKeyCodeGetsTheKeypadPrefixEvenForAnArrowCharacter() throws {
        try requireKeyboardLayout()
        // When the layout's answer is used, the character is never examined,
        // so an arrow character does not suppress the keypad prefix.
        let plain = iTermKeystrokeFormatter.string(for: keystroke(0x5a, keyCode: printableKeyCode))
        let arrow = iTermKeystrokeFormatter.string(for: keystroke(fk(NSLeftArrowFunctionKey),
                                                                  [.numericPad],
                                                                  keyCode: printableKeyCode))
        assertSame(arrow, "num-" + plain, "translated key with an arrow character")
    }

    func testKeyCodeKeepsOnlyItsLowSixteenBits() throws {
        try requireKeyboardLayout()
        let plain = iTermKeystrokeFormatter.string(for: keystroke(0x5a, keyCode: printableKeyCode))
        let high = iTermKeystrokeFormatter.string(for: keystroke(0x5a, keyCode: printableKeyCode + 0x10000))
        assertSame(high, plain, "a key code above 0xffff")
        // Return's key code plus 0x10000 is Return, which falls back to the
        // character.
        let returnKey = iTermKeystrokeFormatter.string(for: keystroke(0x78, keyCode: Int32(kVK_Return) + 0x10000))
        assertSame(returnKey, "x", "Return's key code above 0xffff")
    }

    func testKeyCodesThatTypeControlCharactersFallBackToTheCharacter() {
        func check(_ keyCode: Int, _ character: UInt32, _ flags: NSEvent.ModifierFlags, _ expected: String,
                   line: UInt = #line) {
            assertSame(iTermKeystrokeFormatter.string(for: keystroke(character, flags, keyCode: Int32(keyCode))),
                       expected,
                       "key code 0x\(String(keyCode, radix: 16))",
                       line: line)
        }
        check(kVK_Return, 0x0d, [], "Return ↩")
        check(kVK_Return, 0x78, [], "x")
        check(kVK_Tab, 0x09, [], "Tab ↦")
        check(kVK_Space, 0x20, [.control], "^Space")
        check(kVK_Escape, 0x1b, [], "Esc ⎋")
        check(kVK_Delete, 0x7f, [], "←Delete")
        check(kVK_ForwardDelete, fk(NSDeleteFunctionKey), [], "Del→")
        check(kVK_LeftArrow, fk(NSLeftArrowFunctionKey), [.numericPad], "←")
        check(kVK_UpArrow, fk(NSUpArrowFunctionKey), [.numericPad, .shift], "⇧↑")
    }

    func testIgnoringKeycodeUsesTheCharacter() {
        let ignoring = iTermKeystrokeFormatter.string(forKeystrokeIgnoringKeycode: keystroke(0x5a, [.command], keyCode: printableKeyCode))
        assertSame(ignoring, "⌘Z", "the key code is not consulted")
        let arrow = iTermKeystrokeFormatter.string(forKeystrokeIgnoringKeycode: keystroke(fk(NSLeftArrowFunctionKey),
                                                                                            [.numericPad],
                                                                                            keyCode: printableKeyCode))
        assertSame(arrow, "←", "an arrow character suppresses the keypad prefix")
    }
}
