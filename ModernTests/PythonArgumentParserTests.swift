//
//  PythonArgumentParserTests.swift
//  ModernTests
//
//  Ported from iTerm2XCTests/iTermPythonArgumentParserTests.m.
//

import XCTest
@testable import iTerm2SharedARC

final class PythonArgumentParserTests: XCTestCase {

    private func parser(_ args: [String]) -> iTermPythonArgumentParser {
        return iTermPythonArgumentParser(args: args)
    }

    // The script/module/statement properties are declared nonnull in the header but are nil until
    // the parser finds them. A nil NSString bridges to an empty Swift String, which would hide the
    // difference between “absent” and “empty”, so read them through key-value coding, which
    // returns nil faithfully.
    private func script(of parser: iTermPythonArgumentParser) -> String? {
        return parser.value(forKey: "script") as? String
    }

    private func module(of parser: iTermPythonArgumentParser) -> String? {
        return parser.value(forKey: "module") as? String
    }

    private func statement(of parser: iTermPythonArgumentParser) -> String? {
        return parser.value(forKey: "statement") as? String
    }

    func testStatement() {
        let p = parser(["python", "-c", "statement", "script"])
        XCTAssertEqual(statement(of: p), "statement")
        XCTAssertNil(script(of: p))
    }

    func testCompoundStatement() {
        let p = parser(["python", "-cstatement", "script"])
        XCTAssertEqual(statement(of: p), "statement")
        XCTAssertNil(script(of: p))
    }

    func testModule() {
        let p = parser(["python", "-m", "module", "arg"])
        XCTAssertEqual(module(of: p), "module arg")
        XCTAssertNil(script(of: p))
    }

    func testCompoundModule() {
        let p = parser(["python", "-mmodule", "arg"])
        XCTAssertEqual(module(of: p), "module arg")
        XCTAssertNil(script(of: p))
    }

    func testScript() {
        let p = parser(["python", "script"])
        XCTAssertEqual(script(of: p), "script")
    }

    func testIgnoresDivisionControl() {
        let p = parser(["python", "-Q", "old", "script"])
        XCTAssertEqual(script(of: p), "script")
    }

    func testIgnoresCompoundDivisionControl() {
        let p = parser(["python", "-Qold", "script"])
        XCTAssertEqual(script(of: p), "script")
    }

    func testIgnoresWarningControl() {
        let p = parser(["python", "-W", "old", "script"])
        XCTAssertEqual(script(of: p), "script")
    }

    func testIgnoresCompoundWarningControl() {
        let p = parser(["python", "-Wold", "script"])
        XCTAssertEqual(script(of: p), "script")
    }

    func testIgnoresArgv() {
        let p = parser(["python", "-", "argv"])
        XCTAssertNil(script(of: p))
    }

    func testIgnoresUnrecognized() {
        let p = parser(["python", "-B", "script"])
        XCTAssertEqual(script(of: p), "script")
    }

    func testFullPythonPath() {
        let p = parser(["/usr/bin/python3", "script"])
        XCTAssertEqual(p.fullPythonPath, "/usr/bin/python3")
        XCTAssertEqual(p.args, ["script"])
    }

    // MARK: - Header nullability

    // Regression: iTermPythonArgumentParser.h used to declare script, module and statement as
    // nonnull although they are nil unless the matching argument was parsed, so Swift callers
    // saw “” instead of nil. The properties are nullable now, so these casts are real optionals.
    func testScriptIsNilWhenNoScriptArgumentWasGiven() {
        let p = parser(["python", "-c", "statement"])
        XCTAssertNil(p.value(forKey: "script"))
        XCTAssertNil(p.script as String?)
    }

    func testModuleIsNilWhenNoModuleArgumentWasGiven() {
        let p = parser(["python", "script"])
        XCTAssertNil(p.value(forKey: "module"))
        XCTAssertNil(p.module as String?)
    }

    func testStatementIsNilWhenNoStatementArgumentWasGiven() {
        let p = parser(["python", "script"])
        XCTAssertNil(p.value(forKey: "statement"))
        XCTAssertNil(p.statement as String?)
    }

    // MARK: - Arguments that end early

    func testOnlyThePythonPathLeavesEverythingUnset() {
        let p = parser(["python"])
        XCTAssertEqual(p.fullPythonPath, "python")
        XCTAssertEqual(p.args, [])
        XCTAssertNil(p.script)
        XCTAssertNil(p.module)
        XCTAssertNil(p.statement)
        XCTAssertFalse(p.repl)
    }

    func testStatementFlagWithNothingAfterItSetsNoStatement() {
        let p = parser(["python", "-c"])
        XCTAssertNil(p.statement)
        XCTAssertNil(p.script)
    }

    func testModuleFlagWithNothingAfterItSetsNoModule() {
        let p = parser(["python", "-m"])
        XCTAssertNil(p.module)
        XCTAssertNil(p.escapedModule)
        XCTAssertNil(p.script)
        XCTAssertFalse(p.repl)
    }

    // The parameter of -W is skipped even when it looks like a flag, so a following -c is not
    // read as a statement and the first plain argument after it is the script.
    func testParameterOfWarningControlIsSkippedEvenWhenItLooksLikeAFlag() {
        let p = parser(["python", "-W", "-c", "script"])
        XCTAssertEqual(p.script, "script")
        XCTAssertNil(p.statement)
    }

    // An unrecognized flag clears nothing that matters, and parsing continues to the statement.
    func testUnrecognizedFlagBeforeStatement() {
        let p = parser(["python", "-u", "-c", "statement"])
        XCTAssertEqual(p.statement, "statement")
        XCTAssertNil(p.script)
    }

    func testModuleArgumentsAfterCompoundModuleAreKeptVerbatim() {
        let p = parser(["python", "-mmodule", "-c", "x"])
        XCTAssertEqual(p.module, "module -c x")
        XCTAssertNil(p.statement)
    }

    // MARK: - Prefixes followed by a combining mark

    // A string made by Foundation compares prefixes by UTF-16 code unit, so "-c" is a prefix of
    // "-c" followed by U+0301 COMBINING ACUTE ACCENT, and the statement is everything after the
    // two code units, starting with the lone combining mark. NSString(data:encoding:) decodes the
    // UTF-16 bytes into Foundation's own storage. The argument is longer than fifteen UTF-8 bytes
    // so that bridging it to a Swift String keeps that Foundation object instead of copying it
    // into a small Swift-native string.
    func testFoundationMadeArgumentComparesPrefixByCodeUnit() throws {
        let tail = String(repeating: "x", count: 20)
        let bytes = try XCTUnwrap(("-c\u{301}" + tail).data(using: .utf16LittleEndian))
        let arg = try XCTUnwrap(NSString(data: bytes, encoding: String.Encoding.utf16LittleEndian.rawValue))
        let p = parser(["python", arg as String])
        XCTAssertEqual(p.statement.map { Array($0.utf16) }, [0x301] + Array(tail.utf16))
        XCTAssertNil(p.script)
    }

    // A string made by Swift and bridged to NSString compares prefixes by canonical equivalence,
    // so the first character, "c" with its accent, is not "c", and the argument is read as an
    // unrecognized flag.
    func testSwiftMadeArgumentComparesPrefixByCharacter() {
        let p = parser(["python", "-c\u{301}x", "script"])
        XCTAssertNil(p.statement)
        XCTAssertEqual(p.script, "script")
    }

    // MARK: - The aioconsole REPL

    func testBareAioconsoleIsTheRepl() {
        let p = parser(["python", "-m", "aioconsole"])
        XCTAssertTrue(p.repl)
        XCTAssertNil(p.module)
        XCTAssertNil(p.escapedModule)
    }

    func testCompoundAioconsoleIsTheRepl() {
        let p = parser(["python", "-maioconsole"])
        XCTAssertTrue(p.repl)
        XCTAssertNil(p.module)
    }

    func testAioconsoleWithNoReadlineAndBannerIsTheRepl() {
        let p = parser(["python", "-m", "aioconsole", "--no-readline", "--banner=hello"])
        XCTAssertTrue(p.repl)
        XCTAssertNil(p.module)
    }

    func testAioconsoleWithPromptControlIsTheRepl() {
        let p = parser(["python", "-m", "aioconsole", "--no-readline", "--prompt-control", "--banner="])
        XCTAssertTrue(p.repl)
        XCTAssertNil(p.module)
    }

    func testAioconsoleWithoutBannerIsAModule() {
        let p = parser(["python", "-m", "aioconsole", "--no-readline", "banner"])
        XCTAssertFalse(p.repl)
        XCTAssertEqual(p.module, "aioconsole --no-readline banner")
    }

    func testAioconsoleWithTwoArgumentsIsAModule() {
        let p = parser(["python", "-m", "aioconsole", "--no-readline"])
        XCTAssertFalse(p.repl)
        XCTAssertEqual(p.module, "aioconsole --no-readline")
    }

    func testAioconsoleWithPromptControlInTheWrongPlaceIsAModule() {
        let p = parser(["python", "-m", "aioconsole", "--prompt-control", "--no-readline", "--banner="])
        XCTAssertFalse(p.repl)
        XCTAssertEqual(p.module, "aioconsole --prompt-control --no-readline --banner=")
    }

    func testOtherModuleIsNotTheRepl() {
        let p = parser(["python", "-m", "other"])
        XCTAssertFalse(p.repl)
        XCTAssertEqual(p.module, "other")
    }

    // MARK: - Escaping

    func testEscapedModuleEscapesEachArgumentAndJoinsWithSpaces() {
        let p = parser(["python", "-m", "my mod", "a(b)", "c\nd"])
        XCTAssertEqual(p.module, "my mod a(b) c\nd")
        XCTAssertEqual(p.escapedModule, "my\\ mod a\\(b\\) c\\\nd")
    }

    func testEscapedScript() {
        let p = parser(["python", "my script.py"])
        XCTAssertEqual(p.script, "my script.py")
        XCTAssertEqual(p.escapedScript, "my\\ script.py")
    }

    func testEscapedScriptEscapesNewlines() {
        let p = parser(["python", "a\r\nb"])
        XCTAssertEqual(p.escapedScript, "a\\\r\\\nb")
    }

    func testEscapedStatement() {
        let p = parser(["python", "-c", "print('hi');x=1"])
        XCTAssertEqual(p.statement, "print('hi');x=1")
        XCTAssertEqual(p.escapedStatement, "print\\(\\'hi\\'\\)\\;x\\=1")
    }

    func testEscapedFullPythonPath() {
        let p = parser(["/Applications/My Python/python3", "script"])
        XCTAssertEqual(p.escapedFullPythonPath, "/Applications/My\\ Python/python3")
    }

    func testEscapedValuesAreNilWhenAbsent() {
        let p = parser(["python"])
        XCTAssertNil(p.escapedScript)
        XCTAssertNil(p.escapedModule)
        XCTAssertNil(p.escapedStatement)
    }

    // MARK: - Key-value coding

    // The class is an NSObject subclass whose properties are read by key in the tests above; this
    // checks that every property answers its key.
    func testEveryPropertyAnswersKeyValueCoding() {
        let p = parser(["/bin/py thon", "-m", "aioconsole"])
        XCTAssertEqual(p.value(forKey: "args") as? [String], ["-m", "aioconsole"])
        XCTAssertEqual(p.value(forKey: "fullPythonPath") as? String, "/bin/py thon")
        XCTAssertEqual(p.value(forKey: "escapedFullPythonPath") as? String, "/bin/py\\ thon")
        XCTAssertEqual(p.value(forKey: "repl") as? Bool, true)
        XCTAssertNil(p.value(forKey: "escapedScript"))
        XCTAssertNil(p.value(forKey: "escapedModule"))
        XCTAssertNil(p.value(forKey: "escapedStatement"))
    }
}
