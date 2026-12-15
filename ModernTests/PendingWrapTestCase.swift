//
//  PendingWrapTestCase.swift
//  ModernTests
//
//  Shared harness for the pending-wrap tests. After a character is printed in the last column (or
//  at the right margin when left and right margins are in use), the next printed character wraps
//  to the next line; until then the wrap is pending. The tests that use this harness describe what
//  a pending wrap does through behavior a program can observe: where the next printed character
//  lands, what the screen holds, and what the cursor reports (CPR, DECXCPR and DECCIR) say. They
//  never look at how the grid represents the state, so they hold whether the grid keeps the cursor
//  one column past the edge or keeps it on the last column with a separate flag, as xterm does.
//

import XCTest
@testable import iTerm2SharedARC

/// Records the reports the terminal sends back to the program.
final class PendingWrapSession: FakeSession {
    var sentReports = [Data]()

    override func screenSendReport(_ data: Data) {
        sentReports.append(data)
    }
}

/// The parts of a DECCIR (cursor information report) these tests look at.
struct PendingWrapCursorInformation: Equatable {
    /// 1-based row.
    var row: Int
    /// 1-based column.
    var column: Int
    /// Whether the report's flags say an autowrap is pending.
    var wrapPending: Bool
}

class PendingWrapTestCase: XCTestCase {
    /// Subclasses may override these to use a different screen size.
    class var width: Int32 { 10 }
    class var height: Int32 { 5 }

    var session = PendingWrapSession()
    var screen: VT100Screen!

    override func setUp() {
        super.setUp()
        screen = makeScreen(width: Self.width, height: Self.height)
    }

    override func tearDown() {
        screen = nil
        super.tearDown()
    }

    func makeScreen(width: Int32, height: Int32, termType: String = "xterm") -> VT100Screen {
        session = PendingWrapSession()
        session.configuration.unicodeVersion = 9
        session.configuration.maxScrollbackLines = 1000
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = termType
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(width,
                                               height: height,
                                               mutableState: mutableState)
        })
        return screen
    }

    // MARK: - Input

    /// Feeds a string through the real parser and executes the resulting tokens.
    func feed(_ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
    }

    func csi(_ s: String) -> String {
        return "\u{1b}[" + s
    }

    func esc(_ s: String) -> String {
        return "\u{1b}" + s
    }

    /// Turns on left and right margins and sets them to the 1-based columns `left` through
    /// `right`. Setting margins homes the cursor.
    func setLeftRightMargins(_ left: Int, _ right: Int) {
        feed(csi("?69h") + csi("\(left);\(right)s"))
    }

    // MARK: - Screen contents

    /// Screen rows top to bottom, with an empty cell shown as a period.
    var rows: [String] {
        return screen.compactLineDump().components(separatedBy: "\n")
    }

    /// Screen rows top to bottom, each followed by its continuation mark: ! for a hard end of
    /// line, + for a soft wrap, and > for a wrap that split a double-width character.
    ///
    /// This reads the mutable grid: the screen's own dump reads the immutable copy, which picks
    /// up only cells marked dirty and so can show a stale continuation mark.
    var rowsWithContinuationMarks: [String] {
        var dump = ""
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            dump = mutableState.currentGrid.compactLineDumpWithContinuationMarks()
        })
        return dump.components(separatedBy: "\n")
    }

    /// Scrollback and screen rows top to bottom.
    var rowsWithHistory: [String] {
        return screen.compactLineDumpWithHistory().components(separatedBy: "\n")
    }

    var numberOfScrollbackLines: Int32 {
        var result: Int32 = -1
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.numberOfScrollbackLines
        })
        return result
    }

    // MARK: - Reports

    /// Sends `request`, waits for the terminal's reply, and returns it as a string. Reports are
    /// delivered through a side effect, so this spins the run loop until one arrives.
    func report(for request: String,
                file: StaticString = #filePath,
                line: UInt = #line) -> String? {
        session.sentReports.removeAll()
        screen.inject(Data(request.utf8))
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            screen.waitForQueuedTokensForTesting()
            if let first = session.sentReports.first {
                return String(data: first, encoding: .utf8)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("No report for \(request.debugDescription)", file: file, line: line)
        return nil
    }

    /// The reply to CPR (CSI 6 n), such as "\e[1;10R".
    func cursorPositionReport(file: StaticString = #filePath, line: UInt = #line) -> String? {
        return report(for: csi("6n"), file: file, line: line)
    }

    /// The reply to DECXCPR (CSI ? 6 n), such as "\e[?1;10;1R".
    func extendedCursorPositionReport(file: StaticString = #filePath, line: UInt = #line) -> String? {
        return report(for: csi("?6n"), file: file, line: line)
    }

    /// The raw reply to DECRQPSR asking for a DECCIR (CSI 1 $ w).
    func rawCursorInformationReport(file: StaticString = #filePath, line: UInt = #line) -> String? {
        return report(for: csi("1$w"), file: file, line: line)
    }

    /// The row, column and pending-wrap flag from a DECCIR. Its body is
    /// "Pr;Pc;Pp;Srend;Satt;Sflag;Pgl;Pgr;Scss;Sdesig", and bit 4 (value 8) of Sflag is set when
    /// an autowrap is pending.
    func cursorInformation(file: StaticString = #filePath,
                           line: UInt = #line) -> PendingWrapCursorInformation? {
        guard let reply = rawCursorInformationReport(file: file, line: line) else {
            return nil
        }
        let prefix = "\u{1b}P1$u"
        guard reply.hasPrefix(prefix) else {
            XCTFail("Unexpected DECCIR \(reply.debugDescription)", file: file, line: line)
            return nil
        }
        let parts = reply.dropFirst(prefix.count).components(separatedBy: ";")
        guard parts.count >= 6,
              let row = Int(parts[0]),
              let column = Int(parts[1]),
              let sflag = parts[5].unicodeScalars.first?.value else {
            XCTFail("Malformed DECCIR \(reply.debugDescription)", file: file, line: line)
            return nil
        }
        return PendingWrapCursorInformation(row: row, column: column, wrapPending: (sflag & 8) != 0)
    }

    // MARK: - Common setups

    /// Moves to the start of the 1-based `row` and prints the ten letters "abcdefghij", filling
    /// it so that a wrap is pending. Requires the default width of 10 and no margins.
    func fillRow(_ row: Int, file: StaticString = #filePath, line: UInt = #line) {
        precondition(Self.width == 10)
        feed(csi("\(row);1H") + "abcdefghij")
        XCTAssertEqual(rows[row - 1], "abcdefghij", "precondition", file: file, line: line)
    }
}
