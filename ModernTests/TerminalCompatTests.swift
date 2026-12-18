//
//  TerminalCompatTests.swift
//  ModernTests
//
//  Compares iTerm2's terminal emulation with kitty's, case by case.
//
//  Each file in Resources/TerminalCompat/cases describes bytes to send to a freshly made terminal
//  of a given size. tests/terminal-compat/record_kitty.py runs every case in kitty and writes the
//  resulting screen and cursor to Resources/TerminalCompat/kitty/<name>.kitty. This test feeds the
//  same bytes through iTerm2's real parser into a VT100Screen, renders the screen and cursor in the
//  same format, and compares the two. The files are read from the source tree through #filePath.
//
//  Differences are expected: Resources/TerminalCompat/TerminalCompatKnownDifferences.txt lists the
//  cases that differ from kitty, each with a reason and a status. The test fails for a case that
//  differs but is not listed, and for a listed case that no longer differs (unless its status says
//  that kitty does not implement the sequence), so the list always says which cases differ. For
//  every listed case, iTerm2's own expected rendering is kept in
//  Resources/TerminalCompat/iterm2/<name>.iterm2, and the test fails when iTerm2's rendering
//  changes in any way. `tests/terminal-compat/report.sh --regenerate-iterm2` rewrites those files.
//
//  A report of every case is written to tmp/terminal-compat/report.txt in the checkout;
//  tests/terminal-compat/report.sh runs this test and prints the report.
//
//  tests/terminal-compat/README.md describes the case format, which record_kitty.py parses too.
//

import CryptoKit
import XCTest
@testable import iTerm2SharedARC

final class TerminalCompatTests: XCTestCase {
    private static var checkoutDirectory: URL {
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static var compatDirectory: URL {
        return checkoutDirectory.appendingPathComponent("ModernTests/Resources/TerminalCompat")
    }

    private static var reportURL: URL {
        // The checkout's tmp directory is ignored by git, and its path is known to report.sh
        // without parsing the test log.
        return checkoutDirectory.appendingPathComponent("tmp/terminal-compat/report.txt")
    }

    /// When this file exists, the test rewrites the expected iTerm2 renderings instead of comparing
    /// against them, and then deletes the file so that a later run compares again. report.sh
    /// creates it for `--regenerate-iterm2`.
    private static var regenerateMarkerURL: URL {
        return checkoutDirectory.appendingPathComponent("tmp/terminal-compat/REGENERATE_ITERM2_EXPECTATIONS")
    }

    private static let regenerateCommand = "tests/terminal-compat/report.sh --regenerate-iterm2"

    // MARK: - The test

    func testEveryCaseMatchesKittyOrIsAKnownDifference() throws {
        let fileManager = FileManager.default
        let casesDirectory = Self.compatDirectory.appendingPathComponent("cases")
        let goldenDirectory = Self.compatDirectory.appendingPathComponent("kitty")
        let expectationDirectory = Self.compatDirectory.appendingPathComponent("iterm2")
        let caseURLs = try files(in: casesDirectory, withExtension: "case")
        XCTAssertFalse(caseURLs.isEmpty, "no cases in \(casesDirectory.path)")

        let regenerate = fileManager.fileExists(atPath: Self.regenerateMarkerURL.path)
        if regenerate {
            try? fileManager.removeItem(at: Self.regenerateMarkerURL)
            try fileManager.createDirectory(at: expectationDirectory, withIntermediateDirectories: true)
            print("Regenerating the expected iTerm2 renderings in \(expectationDirectory.path)")
        }

        let known = try KnownDifference.load(
            Self.compatDirectory.appendingPathComponent("TerminalCompatKnownDifferences.txt"))

        var report = ReportBuilder()
        var caseNames = Set<String>()
        for url in caseURLs {
            let compatCase: CompatCase
            do {
                compatCase = try CompatCase.parse(url)
            } catch {
                XCTFail("\(url.lastPathComponent): \(error)")
                continue
            }
            caseNames.insert(compatCase.name)
            let entry = known[compatCase.name]
            let iTerm2 = render(compatCase)

            if let entry {
                let expectationURL = expectationDirectory.appendingPathComponent(compatCase.name + ".iterm2")
                if regenerate {
                    try writeExpectation(iTerm2, for: compatCase, to: expectationURL)
                } else {
                    checkExpectation(iTerm2, for: compatCase, at: expectationURL, entry: entry)
                }
            }

            let goldenURL = goldenDirectory.appendingPathComponent(compatCase.name + ".kitty")
            let kitty: [String]
            do {
                kitty = try Golden.load(goldenURL, for: compatCase)
            } catch {
                XCTFail("\(compatCase.name): \(error)")
                report.add(compatCase, kitty: nil, iTerm2: iTerm2, known: entry)
                continue
            }
            let differs = kitty != iTerm2
            report.add(compatCase, kitty: kitty, iTerm2: iTerm2, known: entry)

            switch (differs, entry?.status) {
            case (true, nil):
                XCTFail("""
                    \(compatCase.name) differs from kitty and is not in \
                    TerminalCompatKnownDifferences.txt.
                    \(compatCase.description)
                    \(ReportBuilder.sideBySide(leftTitle: "kitty", left: kitty, rightTitle: "iTerm2", right: iTerm2))
                    """)
            case (false, .some(.undecided)), (false, .some(.keepITerm2)):
                XCTFail("""
                    \(compatCase.name) is listed in TerminalCompatKnownDifferences.txt \
                    (\(entry?.status.rawValue ?? "")) but now matches kitty. Remove it from the list \
                    and delete iterm2/\(compatCase.name).iterm2.
                    \(iTerm2.joined(separator: "\n"))
                    """)
            case (true, .some), (false, nil), (false, .some(.kittyDoesNotImplement)):
                break
            }
        }

        for name in known.keys.sorted() where !caseNames.contains(name) {
            XCTFail("TerminalCompatKnownDifferences.txt lists \(name), which is not a case")
        }
        for url in try files(in: goldenDirectory, withExtension: "kitty") {
            let name = url.deletingPathExtension().lastPathComponent
            if !caseNames.contains(name) {
                XCTFail("kitty/\(url.lastPathComponent) has no case. Delete it, or restore cases/\(name).case.")
            }
        }
        if fileManager.fileExists(atPath: expectationDirectory.path) {
            for url in try files(in: expectationDirectory, withExtension: "iterm2") {
                let name = url.deletingPathExtension().lastPathComponent
                guard known[name] == nil || !caseNames.contains(name) else {
                    continue
                }
                if regenerate {
                    try fileManager.removeItem(at: url)
                    print("Deleted \(url.path), whose case is not a known difference")
                } else {
                    XCTFail("iterm2/\(url.lastPathComponent) belongs to no listed case. " +
                            "Delete it, or run \(Self.regenerateCommand)")
                }
            }
        }

        writeReport(report.text)
    }

    private func files(in directory: URL, withExtension pathExtension: String) throws -> [URL] {
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == pathExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func writeExpectation(_ lines: [String], for compatCase: CompatCase, to url: URL) throws {
        let text = "# iTerm2's expected rendering of cases/\(compatCase.name).case, which differs from kitty.\n" +
            "# Written by \(Self.regenerateCommand). Do not edit by hand.\n" +
            lines.joined(separator: "\n") + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        print("Wrote \(url.path)")
    }

    private func checkExpectation(_ lines: [String],
                                  for compatCase: CompatCase,
                                  at url: URL,
                                  entry: KnownDifference) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("\(compatCase.name) is a known difference but has no expected iTerm2 rendering at " +
                    "\(url.path). Run \(Self.regenerateCommand)")
            return
        }
        let expected = text.components(separatedBy: "\n").filter { !$0.isEmpty && !$0.hasPrefix("#") }
        if expected != lines {
            XCTFail("""
                iTerm2's rendering of \(compatCase.name) (\(entry.status.rawValue)) changed. Review the \
                change; if it is wanted, run \(Self.regenerateCommand) and update the case's line in \
                TerminalCompatKnownDifferences.txt if needed.
                \(compatCase.description)
                \(ReportBuilder.sideBySide(leftTitle: "expected", left: expected, rightTitle: "iTerm2 now", right: lines))
                """)
        }
    }

    /// Writes the report and prints its path. A failure to write is printed and does not fail the
    /// test, because the report is only a convenience.
    private func writeReport(_ text: String) {
        let url = Self.reportURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            print("Terminal compatibility report: \(url.path)")
        } catch {
            print("Could not write the terminal compatibility report to \(url.path): \(error)")
        }
    }

    // MARK: - Running a case in iTerm2

    /// Feeds the case's bytes to a new screen of the case's size and renders the result in the
    /// format of a kitty golden, without its comment lines.
    private func render(_ compatCase: CompatCase) -> [String] {
        let session = FakeSession()
        session.configuration.unicodeVersion = 9
        session.configuration.maxScrollbackLines = 1000
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(Int32(compatCase.width),
                                               height: Int32(compatCase.height),
                                               mutableState: mutableState)
        })
        screen.inject(compatCase.data)
        screen.waitForQueuedTokensForTesting()

        var lines = ["size \(compatCase.width)x\(compatCase.height)"]
        let firstLine = screen.numberOfLines() - screen.height()
        for y in 0..<Int32(compatCase.height) {
            let sca = screen.screenCharArray(forLine: firstLine + y)
            var row = ""
            for x in 0..<min(Int(sca.length), compatCase.width) {
                row += Self.cellText(sca.line[x])
            }
            row = row.padding(toLength: compatCase.width, withPad: " ", startingAt: 0)
            let wrapped = sca.eol == EOL_SOFT
            lines.append("|" + row + "|" + (wrapped ? " wrapped" : ""))
        }
        var cursor = VT100GridCoordMake(-1, -1)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            cursor = mutableState.currentGrid.cursor
        })
        lines.append("cursor row \(cursor.y + 1) col \(cursor.x + 1)")
        return lines
    }

    /// The text of one cell. An empty cell and every cell a tab moved over read as a space. iTerm2
    /// marks those cells with TAB_FILLER and stores a tab character in the last one. kitty's
    /// get-text cannot tell them from spaces, and the goldens are normalized the same way.
    private static func cellText(_ cell: screen_char_t) -> String {
        if cell.complexChar == 0 &&
            (cell.code == 0 || cell.code == unichar(TAB_FILLER) || cell.code == unichar(UInt8(ascii: "\t"))) {
            return " "
        }
        var copy = cell
        return ScreenCharToStr(&copy) ?? "?"
    }
}

// MARK: - Cases

/// One case file. record_kitty.py parses the same format; the two parsers must agree.
private struct CompatCase {
    struct ParseError: Error, CustomStringConvertible {
        var description: String
    }

    /// The blanks trimmed around keys and values: a space and a tab, as in record_kitty.py.
    private static let blanks = CharacterSet(charactersIn: " \t")

    var name: String
    var description: String
    var width: Int
    var height: Int
    var data: Data

    /// The hash that record_kitty.py writes into the golden's header: SHA-256 of "WxH\n" followed
    /// by the case's bytes, in lower-case hex.
    var hash: String {
        var input = Data("\(width)x\(height)\n".utf8)
        input.append(data)
        return SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
    }

    static func parse(_ url: URL) throws -> CompatCase {
        let name = url.deletingPathExtension().lastPathComponent
        let bytes = try Data(contentsOf: url)
        if bytes.starts(with: [0xef, 0xbb, 0xbf]) {
            throw ParseError(description: "\(url.lastPathComponent): the file starts with a byte order mark")
        }
        if bytes.contains(0x0d) {
            throw ParseError(description: "\(url.lastPathComponent): the file contains a carriage return; " +
                             "use \\r in a send line instead")
        }
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw ParseError(description: "\(url.lastPathComponent): the file is not UTF-8")
        }
        var description: String?
        // A case without a size line gets a small screen whose rendering is easy to read.
        var width = 20
        var height = 6
        var data = Data()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let location = "\(url.lastPathComponent):\(index + 1)"
            let trimmed = line.trimmingCharacters(in: blanks)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }
            guard let colon = line.firstIndex(of: ":") else {
                throw ParseError(description: "\(location): expected key: value")
            }
            let key = line[..<colon].trimmingCharacters(in: blanks)
            var value = String(line[line.index(after: colon)...])
            // Exactly one space follows the colon; everything after it is the value.
            if value.hasPrefix(" ") {
                value.removeFirst()
            }
            if key == "description" {
                description = value.trimmingCharacters(in: blanks)
            } else if key == "size" {
                let parts = value.trimmingCharacters(in: blanks)
                    .split(separator: "x", omittingEmptySubsequences: false)
                guard parts.count == 2,
                      let w = asciiNumber(parts[0]), let h = asciiNumber(parts[1]),
                      w > 0, h > 0 else {
                    throw ParseError(description: "\(location): size must be COLUMNSxROWS, both positive")
                }
                width = w
                height = h
            } else if key == "send" {
                data.append(try decodeEscaped(value, location: location))
            } else if key.hasPrefix("repeat ") {
                guard let count = asciiNumber(key.dropFirst("repeat ".count).trimmingCharacters(in: blanks)) else {
                    throw ParseError(description: "\(location): repeat needs a count, as in repeat 3: text")
                }
                let chunk = try decodeEscaped(value, location: location)
                for _ in 0..<count {
                    data.append(chunk)
                }
            } else {
                throw ParseError(description: "\(location): unknown key \(key)")
            }
        }
        guard let description, !description.isEmpty else {
            throw ParseError(description: "\(url.lastPathComponent): missing description")
        }
        return CompatCase(name: name, description: description, width: width, height: height, data: data)
    }

    /// Parses a string made only of the ASCII digits 0 through 9.
    private static func asciiNumber<S: StringProtocol>(_ text: S) -> Int? {
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }) else {
            return nil
        }
        return Int(text)
    }

    /// Decodes the escaped form of a send or repeat line: \e, \r, \n, \t, \b, \a, \\ and \xNN.
    /// Literal text must be printable ASCII, because wide and combining characters are rendered
    /// differently by the two sides of the comparison.
    static func decodeEscaped(_ text: String, location: String) throws -> Data {
        var out = Data()
        let simple: [Unicode.Scalar: UInt8] = ["e": 0x1b, "r": 0x0d, "n": 0x0a, "t": 0x09,
                                               "b": 0x08, "a": 0x07, "\\": 0x5c]
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c != "\\" {
                guard c.value >= 0x20 && c.value <= 0x7e else {
                    throw ParseError(description: "\(location): only printable ASCII may appear as text; " +
                                     "write other bytes with \\xNN")
                }
                out.append(UInt8(c.value))
                i += 1
                continue
            }
            guard i + 1 < scalars.count else {
                throw ParseError(description: "\(location): a backslash ends the line")
            }
            let e = scalars[i + 1]
            if let byte = simple[e] {
                out.append(byte)
                i += 2
            } else if e == "x" {
                guard i + 3 < scalars.count,
                      let high = hexValue(scalars[i + 2]),
                      let low = hexValue(scalars[i + 3]) else {
                    throw ParseError(description: "\(location): \\x needs two hex digits")
                }
                out.append(high << 4 | low)
                i += 4
            } else {
                throw ParseError(description: "\(location): unknown escape \\\(e)")
            }
        }
        return out
    }

    private static func hexValue(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar.value {
        case 0x30...0x39: return UInt8(scalar.value - 0x30)
        case 0x41...0x46: return UInt8(scalar.value - 0x41 + 10)
        case 0x61...0x66: return UInt8(scalar.value - 0x61 + 10)
        default: return nil
        }
    }
}

// MARK: - Goldens

/// A kitty golden written by record_kitty.py.
private enum Golden {
    struct Invalid: Error, CustomStringConvertible {
        var description: String
    }

    /// Returns the golden's body lines after checking that it was recorded from the case as it is
    /// now and that it has the expected shape.
    static func load(_ url: URL, for compatCase: CompatCase) throws -> [String] {
        let rerecord = "Rerecord it with tests/terminal-compat/record_kitty.py \(compatCase.name)"
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw Invalid(description: "no kitty golden at \(url.path). \(rerecord)")
        }
        let lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
        let hashLines = lines.filter { $0.hasPrefix("# case-sha256: ") }
        guard hashLines == ["# case-sha256: \(compatCase.hash)"] else {
            throw Invalid(description: "the kitty golden was recorded from a different version of the case " +
                          "or has no case hash. \(rerecord)")
        }
        let body = lines.filter { !$0.hasPrefix("#") }
        let size = "size \(compatCase.width)x\(compatCase.height)"
        let row = try NSRegularExpression(pattern: "^\\|.{\(compatCase.width)}\\|( wrapped)?$")
        let cursor = try NSRegularExpression(pattern: "^cursor row [0-9]+ col [0-9]+$")
        func matches(_ regex: NSRegularExpression, _ line: String) -> Bool {
            return regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
        guard body.count == compatCase.height + 2,
              body.first == size,
              body.dropFirst().prefix(compatCase.height).allSatisfy({ matches(row, $0) }),
              let last = body.last, matches(cursor, last) else {
            throw Invalid(description: "the kitty golden at \(url.path) does not have the expected shape " +
                          "(\(size), \(compatCase.height) rows of \(compatCase.width) columns, a cursor line). \(rerecord)")
        }
        return body
    }
}

// MARK: - Known differences

private struct KnownDifference {
    enum Status: String, CaseIterable {
        case undecided = "undecided"
        case keepITerm2 = "decided: keep iTerm2's behavior"
        /// kitty ignores the sequence, so kitty's result is no reference. Such a case may match
        /// kitty too, when iTerm2 also ends up doing nothing.
        case kittyDoesNotImplement = "kitty does not implement"
    }

    var name: String
    var status: Status
    var reason: String

    /// Parses lines of the form `name | status | reason`. Blank lines and lines starting with #
    /// are ignored.
    static func load(_ url: URL) throws -> [String: KnownDifference] {
        let text = try String(contentsOf: url, encoding: .utf8)
        var result = [String: KnownDifference]()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }
            let fields = trimmed.split(separator: "|", maxSplits: 2)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 3, !fields[0].isEmpty else {
                XCTFail("TerminalCompatKnownDifferences.txt:\(index + 1): expected name | status | reason")
                continue
            }
            guard let status = Status(rawValue: fields[1]) else {
                let choices = Status.allCases.map { "“\($0.rawValue)”" }.joined(separator: ", ")
                XCTFail("TerminalCompatKnownDifferences.txt:\(index + 1): the status must be one of \(choices)")
                continue
            }
            if result[fields[0]] != nil {
                XCTFail("TerminalCompatKnownDifferences.txt:\(index + 1): \(fields[0]) is listed twice")
            }
            result[fields[0]] = KnownDifference(name: fields[0], status: status, reason: fields[2])
        }
        return result
    }
}

// MARK: - Report

private struct ReportBuilder {
    private var same = [String]()
    private var different = [String]()
    private var noReference = [String]()
    private var details = [String]()

    mutating func add(_ compatCase: CompatCase,
                      kitty: [String]?,
                      iTerm2: [String],
                      known: KnownDifference?) {
        guard let kitty else {
            different.append("\(compatCase.name): no valid kitty golden")
            return
        }
        let matches = kitty == iTerm2
        if known?.status == .kittyDoesNotImplement {
            noReference.append("\(compatCase.name) (\(matches ? "same" : "different")): \(known?.reason ?? "")")
        } else if matches {
            let note = known.map { " (but listed as a known difference: \($0.status.rawValue))" } ?? ""
            same.append(compatCase.name + note)
            return
        } else {
            let status = known.map { "\($0.status.rawValue): \($0.reason)" } ??
                "NOT LISTED in TerminalCompatKnownDifferences.txt"
            different.append("\(compatCase.name): \(status)")
        }
        if !matches {
            details.append("""
                == \(compatCase.name)
                \(compatCase.description)
                \(known.map { "\($0.status.rawValue): \($0.reason)" } ?? "NOT LISTED")
                \(Self.sideBySide(leftTitle: "kitty", left: kitty, rightTitle: "iTerm2", right: iTerm2))
                """)
        }
    }

    var text: String {
        let total = same.count + different.count + noReference.count
        var lines = ["Terminal compatibility: iTerm2 compared with kitty",
                     "\(total) cases: \(same.count) same, \(different.count) different, " +
                        "\(noReference.count) with no kitty reference",
                     "",
                     "Different:"]
        lines += different.map { "  " + $0 }
        lines += ["", "No kitty reference (kitty does not implement the sequence):"]
        lines += noReference.map { "  " + $0 }
        lines += ["", "Same:"]
        lines += same.map { "  " + $0 }
        lines += ["", "Details of the differences:", ""]
        lines += details
        return lines.joined(separator: "\n") + "\n"
    }

    /// Two renderings in two columns, with a marker on each line that differs.
    static func sideBySide(leftTitle: String, left: [String], rightTitle: String, right: [String]) -> String {
        let width = max(left.map(\.count).max() ?? 0, leftTitle.count)
        var lines = ["  " + leftTitle.padding(toLength: width, withPad: " ", startingAt: 0) + "   " + rightTitle]
        for i in 0..<max(left.count, right.count) {
            let l = i < left.count ? left[i] : ""
            let r = i < right.count ? right[i] : ""
            let marker = l == r ? "  " : "* "
            lines.append(marker + l.padding(toLength: width, withPad: " ", startingAt: 0) + "   " + r)
        }
        return lines.joined(separator: "\n")
    }
}
