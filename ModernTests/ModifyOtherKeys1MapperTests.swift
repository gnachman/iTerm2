//
//  ModifyOtherKeys1MapperTests.swift
//  iTerm2 ModernTests
//
//  Ported from iTermModifyOtherKeys1Test.m. Runs synthesized key-down events through
//  iTermModifyOtherKeysMapper1 (xterm modifyOtherKeys=1) with Option configured as Esc+ and
//  checks the exact bytes the terminal would receive for every modifier combination.
//

import Carbon.HIToolbox
import XCTest
@testable import iTerm2SharedARC

final class ModifyOtherKeys1MapperTests: XCTestCase, iTermStandardKeyMapperDelegate, iTermModifyOtherKeysMapperDelegate {
    private var mapper: iTermModifyOtherKeysMapper1!
    private var output: VT100Output!
    // How many times a standard key mapper asked this delegate for its configuration. Only the
    // standard mapper asks, so this tells which inner mapper handled an event.
    private var willMapKeyCount = 0

    private let ctrl: NSEvent.ModifierFlags = .control
    private let opt: NSEvent.ModifierFlags = .option
    private let shift: NSEvent.ModifierFlags = .shift
    private let fn: NSEvent.ModifierFlags = .function

    // Unicode private-use characters AppKit puts in `characters` for special keys.
    private let upArrow = "\u{f700}"
    private let f1 = "\u{f704}"
    private let f2 = "\u{f705}"
    private let forwardDelete = "\u{f728}"
    private let esc = "\u{1b}"
    private let del = "\u{7f}"
    private let tab = "\t"
    private let backtab = "\u{19}"

    override func setUp() {
        super.setUp()
        mapper = iTermModifyOtherKeysMapper1()
        mapper.delegate = self
        output = VT100Output()
        output.termType = "xterm"
    }

    override func tearDown() {
        mapper = nil
        output = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func keyEvent(_ characters: String,
                          ignoringModifiers: String,
                          modifiers: NSEvent.ModifierFlags,
                          keyCode: Int) -> NSEvent? {
        return NSEvent.keyEvent(with: .keyDown,
                                location: .zero,
                                modifierFlags: modifiers,
                                timestamp: 0,
                                windowNumber: 0,
                                context: nil,
                                characters: characters,
                                charactersIgnoringModifiers: ignoringModifiers,
                                isARepeat: false,
                                keyCode: UInt16(keyCode))
    }

    /// What the mapper would send for the event: the pre-Cocoa string if it handles the key
    /// there, otherwise the post-Cocoa data decoded as UTF-8.
    private func mapped(_ event: NSEvent) -> String? {
        if let string = mapper.keyMapperString(forPreCocoaEvent: event) {
            return string
        }
        if let data = mapper.keyMapperData(forPostCocoaEvent: event) {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }

    private func verify(_ characters: String,
                        ignoringModifiers: String? = nil,
                        modifiers: NSEvent.ModifierFlags,
                        keyCode: Int,
                        expected: String,
                        file: StaticString = #filePath,
                        line: UInt = #line) {
        guard let event = keyEvent(characters,
                                   ignoringModifiers: ignoringModifiers ?? characters,
                                   modifiers: modifiers,
                                   keyCode: keyCode) else {
            XCTFail("Could not synthesize key event", file: file, line: line)
            return
        }
        guard let actual = mapped(event) else {
            XCTFail("Mapper produced nothing; expected \(debugDescription(of: expected))",
                    file: file, line: line)
            return
        }
        XCTAssertEqual(actual, expected,
                       "got \(debugDescription(of: actual)), expected \(debugDescription(of: expected))",
                       file: file, line: line)
    }

    private func debugDescription(of string: String) -> String {
        return string.unicodeScalars.map { scalar in
            if scalar.value < 0x20 || scalar.value == 0x7f {
                return String(format: "\\x%02x", scalar.value)
            }
            return String(scalar)
        }.joined()
    }

    private func csi(_ suffix: String) -> String {
        return "\u{1b}[" + suffix
    }

    private func escPlus(_ suffix: String) -> String {
        return "\u{1b}" + suffix
    }

    /// The control character for a key, e.g. ctrlChar("[") is ESC and ctrlChar("?") is DEL.
    private func ctrlChar(_ c: Unicode.Scalar) -> String {
        if c == "?" {
            return "\u{7f}"
        }
        guard c.value >= 0x40, let scalar = Unicode.Scalar(c.value - 0x40) else {
            XCTFail("No control character for \(c)")
            return ""
        }
        return String(scalar)
    }

    // MARK: - iTermStandardKeyMapperDelegate

    func standardKeyMapperWillMapKey(_ standardKeyMapper: iTermStandardKeyMapper) {
        willMapKeyCount += 1
        let configuration = iTermStandardKeyMapperConfiguration()
        configuration.outputFactory = output
        configuration.encoding = String.Encoding.utf8.rawValue
        configuration.leftOptionKey = .OPT_ESC
        configuration.rightOptionKey = .OPT_ESC
        configuration.screenlike = false
        standardKeyMapper.configuration = configuration
    }

    // MARK: - iTermModifyOtherKeysMapperDelegate

    func modifiyOtherKeysDelegateEncoding(_ sender: iTermModifyOtherKeysMapper) -> UInt {
        return String.Encoding.utf8.rawValue
    }

    func modifyOtherKeys(_ sender: iTermModifyOtherKeysMapper,
                         getOptionKeyBehaviorLeft left: UnsafeMutablePointer<iTermOptionKeyBehavior>,
                         right: UnsafeMutablePointer<iTermOptionKeyBehavior>) {
        left.pointee = .OPT_ESC
        right.pointee = .OPT_ESC
    }

    func modifyOtherKeysOutputFactory(_ sender: iTermModifyOtherKeysMapper) -> VT100Output {
        return output
    }

    func modifyOtherKeysTerminalIsScreenlike(_ sender: iTermModifyOtherKeysMapper) -> Bool {
        return false
    }

    // MARK: - Unmodified

    func testUnmodifiedLetter() {
        verify("a", modifiers: [], keyCode: kVK_ANSI_A, expected: "a")
    }

    func testUnmodifiedNumber() {
        verify("1", modifiers: [], keyCode: kVK_ANSI_1, expected: "1")
    }

    func testUnmodifiedSymbol() {
        verify("[", modifiers: [], keyCode: kVK_ANSI_LeftBracket, expected: "[")
    }

    func testUnmodifiedArrow() {
        verify(upArrow, modifiers: fn, keyCode: kVK_UpArrow, expected: csi("A"))
    }

    func testUnmodifiedFunctionKey() {
        verify(f1, modifiers: fn, keyCode: kVK_F1, expected: escPlus("OP"))
    }

    func testUnmodifiedDelete() {
        verify(forwardDelete, modifiers: fn, keyCode: kVK_ForwardDelete, expected: csi("3~"))
    }

    func testUnmodifiedTab() {
        verify(tab, modifiers: [], keyCode: kVK_Tab, expected: tab)
    }

    func testUnmodifiedEsc() {
        verify(esc, modifiers: [], keyCode: kVK_Escape, expected: esc)
    }

    func testUnmodifiedBackspace() {
        verify(del, modifiers: [], keyCode: kVK_Delete, expected: del)
    }

    // MARK: - Control

    func testControlLetter() {
        verify("\u{01}", ignoringModifiers: "a", modifiers: ctrl, keyCode: kVK_ANSI_A, expected: "\u{01}")
    }

    // Digits with no control-character equivalent are reported as CSI 27 ; 5 ; code ~.
    func testControlDigitWithoutControlEquivalentUsesCSI27() {
        verify("1", modifiers: ctrl, keyCode: kVK_ANSI_1, expected: csi("27;5;49~"))
        verify("9", modifiers: ctrl, keyCode: kVK_ANSI_9, expected: csi("27;5;57~"))
        verify("0", modifiers: ctrl, keyCode: kVK_ANSI_0, expected: csi("27;5;48~"))
    }

    // Digits 2 through 8 map to the classic control characters ^@ ^[ ^\ ^] ^^ ^_ and DEL.
    func testControlDigitWithControlEquivalentSendsControlCharacter() {
        verify("2", modifiers: ctrl, keyCode: kVK_ANSI_2, expected: ctrlChar("@"))
        verify("3", modifiers: ctrl, keyCode: kVK_ANSI_3, expected: ctrlChar("["))
        verify("4", modifiers: ctrl, keyCode: kVK_ANSI_4, expected: ctrlChar("\\"))
        verify("5", modifiers: ctrl, keyCode: kVK_ANSI_5, expected: ctrlChar("]"))
        verify("6", modifiers: ctrl, keyCode: kVK_ANSI_6, expected: ctrlChar("^"))
        verify("7", modifiers: ctrl, keyCode: kVK_ANSI_7, expected: ctrlChar("_"))
        verify("8", modifiers: ctrl, keyCode: kVK_ANSI_8, expected: ctrlChar("?"))
    }

    func testControlSymbol() {
        verify("\u{1b}", ignoringModifiers: "[", modifiers: ctrl, keyCode: kVK_ANSI_LeftBracket, expected: ctrlChar("["))
        verify("\u{1d}", ignoringModifiers: "]", modifiers: ctrl, keyCode: kVK_ANSI_RightBracket, expected: ctrlChar("]"))
    }

    func testControlArrow() {
        verify(upArrow, modifiers: [fn, ctrl], keyCode: kVK_UpArrow, expected: csi("1;5A"))
    }

    func testControlFunctionKey() {
        verify(f2, modifiers: [fn, ctrl], keyCode: kVK_F2, expected: csi("1;5Q"))
    }

    func testControlDelete() {
        verify(forwardDelete, modifiers: [fn, ctrl], keyCode: kVK_ForwardDelete, expected: csi("3;5~"))
    }

    func testControlTab() {
        verify(tab, modifiers: ctrl, keyCode: kVK_Tab, expected: csi("27;5;9~"))
    }

    func testControlEsc() {
        verify(esc, modifiers: ctrl, keyCode: kVK_Escape, expected: esc)
    }

    func testControlBackspace() {
        verify(del, modifiers: ctrl, keyCode: kVK_Delete, expected: ctrlChar("H"))
    }

    // MARK: - Meta (Option as Esc+)

    func testMetaLetter() {
        verify("a", modifiers: opt, keyCode: kVK_ANSI_A, expected: escPlus("a"))
    }

    func testMetaNumber() {
        verify("1", modifiers: opt, keyCode: kVK_ANSI_1, expected: escPlus("1"))
    }

    func testMetaSymbol() {
        verify("[", modifiers: opt, keyCode: kVK_ANSI_LeftBracket, expected: escPlus("["))
    }

    // Would be 1;3A if Option were Alt rather than Meta.
    func testMetaArrow() {
        verify(upArrow, modifiers: [opt, fn], keyCode: kVK_UpArrow, expected: csi("1;9A"))
    }

    // Would be 1;3P if Option were Alt rather than Meta.
    func testMetaFunctionKey() {
        verify(f1, modifiers: [opt, fn], keyCode: kVK_F1, expected: csi("1;9P"))
    }

    func testMetaDelete() {
        verify(forwardDelete, modifiers: [opt, fn], keyCode: kVK_ForwardDelete, expected: csi("3;9~"))
    }

    func testMetaTab() {
        verify(tab, modifiers: opt, keyCode: kVK_Tab, expected: escPlus(tab))
    }

    func testMetaEsc() {
        verify(esc, modifiers: opt, keyCode: kVK_Escape, expected: escPlus(esc))
    }

    func testMetaBackspace() {
        verify(del, modifiers: opt, keyCode: kVK_Delete, expected: escPlus(del))
    }

    // MARK: - Shift

    func testShiftLetter() {
        verify("A", modifiers: shift, keyCode: kVK_ANSI_A, expected: "A")
    }

    func testShiftNumberSendsShiftedSymbol() {
        let shifted: [(String, Int)] = [("!", kVK_ANSI_1), ("@", kVK_ANSI_2), ("#", kVK_ANSI_3),
                                        ("$", kVK_ANSI_4), ("%", kVK_ANSI_5), ("^", kVK_ANSI_6),
                                        ("&", kVK_ANSI_7), ("*", kVK_ANSI_8), ("(", kVK_ANSI_9),
                                        (")", kVK_ANSI_0)]
        for (symbol, keyCode) in shifted {
            verify(symbol, modifiers: shift, keyCode: keyCode, expected: symbol)
        }
    }

    func testShiftSymbol() {
        verify("{", modifiers: shift, keyCode: kVK_ANSI_LeftBracket, expected: "{")
        verify("}", modifiers: shift, keyCode: kVK_ANSI_RightBracket, expected: "}")
    }

    func testShiftArrow() {
        verify(upArrow, modifiers: [fn, shift], keyCode: kVK_UpArrow, expected: csi("1;2A"))
    }

    func testShiftFunctionKey() {
        verify(f1, modifiers: [fn, shift], keyCode: kVK_F1, expected: csi("1;2P"))
    }

    func testShiftDelete() {
        verify(forwardDelete, modifiers: [fn, shift], keyCode: kVK_ForwardDelete, expected: csi("3;2~"))
    }

    func testShiftTab() {
        verify(backtab, modifiers: shift, keyCode: kVK_Tab, expected: csi("Z"))
    }

    func testShiftEsc() {
        verify(esc, modifiers: shift, keyCode: kVK_Escape, expected: esc)
    }

    func testShiftBackspace() {
        verify(del, modifiers: shift, keyCode: kVK_Delete, expected: del)
    }

    // MARK: - Control-Shift

    func testControlShiftLetter() {
        verify("\u{01}", ignoringModifiers: "A", modifiers: [ctrl, shift], keyCode: kVK_ANSI_A, expected: "\u{01}")
    }

    func testControlShiftDigitWithoutControlEquivalentUsesCSI27() {
        verify("1", ignoringModifiers: "!", modifiers: [ctrl, shift], keyCode: kVK_ANSI_1, expected: csi("27;6;33~"))
        verify("3", ignoringModifiers: "#", modifiers: [ctrl, shift], keyCode: kVK_ANSI_3, expected: csi("27;6;35~"))
        verify("4", ignoringModifiers: "$", modifiers: [ctrl, shift], keyCode: kVK_ANSI_4, expected: csi("27;6;36~"))
        verify("5", ignoringModifiers: "%", modifiers: [ctrl, shift], keyCode: kVK_ANSI_5, expected: csi("27;6;37~"))
        verify("7", ignoringModifiers: "&", modifiers: [ctrl, shift], keyCode: kVK_ANSI_7, expected: csi("27;6;38~"))
        verify("8", ignoringModifiers: "*", modifiers: [ctrl, shift], keyCode: kVK_ANSI_8, expected: csi("27;6;42~"))
        verify("9", ignoringModifiers: "(", modifiers: [ctrl, shift], keyCode: kVK_ANSI_9, expected: csi("27;6;40~"))
        verify("0", ignoringModifiers: ")", modifiers: [ctrl, shift], keyCode: kVK_ANSI_0, expected: csi("27;6;41~"))
    }

    // Control-@ and Control-^ have control-character equivalents even with shift held.
    func testControlShiftDigitWithControlEquivalentSendsControlCharacter() {
        verify("2", ignoringModifiers: "@", modifiers: [ctrl, shift], keyCode: kVK_ANSI_2, expected: ctrlChar("@"))
        verify("6", ignoringModifiers: "^", modifiers: [ctrl, shift], keyCode: kVK_ANSI_6, expected: ctrlChar("^"))
    }

    // On layouts where the digits are the shifted characters of the number row, control-shift
    // with a number key gives an event whose character ignoring modifiers is the digit itself.
    // Control-shift-2 and control-shift-6 are control-@ and control-^, so the standard mapper
    // handles them; the modifyOtherKeys mapper reports the other digits.
    func testControlShiftWithDigitAsUnmodifiedCharacter() throws {
        let two = try event(.keyDown, "2", modifiers: [ctrl, shift], keyCode: kVK_ANSI_2)
        XCTAssertEqual(standardConfigurationLoads(for: two), 1)
        let six = try event(.keyDown, "6", modifiers: [ctrl, shift], keyCode: kVK_ANSI_6)
        XCTAssertEqual(standardConfigurationLoads(for: six), 1)
        let one = try event(.keyDown, "1", modifiers: [ctrl, shift], keyCode: kVK_ANSI_1)
        XCTAssertEqual(standardConfigurationLoads(for: one), 0)
        verify("1", modifiers: [ctrl, shift], keyCode: kVK_ANSI_1, expected: csi("27;6;49~"))
        let nine = try event(.keyDown, "9", modifiers: [ctrl, shift], keyCode: kVK_ANSI_9)
        XCTAssertEqual(standardConfigurationLoads(for: nine), 0)
        verify("9", modifiers: [ctrl, shift], keyCode: kVK_ANSI_9, expected: csi("27;6;57~"))
    }

    func testControlShiftSymbol() {
        verify("\u{1b}", ignoringModifiers: "{", modifiers: [ctrl, shift], keyCode: kVK_ANSI_LeftBracket, expected: ctrlChar("["))
        verify("\u{1d}", ignoringModifiers: "}", modifiers: [ctrl, shift], keyCode: kVK_ANSI_RightBracket, expected: ctrlChar("]"))
    }

    func testControlShiftArrow() {
        verify(upArrow, modifiers: [fn, ctrl, shift], keyCode: kVK_UpArrow, expected: csi("1;6A"))
    }

    func testControlShiftFunctionKey() {
        verify(f1, modifiers: [fn, ctrl, shift], keyCode: kVK_F1, expected: csi("1;6P"))
    }

    func testControlShiftDelete() {
        verify(forwardDelete, modifiers: [fn, ctrl, shift], keyCode: kVK_ForwardDelete, expected: csi("3;6~"))
    }

    func testControlShiftTab() {
        verify(backtab, modifiers: [ctrl, shift], keyCode: kVK_Tab, expected: csi("Z"))
    }

    func testControlShiftEsc() {
        verify(esc, modifiers: [ctrl, shift], keyCode: kVK_Escape, expected: esc)
    }

    func testControlShiftBackspace() {
        verify(del, modifiers: [ctrl, shift], keyCode: kVK_Delete, expected: ctrlChar("H"))
    }

    // MARK: - Control-Meta

    func testControlMetaLetter() {
        verify("\u{01}", ignoringModifiers: "a", modifiers: [ctrl, opt], keyCode: kVK_ANSI_A, expected: escPlus("\u{01}"))
    }

    // In xterm, control+number and control+meta+number do the same thing. This is a deliberate
    // departure. The modifier parameter is 7 because that is how iTermModifyOtherKeysMapper has
    // always worked; see csiModifiersForEventModifiers.
    func testControlMetaDigitWithoutControlEquivalentUsesCSI27() {
        verify("1", modifiers: [ctrl, opt], keyCode: kVK_ANSI_1, expected: csi("27;7;49~"))
        verify("9", modifiers: [ctrl, opt], keyCode: kVK_ANSI_9, expected: csi("27;7;57~"))
        verify("0", modifiers: [ctrl, opt], keyCode: kVK_ANSI_0, expected: csi("27;7;48~"))
    }

    func testControlMetaDigitWithControlEquivalentSendsEscPlusControlCharacter() {
        verify("2", modifiers: [ctrl, opt], keyCode: kVK_ANSI_2, expected: escPlus(ctrlChar("@")))
        verify("3", modifiers: [ctrl, opt], keyCode: kVK_ANSI_3, expected: escPlus(ctrlChar("[")))
        verify("4", modifiers: [ctrl, opt], keyCode: kVK_ANSI_4, expected: escPlus(ctrlChar("\\")))
        verify("5", modifiers: [ctrl, opt], keyCode: kVK_ANSI_5, expected: escPlus(ctrlChar("]")))
        verify("6", modifiers: [ctrl, opt], keyCode: kVK_ANSI_6, expected: escPlus(ctrlChar("^")))
        verify("7", modifiers: [ctrl, opt], keyCode: kVK_ANSI_7, expected: escPlus(ctrlChar("_")))
        verify("8", modifiers: [ctrl, opt], keyCode: kVK_ANSI_8, expected: escPlus(ctrlChar("?")))
    }

    func testControlMetaSymbol() {
        verify("\u{1b}", ignoringModifiers: "[", modifiers: [ctrl, opt], keyCode: kVK_ANSI_LeftBracket, expected: escPlus(ctrlChar("[")))
        verify("\u{1d}", ignoringModifiers: "]", modifiers: [ctrl, opt], keyCode: kVK_ANSI_RightBracket, expected: escPlus(ctrlChar("]")))
    }

    func testControlMetaArrow() {
        verify(upArrow, modifiers: [fn, ctrl, opt], keyCode: kVK_UpArrow, expected: csi("1;13A"))
    }

    func testControlMetaFunctionKey() {
        verify(f2, modifiers: [fn, ctrl, opt], keyCode: kVK_F2, expected: csi("1;13Q"))
    }

    func testControlMetaDelete() {
        verify(forwardDelete, modifiers: [fn, ctrl, opt], keyCode: kVK_ForwardDelete, expected: csi("3;13~"))
    }

    func testControlMetaTab() {
        verify(tab, modifiers: [ctrl, opt], keyCode: kVK_Tab, expected: escPlus(tab))
    }

    func testControlMetaEsc() {
        verify(esc, modifiers: [ctrl, opt], keyCode: kVK_Escape, expected: csi("27;7;27~"))
    }

    func testControlMetaBackspace() {
        verify(del, modifiers: [ctrl, opt], keyCode: kVK_Delete, expected: csi("3;7~"))
    }

    // MARK: - Control-Meta-Shift

    func testControlMetaShiftLetter() {
        verify("\u{01}", ignoringModifiers: "a", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_A, expected: escPlus("\u{01}"))
    }

    func testControlMetaShiftDigitWithoutControlEquivalentUsesCSI27() {
        verify("1", ignoringModifiers: "!", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_1, expected: csi("27;8;33~"))
        verify("3", ignoringModifiers: "#", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_3, expected: csi("27;8;35~"))
        verify("4", ignoringModifiers: "$", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_4, expected: csi("27;8;36~"))
        verify("5", ignoringModifiers: "%", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_5, expected: csi("27;8;37~"))
        verify("7", ignoringModifiers: "&", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_7, expected: csi("27;8;38~"))
        verify("8", ignoringModifiers: "*", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_8, expected: csi("27;8;42~"))
        verify("9", ignoringModifiers: "(", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_9, expected: csi("27;8;40~"))
        verify("0", ignoringModifiers: ")", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_0, expected: csi("27;8;41~"))
    }

    func testControlMetaShiftDigitWithControlEquivalentSendsEscPlusControlCharacter() {
        verify("2", ignoringModifiers: "@", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_2, expected: escPlus(ctrlChar("@")))
        verify("6", ignoringModifiers: "^", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_6, expected: escPlus(ctrlChar("^")))
    }

    func testControlMetaShiftSymbol() {
        verify("\u{1b}", ignoringModifiers: "[", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_LeftBracket, expected: escPlus(ctrlChar("[")))
        verify("\u{1d}", ignoringModifiers: "]", modifiers: [ctrl, opt, shift], keyCode: kVK_ANSI_RightBracket, expected: escPlus(ctrlChar("]")))
    }

    func testControlMetaShiftArrow() {
        verify(upArrow, modifiers: [fn, ctrl, opt, shift], keyCode: kVK_UpArrow, expected: csi("1;14A"))
    }

    func testControlMetaShiftFunctionKey() {
        verify(f2, modifiers: [fn, ctrl, opt, shift], keyCode: kVK_F2, expected: csi("1;14Q"))
    }

    func testControlMetaShiftDelete() {
        verify(forwardDelete, modifiers: [fn, ctrl, opt, shift], keyCode: kVK_ForwardDelete, expected: csi("3;14~"))
    }

    func testControlMetaShiftTab() {
        verify(backtab, modifiers: [ctrl, opt, shift], keyCode: kVK_Tab, expected: csi("Z"))
    }

    func testControlMetaShiftEsc() {
        verify(esc, modifiers: [ctrl, opt, shift], keyCode: kVK_Escape, expected: csi("27;8;27~"))
    }

    func testControlMetaShiftBackspace() {
        verify(del, modifiers: [ctrl, opt, shift], keyCode: kVK_Delete, expected: escPlus(ctrlChar("H")))
    }

    // MARK: - Meta-Shift

    func testMetaShiftLetter() {
        verify("\u{c5}", ignoringModifiers: "A", modifiers: [opt, shift], keyCode: kVK_ANSI_A, expected: escPlus("A"))
    }

    func testMetaShiftNumber() {
        verify("\u{2044}", ignoringModifiers: "!", modifiers: [opt, shift], keyCode: kVK_ANSI_1, expected: escPlus("!"))
    }

    func testMetaShiftSymbol() {
        verify("\u{201d}", ignoringModifiers: "{", modifiers: [opt, shift], keyCode: kVK_ANSI_LeftBracket, expected: escPlus("{"))
    }

    // Would be 1;4A if Option were Alt rather than Meta.
    func testMetaShiftArrow() {
        verify(upArrow, modifiers: [fn, opt, shift], keyCode: kVK_UpArrow, expected: csi("1;10A"))
    }

    // Would be 1;4P if Option were Alt rather than Meta.
    func testMetaShiftFunctionKey() {
        verify(f1, modifiers: [fn, opt, shift], keyCode: kVK_F1, expected: csi("1;10P"))
    }

    func testMetaShiftDelete() {
        verify(forwardDelete, modifiers: [fn, opt, shift], keyCode: kVK_ForwardDelete, expected: csi("3;10~"))
    }

    func testMetaShiftTab() {
        verify(backtab, modifiers: [opt, shift], keyCode: kVK_Tab, expected: csi("Z"))
    }

    func testMetaShiftEsc() {
        verify(esc, modifiers: [opt, shift], keyCode: kVK_Escape, expected: csi("27;4;27~"))
    }

    func testMetaShiftBackspace() {
        verify(del, modifiers: [opt, shift], keyCode: kVK_Delete, expected: escPlus(del))
    }

    // MARK: - Return and other symbols

    func testReturn() {
        verify("\r", modifiers: [], keyCode: kVK_Return, expected: "\r")
        verify("\r", modifiers: ctrl, keyCode: kVK_Return, expected: csi("27;5;13~"))
        verify("\r", modifiers: shift, keyCode: kVK_Return, expected: csi("27;2;13~"))
        verify("\r", modifiers: [ctrl, shift], keyCode: kVK_Return, expected: csi("27;6;13~"))
        verify("\r", modifiers: opt, keyCode: kVK_Return, expected: escPlus("\r"))
    }

    // Comma, semicolon and equals have no control character, so control reports them as CSI 27.
    func testControlSymbolWithoutControlEquivalentUsesCSI27() {
        verify(",", modifiers: ctrl, keyCode: kVK_ANSI_Comma, expected: csi("27;5;44~"))
        verify(";", modifiers: ctrl, keyCode: kVK_ANSI_Semicolon, expected: csi("27;5;59~"))
        verify("=", modifiers: ctrl, keyCode: kVK_ANSI_Equal, expected: csi("27;5;61~"))
    }

    // Control-shift-underscore is the control character 0x1f, so it goes to the standard mapper.
    func testControlShiftUnderscoreSendsControlCharacter() {
        verify("\u{1f}", ignoringModifiers: "_", modifiers: [ctrl, shift], keyCode: kVK_ANSI_Minus, expected: ctrlChar("_"))
    }

    // MARK: - Which inner mapper handles an event

    private func event(_ type: NSEvent.EventType,
                       _ characters: String,
                       ignoringModifiers: String? = nil,
                       modifiers: NSEvent.ModifierFlags,
                       keyCode: Int) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: type,
                                location: .zero,
                                modifierFlags: modifiers,
                                timestamp: 0,
                                windowNumber: 0,
                                context: nil,
                                characters: characters,
                                charactersIgnoringModifiers: ignoringModifiers ?? characters,
                                isARepeat: false,
                                keyCode: numericCast(keyCode)))
    }

    // Returns how many times keyMapperSetEvent: made the standard mapper load its configuration,
    // which is once when the standard mapper handles the event and never when the
    // modifyOtherKeys mapper does.
    private func standardConfigurationLoads(for event: NSEvent) -> Int {
        willMapKeyCount = 0
        mapper.keyMapperSetEvent(event)
        return willMapKeyCount
    }

    func testKeyMapperSetEventPreparesOnlyTheMapperThatHandlesTheEvent() throws {
        XCTAssertEqual(standardConfigurationLoads(for: try event(.keyDown, "a", modifiers: [], keyCode: kVK_ANSI_A)), 1)
        XCTAssertEqual(standardConfigurationLoads(for: try event(.keyDown, tab, modifiers: ctrl, keyCode: kVK_Tab)), 0)
        XCTAssertEqual(standardConfigurationLoads(for: try event(.keyDown, "1", modifiers: ctrl, keyCode: kVK_ANSI_1)), 0)
    }

    // U+037E GREEK QUESTION MARK is canonically equivalent to a semicolon, so it is classified
    // as a symbol, which control makes the modifyOtherKeys mapper report.
    func testControlGreekQuestionMarkIsReportedAsSymbol() throws {
        let greekQuestionMark = try event(.keyDown, "\u{37e}", modifiers: ctrl, keyCode: kVK_ANSI_Q)
        XCTAssertEqual(standardConfigurationLoads(for: greekQuestionMark), 0)
        verify("\u{37e}", modifiers: ctrl, keyCode: kVK_ANSI_Q, expected: csi("27;5;894~"))
    }

    // A digit on the numeric keypad is never reported by the modifyOtherKeys mapper.
    func testNumericKeypadDigitGoesToStandardMapper() throws {
        let keypadOne = try event(.keyDown, "1", modifiers: [ctrl, .numericPad], keyCode: kVK_ANSI_Keypad1)
        XCTAssertEqual(standardConfigurationLoads(for: keypadOne), 1)
    }

    // A control key whose event has no characters (a dead key) is handled by the standard mapper.
    func testControlKeyWithoutCharactersGoesToStandardMapper() throws {
        let deadKey = try event(.keyDown, "", ignoringModifiers: "", modifiers: ctrl, keyCode: kVK_ANSI_E)
        XCTAssertEqual(standardConfigurationLoads(for: deadKey), 1)
    }

    func testKeyUpGoesToStandardMapper() throws {
        XCTAssertEqual(standardConfigurationLoads(for: try event(.keyUp, tab, modifiers: ctrl, keyCode: kVK_Tab)), 1)
    }

    // MARK: - Other key mapper entry points

    func testKeyMapperWantsKeyUpIsFalse() {
        XCTAssertFalse(mapper.keyMapperWantsKeyUp)
    }

    func testKeyMapperDataForKeyUpIsNil() throws {
        XCTAssertNil(mapper.keyMapperData(forKeyUp: try event(.keyUp, "a", modifiers: [], keyCode: kVK_ANSI_A)))
        XCTAssertNil(mapper.keyMapperData(forKeyUp: try event(.keyUp, tab, modifiers: ctrl, keyCode: kVK_Tab)))
        XCTAssertNil(mapper.keyMapperData(forKeyUp: try event(.keyDown, tab, modifiers: ctrl, keyCode: kVK_Tab)))
    }

    // The device-dependent bit that says the left option key is down.
    private let leftOptionDeviceBit = NSEvent.ModifierFlags(rawValue: 0x20)

    func testKeyMapperShouldBypassPreCocoa() throws {
        // Option as Esc+ makes the standard mapper bypass Cocoa for option-a.
        let optionA = try event(.keyDown, "\u{e5}", ignoringModifiers: "a",
                            modifiers: [opt, leftOptionDeviceBit], keyCode: kVK_ANSI_A)
        // The keyboard handler sets the event first, which loads the standard mapper's
        // configuration.
        mapper.keyMapperSetEvent(optionA)
        XCTAssertTrue(mapper.keyMapperShouldBypassPreCocoa(for: optionA))

        // Control-option-plus typing the control character 0x1d, as a Spanish keyboard does, is
        // reported by the modifyOtherKeys mapper, which does not bypass Cocoa for a control code.
        let spanishControlBracket = try event(.keyDown, "\u{1d}", ignoringModifiers: "+",
                                          modifiers: [ctrl, opt, leftOptionDeviceBit],
                                          keyCode: kVK_ANSI_RightBracket)
        mapper.keyMapperSetEvent(spanishControlBracket)
        XCTAssertFalse(mapper.keyMapperShouldBypassPreCocoa(for: spanishControlBracket))
    }

    func testKeyMapperWantsKeyEquivalent() throws {
        XCTAssertTrue(mapper.keyMapperWantsKeyEquivalent(try event(.keyDown, "a", modifiers: [], keyCode: kVK_ANSI_A)))
        XCTAssertTrue(mapper.keyMapperWantsKeyEquivalent(try event(.keyDown, tab, modifiers: ctrl, keyCode: kVK_Tab)))
        XCTAssertFalse(mapper.keyMapperWantsKeyEquivalent(try event(.keyDown, "a", modifiers: .command, keyCode: kVK_ANSI_A)))
        XCTAssertFalse(mapper.keyMapperWantsKeyEquivalent(try event(.keyDown, tab, modifiers: [ctrl, .command], keyCode: kVK_Tab)))
    }

    func testKeyMapperDictionaryValue() {
        willMapKeyCount = 0
        let dictionary = mapper.keyMapperDictionaryValue() as NSDictionary
        XCTAssertEqual(willMapKeyCount, 1)
        XCTAssertEqual(Set(dictionary.allKeys.compactMap { $0 as? String }), ["standard", "modifyOther"])
        let expectedOutput = (output.configDictionary() ?? [:]) as NSDictionary
        let standard = dictionary["standard"] as? NSDictionary
        XCTAssertEqual(standard, ["output": expectedOutput,
                                  "encoding": String.Encoding.utf8.rawValue,
                                  "leftOptionKey": iTermOptionKeyBehavior.OPT_ESC.rawValue,
                                  "rightOptionKey": iTermOptionKeyBehavior.OPT_ESC.rawValue,
                                  "screenlike": false] as NSDictionary)
        let modifyOther = dictionary["modifyOther"] as? NSDictionary
        XCTAssertEqual(modifyOther, ["encoding": String.Encoding.utf8.rawValue,
                                     "leftOptionKeyBehavior": iTermOptionKeyBehavior.OPT_ESC.rawValue,
                                     "rightOptionKeyBehavior": iTermOptionKeyBehavior.OPT_ESC.rawValue,
                                     "output": expectedOutput,
                                     "screenLike": false] as NSDictionary)
    }

    func testBuckyBitsAreNotHandled() throws {
        let controlA = try event(.keyDown, "\u{01}", ignoringModifiers: "a", modifiers: ctrl, keyCode: kVK_ANSI_A)
        XCTAssertFalse(mapper.shouldHandleBuckyBits())
        XCTAssertNil(mapper.handleKeyDown(withBuckyBits: controlA))
        XCTAssertNil(mapper.handleKeyUp(withBuckyBits: try event(.keyUp, "\u{01}", ignoringModifiers: "a", modifiers: ctrl, keyCode: kVK_ANSI_A)))
        let flagsChanged = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: ctrl,
                                            timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                            charactersIgnoringModifiers: "", isARepeat: false,
                                            keyCode: numericCast(kVK_Control))
        if let flagsChanged {
            XCTAssertNil(mapper.handleFlagsChanged(withBuckyBits: flagsChanged))
        }
        XCTAssertNil(mapper.handleFlagsChanged(withBuckyBits: controlA))
    }

    func testWouldReportControlReturn() {
        XCTAssertTrue(mapper.wouldReportControlReturn())
    }

    func testTransformedTextToInsertIsUnchanged() {
        XCTAssertEqual(mapper.transformedText(toInsert: "abc"), "abc")
        XCTAssertEqual(mapper.transformedText(toInsert: "e\u{301}\u{1b}"), "e\u{301}\u{1b}")
        XCTAssertEqual(mapper.transformedText(toInsert: ""), "")
    }

    // MARK: - tmux key names

    func testTmuxControlModeKeyNameForModifiedKeys() throws {
        XCTAssertEqual(mapper.tmuxControlModeKeyName(for: try event(.keyDown, tab, modifiers: ctrl, keyCode: kVK_Tab)), "C-Tab")
        XCTAssertEqual(mapper.tmuxControlModeKeyName(for: try event(.keyDown, "1", modifiers: ctrl, keyCode: kVK_ANSI_1)), "C-1")
        XCTAssertEqual(mapper.tmuxControlModeKeyName(for: try event(.keyDown, "\r", modifiers: shift, keyCode: kVK_Return)), "S-Enter")
    }

    // Keys the standard mapper handles keep the byte path, even when the modifyOtherKeys mapper
    // could have named them.
    func testTmuxControlModeKeyNameIsNilForKeysTheStandardMapperHandles() throws {
        XCTAssertNil(mapper.tmuxControlModeKeyName(for: try event(.keyDown, "a", modifiers: [], keyCode: kVK_ANSI_A)))
        XCTAssertNil(mapper.tmuxControlModeKeyName(for: try event(.keyDown, "\u{01}", ignoringModifiers: "a", modifiers: ctrl, keyCode: kVK_ANSI_A)))
        XCTAssertNil(mapper.tmuxControlModeKeyName(for: try event(.keyDown, "2", modifiers: ctrl, keyCode: kVK_ANSI_2)))
        XCTAssertNil(mapper.tmuxControlModeKeyName(for: try event(.keyUp, tab, modifiers: ctrl, keyCode: kVK_Tab)))
    }

    // MARK: - How the session creates the mapper

    // The session creates the mapper from its class and sets the delegate with a selector, only
    // if the mapper responds to it, and asks whether the mapper can name keys for tmux by its
    // protocol. The class name is also part of the keyboard handler's dictionary value.
    func testRuntimeIdentity() {
        XCTAssertEqual(NSStringFromClass(iTermModifyOtherKeysMapper1.self), "iTermModifyOtherKeysMapper1")
        let mapperClass: AnyClass? = NSClassFromString("iTermModifyOtherKeysMapper1")
        XCTAssertNotNil(mapperClass)
        XCTAssertTrue(mapper.conforms(to: iTermKeyMapper.self))
        XCTAssertTrue(mapper.conforms(to: iTermTmuxControlModeKeyNaming.self))
        XCTAssertTrue(mapper.responds(to: NSSelectorFromString("setDelegate:")))
    }

    func testSetDelegateBySelectorReachesBothInnerMappers() {
        guard let mapperClass = NSClassFromString("iTermModifyOtherKeysMapper1") as? NSObject.Type else {
            XCTFail("No class named iTermModifyOtherKeysMapper1")
            return
        }
        let created = mapperClass.init()
        created.perform(NSSelectorFromString("setDelegate:"), with: self)
        guard let created = created as? iTermModifyOtherKeysMapper1 else {
            XCTFail("Wrong class")
            return
        }
        mapper = created
        XCTAssertTrue(mapper.delegate === self)
        // Control-tab is reported by the modifyOtherKeys mapper, which needs the delegate's output.
        verify(tab, modifiers: ctrl, keyCode: kVK_Tab, expected: csi("27;5;9~"))
        // Option-a is reported by the standard mapper as Esc+ only because the delegate says so.
        verify("a", modifiers: opt, keyCode: kVK_ANSI_A, expected: escPlus("a"))
        verify("\u{e5}", ignoringModifiers: "a", modifiers: [opt, leftOptionDeviceBit], keyCode: kVK_ANSI_A, expected: escPlus("a"))
    }
}
