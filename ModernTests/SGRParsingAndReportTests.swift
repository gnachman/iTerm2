//
//  SGRParsingAndReportTests.swift
//  ModernTests
//
//  DECRQM and DECRQSS answers, and how SGR parameters are read, checked through the real parser
//  and screen. Each test asks DECRQSS (ESC P $ q m ESC \) for the current graphic rendition, whose
//  answer is ESC P 1 $ r <codes> m ESC \.
//

import XCTest
@testable import iTerm2SharedARC

final class SGRParsingAndReportTests: XCTestCase {
    private let esc = "\u{1b}"
    private var decrqssSGR: String { esc + "P$qm" + esc + "\\" }

    private func makeHarness() -> TerminalTestHarness {
        let harness = TerminalTestHarness(width: 20, height: 4)
        harness.sync()
        return harness
    }

    /// Sends `input` and returns the first report that comes back.
    private func report(_ harness: TerminalTestHarness,
                        _ input: String,
                        file: StaticString = #filePath,
                        line: UInt = #line) -> String {
        harness.send(Array(input.utf8))
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            harness.sync()
            if let first = harness.delegate.sentReports.first {
                return String(decoding: first, as: UTF8.self)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("No report for \(input.debugDescription)", file: file, line: line)
        return ""
    }

    /// The SGR codes in the DECRQSS answer after `sgr`, in the order given.
    private func reportedCodes(after sgr: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) -> [String] {
        let answer = report(makeHarness(), sgr + decrqssSGR, file: file, line: line)
        let prefix = esc + "P1$r"
        let suffix = "m" + esc + "\\"
        guard answer.hasPrefix(prefix), answer.hasSuffix(suffix) else {
            XCTFail("Unexpected DECRQSS answer \(answer.debugDescription)", file: file, line: line)
            return []
        }
        let body = answer.dropFirst(prefix.count).dropLast(suffix.count)
        return body.split(separator: ";").map(String.init)
    }

    // MARK: - DECRQM 1016 (SGR-pixel mouse reporting)

    func testDECRQMReportsSGRPixelMouseModeAs1016() {
        let answer = report(makeHarness(), esc + "[?1016h" + esc + "[?1016$p")
        XCTAssertEqual(answer, esc + "[?1016;1$y")
    }

    func testDECRQMReportsSGRPixelMouseModeResetAs1016() {
        let answer = report(makeHarness(), esc + "[?1016$p")
        XCTAssertEqual(answer, esc + "[?1016;2$y")
    }

    // MARK: - DECRQSS with reverse video

    /// SGR 7 does not change the stored colors, so the answer must give them as written.
    /// Swapping them too makes replaying the answer draw blue on red instead of red on blue.
    func testDECRQSSDoesNotSwapColorsWhenReversed() {
        XCTAssertEqual(Set(reportedCodes(after: esc + "[31;44;7m")), ["0", "31", "44", "7"])
    }

    // MARK: - DECRQSS ordering of dual-mode colors

    /// A dual-mode color is reported as a fallback followed by the dual-mode code, and the last one
    /// wins when the answer is replayed. Sorting the codes puts the dual-mode code first, so the
    /// fallback replaces it.
    private func assertFallbackPrecedesDualMode(_ sgr: String,
                                                fallback: String,
                                                dualMode: String,
                                                file: StaticString = #filePath,
                                                line: UInt = #line) {
        let codes = reportedCodes(after: sgr, file: file, line: line)
        guard let f = codes.firstIndex(of: fallback), let d = codes.firstIndex(of: dualMode) else {
            XCTFail("Missing \(fallback) or \(dualMode) in \(codes)", file: file, line: line)
            return
        }
        XCTAssertLessThan(f, d, "\(codes)", file: file, line: line)
    }

    func testDECRQSSKeepsIndexedForegroundFallbackBeforeDualMode() {
        assertFallbackPrecedesDualMode(esc + "[38:13:200:100m",
                                       fallback: "38:5:200",
                                       dualMode: "38:13:200:100")
    }

    func testDECRQSSKeepsRGBForegroundFallbackBeforeDualMode() {
        assertFallbackPrecedesDualMode(esc + "[38:12:1:2:3:4:5:6m",
                                       fallback: "38:2::1:2:3",
                                       dualMode: "38:12:1:2:3:4:5:6")
    }

    func testDECRQSSKeepsIndexedBackgroundFallbackBeforeDualMode() {
        assertFallbackPrecedesDualMode(esc + "[48:13:200:100m",
                                       fallback: "48:5:200",
                                       dualMode: "48:13:200:100")
    }

    func testDECRQSSKeepsIndexedUnderlineColorFallbackBeforeDualMode() {
        assertFallbackPrecedesDualMode(esc + "[4;58:13:200:100m",
                                       fallback: "58:5:200",
                                       dualMode: "58:13:200:100")
    }

    // A light color of 8 to 15 falls back to SGR 90-97 or 100-107. The fallback must come first,
    // or replaying the answer clears the dual-mode color. Codes sort as strings, so 91 sorts after
    // 38 while 101 already sorted before 48; the background case guards a change to the sort.
    func testDECRQSSKeepsBrightForegroundFallbackBeforeDualMode() {
        assertFallbackPrecedesDualMode(esc + "[38:13:9:10m",
                                       fallback: "91",
                                       dualMode: "38:13:9:10")
    }

    func testDECRQSSKeepsBrightBackgroundFallbackBeforeDualMode() {
        assertFallbackPrecedesDualMode(esc + "[48:13:9:10m",
                                       fallback: "101",
                                       dualMode: "48:13:9:10")
    }

    // MARK: - Out-of-range colors

    // A color with a component or index outside 0...255 is ignored, as xterm does, leaving the
    // previous color in place. It used to be stored as given, so the cell (which keeps 8 bits)
    // wrapped it while DECRQSS reported the raw value.

    func testDirectForegroundComponentAbove255IsIgnored() {
        let codes = reportedCodes(after: esc + "[31m" + esc + "[38:2::300:0:0m")
        XCTAssertEqual(Set(codes), ["0", "31"])
    }

    func testDirectBackgroundComponentAbove255IsIgnored() {
        let codes = reportedCodes(after: esc + "[41m" + esc + "[48;2;0;0;300m")
        XCTAssertEqual(Set(codes), ["0", "41"])
    }

    func testIndexedForegroundAbove255IsIgnored() {
        let codes = reportedCodes(after: esc + "[31m" + esc + "[38;5;300m")
        XCTAssertEqual(Set(codes), ["0", "31"])
    }

    func testUnderlineColorAbove255IsIgnored() {
        let codes = reportedCodes(after: esc + "[4;58:5:1m" + esc + "[58:2::0:300:0m")
        XCTAssertEqual(Set(codes), ["0", "4", "58:5:1"])
    }

    // MARK: - Basic colors after a dual-mode color

    /// SGR 34 replaces a dual-mode foreground. It used to leave the dual-mode flag set, so the cell
    /// kept drawing the old light and dark colors and DECRQSS reported a mix of old and new.
    func testBasicForegroundReplacesDualModeForegroundInReport() {
        let codes = reportedCodes(after: esc + "[38:13:1:2m" + esc + "[34m")
        XCTAssertEqual(Set(codes), ["0", "34"])
    }

    func testBasicBackgroundReplacesDualModeBackgroundInReport() {
        let codes = reportedCodes(after: esc + "[48:13:1:2m" + esc + "[44m")
        XCTAssertEqual(Set(codes), ["0", "44"])
    }

    func testBrightForegroundReplacesDualModeForegroundInReport() {
        let codes = reportedCodes(after: esc + "[38:13:1:2m" + esc + "[94m")
        XCTAssertEqual(Set(codes), ["0", "94"])
    }

    func testBasicForegroundReplacesDualModeForegroundInCell() {
        let harness = makeHarness()
        harness.send(Array((esc + "[38:13:1:2m" + esc + "[34mX").utf8))
        harness.sync()
        let line = harness.screen.screenCharArray(atScreenIndex: 0)
        let c = line.line[0]
        XCTAssertEqual(c.code, unichar(UInt8(ascii: "X")))
        XCTAssertEqual(c.foregroundColorMode, ColorModeNormal.rawValue)
        XCTAssertEqual(c.foregroundColor, 4)
    }

    // MARK: - SGR parameter parsing

    /// 4:N for an unknown underline style must not turn on underlining in the last style used.
    func testUnknownUnderlineStyleDoesNotReuseStaleStyle() {
        let codes = reportedCodes(after: esc + "[4:3m" + esc + "[24m" + esc + "[4:6m")
        XCTAssertFalse(codes.contains("4:3"), "\(codes)")
    }

    /// A parameter string that starts with a colon is ignored (see the comment in VT100CSIParser),
    /// so CSI :3 m must not turn on italic.
    func testLeadingColonDoesNotSetItalic() {
        let codes = reportedCodes(after: esc + "[:3m")
        XCTAssertFalse(codes.contains("3"), "\(codes)")
    }

    /// In CSI 4;:3 m the :3 belongs to an empty second parameter, not to the 4, so this is a plain
    /// underline, not a curly one.
    func testColonAfterSemicolonDoesNotAttachToPreviousParameter() {
        let codes = reportedCodes(after: esc + "[4;:3m")
        XCTAssertFalse(codes.contains("4:3"), "\(codes)")
    }
}
