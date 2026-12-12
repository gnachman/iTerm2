//
//  TmuxHistoryParserTests.swift
//  ModernTests
//
//  Characterization tests for TmuxHistoryParser, which turns the text tmux sends in response to
//  a history dump (one line per row, with SGR escape sequences) into one buffer of screen_char_t
//  values per line.
//

import XCTest
@testable import iTerm2SharedARC

final class TmuxHistoryParserTests: XCTestCase {
    private var savedBidi = false

    override func setUp() {
        super.setUp()
        // The result does not depend on the machine's advanced settings.
        pinAdvancedSetting("Vs16Supported", to: false)
        pinAdvancedSetting("Vs16SupportedInPrimaryScreen", to: true)
        pinAdvancedSetting("FullWidthFlags", to: false)
        pinAdvancedSetting("ZeroWidthSpaceAdvancesCursor", to: false)
        savedBidi = iTermPreferences.bool(forKey: kPreferenceKeyBidi)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyBidi)
    }

    override func tearDown() {
        iTermPreferences.setBool(savedBidi, forKey: kPreferenceKeyBidi)
        super.tearDown()
    }

    private struct Parsed {
        var lines: [[screen_char_t]]?
        var rtlFound: Bool
    }

    // Calls the parser through its Objective-C interface and decodes each line's bytes into
    // cells. `rtlStart` is the value the out-parameter holds before the call, so a test can see
    // whether the parser overwrites it.
    private func parse(_ response: String?,
                       ambiguousIsDoubleWidth: Bool = false,
                       unicodeVersion: Int = 9,
                       alternateScreen: Bool = false,
                       rtlStart: Bool = false) -> Parsed {
        var rtl = ObjCBool(rtlStart)
        let result = TmuxHistoryParser.sharedInstance().parseDumpHistoryResponse(
            response,
            ambiguousIsDoubleWidth: ambiguousIsDoubleWidth,
            unicodeVersion: unicodeVersion,
            alternateScreen: alternateScreen,
            // SWIFT-MIGRATION-SHIM: The parser reports the right-to-left flag through a BOOL pointer because -[TmuxWindowOpener dumpHistoryResponse:paneAndAlternate:], in Objective-C, receives it that way.
            rtlFound: &rtl)
        guard let result else {
            return Parsed(lines: nil, rtlFound: rtl.boolValue)
        }
        let lines = result.map { element -> [screen_char_t] in
            let data = element as Data
            XCTAssertEqual(data.count % MemoryLayout<screen_char_t>.stride, 0)
            let count = data.count / MemoryLayout<screen_char_t>.stride
            var cells = [screen_char_t](repeating: screen_char_t(), count: count)
            // SWIFT-MIGRATION-SHIM: TmuxHistoryParser returns each line as NSData holding screen_char_t values for -[VT100ScreenMutableState setHistory:], which is in Objective-C; only a raw buffer can read the cells out of those bytes.
            _ = cells.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            return cells
        }
        return Parsed(lines: lines, rtlFound: rtl.boolValue)
    }

    private func codes(_ line: [screen_char_t]) -> [UInt16] {
        return line.map { $0.code }
    }

    private func assertDefaultColors(_ cell: screen_char_t,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(cell.foregroundColorMode, ColorModeAlternate.rawValue, file: file, line: line)
        // ALTSEM_DEFAULT is a C macro, 0, that Swift imports as an Int32; init(bitPattern:) converts
        // it to the unsigned type of the color fields.
        XCTAssertEqual(cell.foregroundColor, UInt32(bitPattern: ALTSEM_DEFAULT), file: file, line: line)
        XCTAssertEqual(cell.backgroundColorMode, ColorModeAlternate.rawValue, file: file, line: line)
        XCTAssertEqual(cell.backgroundColor, UInt32(bitPattern: ALTSEM_DEFAULT), file: file, line: line)
    }

    private func ascii(_ s: String) -> [UInt16] {
        return Array(s.utf16)
    }

    // MARK: - sharedInstance

    func testSharedInstanceIsOneObject() {
        let first = TmuxHistoryParser.sharedInstance()
        let second = TmuxHistoryParser.sharedInstance()
        XCTAssertTrue(first === second)
    }

    // MARK: - Lines

    func testPlainTextIsOneLineOfDefaultCells() {
        let parsed = parse("hello")
        XCTAssertEqual(parsed.lines?.count, 1)
        let line = parsed.lines?[0] ?? []
        XCTAssertEqual(codes(line), ascii("hello"))
        for cell in line {
            assertDefaultColors(cell)
            XCTAssertEqual(cell.complexChar, 0)
            XCTAssertEqual(cell.bold, 0)
            XCTAssertEqual(cell.underline, 0)
        }
        XCTAssertFalse(parsed.rtlFound)
    }

    func testEmptyResponseGivesNoLinesAndClearsRTL() {
        let parsed = parse("", rtlStart: true)
        XCTAssertNotNil(parsed.lines)
        XCTAssertEqual(parsed.lines?.count, 0)
        XCTAssertFalse(parsed.rtlFound)
    }

    func testNilResponseGivesNoLinesAndClearsRTL() {
        let parsed = parse(nil, rtlStart: true)
        XCTAssertNotNil(parsed.lines)
        XCTAssertEqual(parsed.lines?.count, 0)
        XCTAssertFalse(parsed.rtlFound)
    }

    func testMultipleLinesSplitOnNewline() {
        let parsed = parse("ab\ncd\ne")
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [ascii("ab"), ascii("cd"), ascii("e")])
    }

    func testTrailingNewlineGivesAnEmptyLastLine() {
        let parsed = parse("ab\n")
        XCTAssertEqual(parsed.lines?.count, 2)
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [ascii("ab"), []])
    }

    func testEmptyLinesInTheMiddleAreKept() {
        let parsed = parse("a\n\nb")
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [ascii("a"), [], ascii("b")])
    }

    func testCarriageReturnBeforeNewlineIsNotACell() {
        // The response is split on line feeds alone, so a carriage return stays at the end of
        // its line, where it is a control code and not text.
        let parsed = parse("ab\r\ncd")
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [ascii("ab"), ascii("cd")])
    }

    // MARK: - Attributes

    func testSGRForegroundAndBoldApplyUntilReset() {
        let parsed = parse("\u{1b}[1;31mA\u{1b}[0mB")
        let line = parsed.lines?[0] ?? []
        XCTAssertEqual(codes(line), ascii("AB"))
        guard line.count == 2 else {
            return
        }
        XCTAssertEqual(line[0].bold, 1)
        XCTAssertEqual(line[0].foregroundColorMode, ColorModeNormal.rawValue)
        XCTAssertEqual(line[0].foregroundColor, 1)
        XCTAssertEqual(line[1].bold, 0)
        assertDefaultColors(line[1])
    }

    func testSGRBackgroundColor() {
        let line = parse("\u{1b}[42mX").lines?[0] ?? []
        XCTAssertEqual(codes(line), ascii("X"))
        guard line.count == 1 else {
            return
        }
        XCTAssertEqual(line[0].backgroundColorMode, ColorModeNormal.rawValue)
        XCTAssertEqual(line[0].backgroundColor, 2)
        XCTAssertEqual(line[0].foregroundColorMode, ColorModeAlternate.rawValue)
    }

    func testSGRTrueColorForeground() {
        let line = parse("\u{1b}[38;2;10;20;30mX").lines?[0] ?? []
        XCTAssertEqual(codes(line), ascii("X"))
        guard line.count == 1 else {
            return
        }
        XCTAssertEqual(line[0].foregroundColorMode, ColorMode24bit.rawValue)
        XCTAssertEqual(line[0].foregroundColor, 10)
        XCTAssertEqual(line[0].fgGreen, 20)
        XCTAssertEqual(line[0].fgBlue, 30)
    }

    func testItalicUnderlineAndStrikethrough() {
        let line = parse("\u{1b}[3mA\u{1b}[23;4mB\u{1b}[24;9mC").lines?[0] ?? []
        XCTAssertEqual(codes(line), ascii("ABC"))
        guard line.count == 3 else {
            return
        }
        XCTAssertEqual(line[0].italic, 1)
        XCTAssertEqual(line[0].underline, 0)
        XCTAssertEqual(line[1].italic, 0)
        XCTAssertEqual(line[1].underline, 1)
        XCTAssertEqual(line[2].underline, 0)
        XCTAssertEqual(line[2].strikethrough, 1)
    }

    func testAttributesCarryOverToTheNextLine() {
        // One terminal parses every line of a response, so its graphic rendition carries over.
        let parsed = parse("\u{1b}[4mA\nB")
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [ascii("A"), ascii("B")])
        XCTAssertEqual(parsed.lines?[1].first?.underline, 1)
    }

    func testAttributesDoNotCarryOverBetweenResponses() {
        _ = parse("\u{1b}[4mA")
        let line = parse("B").lines?[0] ?? []
        XCTAssertEqual(line.first?.underline, 0)
    }

    func testEscapeSequenceSplitAcrossLinesContinues() {
        // The parser keeps an unfinished sequence, and the next line's bytes complete it, since
        // the newline between them was removed by the split.
        let parsed = parse("\u{1b}[3\n1mX")
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [[], ascii("X")])
        XCTAssertEqual(parsed.lines?[1].first?.foregroundColorMode, ColorModeNormal.rawValue)
        XCTAssertEqual(parsed.lines?[1].first?.foregroundColor, 1)
    }

    // MARK: - Character sets

    func testShiftOutConvertsASCIIToLineDrawing() {
        let parsed = parse("\u{1b})0\u{0e}qx")
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [[0x2500, 0x2502]])
    }

    func testWithoutShiftOutASCIIIsUnchanged() {
        let parsed = parse("qx")
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [ascii("qx")])
    }

    // MARK: - Widths

    func testWideCharacterTakesTwoCells() {
        let line = parse("中a").lines?[0] ?? []
        XCTAssertEqual(line.count, 3)
        guard line.count == 3 else {
            return
        }
        XCTAssertEqual(line[0].code, 0x4E2D)
        XCTAssertTrue(ScreenCharIsDWC_RIGHT(line[1]))
        XCTAssertEqual(line[2].code, 0x61)
    }

    func testAmbiguousWidthCharacterIsNarrowByDefault() {
        let line = parse("α", ambiguousIsDoubleWidth: false).lines?[0] ?? []
        XCTAssertEqual(line.count, 1)
        XCTAssertEqual(line.first?.code, 0x03B1)
    }

    func testAmbiguousWidthCharacterIsWideWhenAsked() {
        let line = parse("α", ambiguousIsDoubleWidth: true).lines?[0] ?? []
        XCTAssertEqual(line.count, 2)
        XCTAssertEqual(line.first?.code, 0x03B1)
        if line.count == 2 {
            XCTAssertTrue(ScreenCharIsDWC_RIGHT(line[1]))
        }
    }

    func testUnicodeVersionDecidesEmojiWidth() {
        // U+231A WATCH became wide in Unicode 9.
        XCTAssertEqual(parse("\u{231A}", unicodeVersion: 8).lines?[0].count, 1)
        XCTAssertEqual(parse("\u{231A}", unicodeVersion: 9).lines?[0].count, 2)
    }

    func testAlternateScreenIgnoresVariationSelector16() {
        let heart = "\u{2764}\u{FE0F}"
        let primary = parse(heart, alternateScreen: false).lines?[0] ?? []
        let alternate = parse(heart, alternateScreen: true).lines?[0] ?? []
        XCTAssertEqual(primary.count, 2)
        XCTAssertEqual(alternate.count, 1)
        XCTAssertEqual(primary.first?.complexChar, 1)
        XCTAssertEqual(alternate.first?.complexChar, 1)
    }

    func testCharacterOutsideTheBasicPlaneIsOneComplexCell() {
        let line = parse("😀").lines?[0] ?? []
        XCTAssertEqual(line.count, 2)
        XCTAssertEqual(line.first?.complexChar, 1)
        if line.count == 2 {
            XCTAssertTrue(ScreenCharIsDWC_RIGHT(line[1]))
        }
    }

    // MARK: - Right-to-left text

    func testRightToLeftTextSetsRTLFound() {
        let parsed = parse("שלום")
        XCTAssertTrue(parsed.rtlFound)
        XCTAssertEqual(parsed.lines?[0].count, 4)
    }

    func testRightToLeftTextOnALaterLineSetsRTLFound() {
        let parsed = parse("abc\nשלום\ndef")
        XCTAssertTrue(parsed.rtlFound)
        XCTAssertEqual(parsed.lines?.count, 3)
    }

    func testLeftToRightTextClearsRTLFound() {
        let parsed = parse("abc\ndef", rtlStart: true)
        XCTAssertFalse(parsed.rtlFound)
    }

    func testRTLFoundIsFalseWhenBidiIsOff() {
        iTermPreferences.setBool(false, forKey: kPreferenceKeyBidi)
        let parsed = parse("שלום", rtlStart: true)
        XCTAssertFalse(parsed.rtlFound)
    }

    func testNilRTLPointerIsAccepted() {
        let result = TmuxHistoryParser.sharedInstance().parseDumpHistoryResponse(
            "שלום\nab",
            ambiguousIsDoubleWidth: false,
            unicodeVersion: 9,
            alternateScreen: false,
            rtlFound: nil)
        XCTAssertEqual(result?.count, 2)
    }

    // MARK: - Text that UTF-8 cannot hold

    func testLineWithALoneSurrogateBecomesEmpty() {
        // A lone surrogate has no UTF-8 form, so the line it is on yields no bytes for the
        // parser and no cells. The other lines are unaffected.
        let units: [unichar] = [0x61, 0x0A, 0x62, 0xD800, 0x63, 0x0A, 0x64]
        // Decoding the units as little-endian UTF-16 through NSString keeps the lone surrogate,
        // where a native Swift String would replace it with U+FFFD.
        let bytes = units.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
        guard let response = NSString(data: Data(bytes),
                                      encoding: String.Encoding.utf16LittleEndian.rawValue) as String? else {
            XCTFail("UTF-16LE decoding failed")
            return
        }
        let parsed = parse(response)
        XCTAssertEqual(parsed.lines?.map { codes($0) }, [ascii("a"), [], ascii("d")])
    }
}
