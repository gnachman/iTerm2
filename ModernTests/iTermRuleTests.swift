//
//  iTermRuleTests.swift
//  iTerm2
//
//  Characterization tests of iTermRule, the parsed form of an automatic
//  profile switching rule. Users type these rules by hand, so the tests cover
//  odd inputs: empty parts, repeated delimiters, wildcards, non-ASCII text
//  and combining marks next to delimiters.
//

import XCTest
@testable import iTerm2SharedARC

// Records the expressions it is asked about and answers with a fixed score.
private final class iTermRuleTestScoreProvider: NSObject, AutomaticProfileSwitchingExpressionScoreProvider {
    var requestedExpressions: [String] = []
    let answer: Double

    init(answer: Double) {
        self.answer = answer
    }

    func score(forExpression expression: String) -> Double {
        requestedExpressions.append(expression)
        return answer
    }
}

final class iTermRuleTests: XCTestCase {
    // Returns a string made by Foundation from UTF-16 code units, like the
    // strings a profile's property list holds. Such a string keeps its
    // Foundation identity when it is passed through Swift, so NSString's
    // -hasPrefix: compares it code unit by code unit.
    private func foundationString(_ string: String) -> String {
        let bytes = string.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
        guard let made = NSString(data: Data(bytes), encoding: String.Encoding.utf16LittleEndian.rawValue) else {
            XCTFail("Foundation could not decode \(string)")
            return string
        }
        return made as String
    }

    // Compares two optional strings code unit by code unit, because Swift's ==
    // would treat precomposed and decomposed forms as equal.
    private func assertSameUnits(_ actual: String?,
                                 _ expected: String?,
                                 _ label: String,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        XCTAssertEqual(actual.map { Array($0.utf16) },
                       expected.map { Array($0.utf16) },
                       "\(label): got \(String(describing: actual)), expected \(String(describing: expected))",
                       file: file,
                       line: line)
    }

    private func assertRule(_ string: String?,
                            username: String? = nil,
                            hostname: String? = nil,
                            path: String? = nil,
                            job: String? = nil,
                            expression: String? = nil,
                            sticky: Bool = false,
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        guard let rule = iTermRule(string: string) else {
            XCTFail("No rule for \(String(describing: string))", file: file, line: line)
            return
        }
        assertSameUnits(rule.username, username, "username", file: file, line: line)
        assertSameUnits(rule.hostname, hostname, "hostname", file: file, line: line)
        assertSameUnits(rule.path, path, "path", file: file, line: line)
        assertSameUnits(rule.job, job, "job", file: file, line: line)
        assertSameUnits(rule.expression, expression, "expression", file: file, line: line)
        XCTAssertEqual(rule.isSticky, sticky, "sticky", file: file, line: line)
    }

    private func score(_ ruleString: String,
                       hostname: String? = nil,
                       username: String? = nil,
                       path: String? = nil,
                       job: String? = nil,
                       commandLine: String? = nil,
                       provider: AutomaticProfileSwitchingExpressionScoreProvider? = nil,
                       file: StaticString = #filePath,
                       line: UInt = #line) -> Double {
        guard let rule = iTermRule(string: ruleString) else {
            XCTFail("No rule for \(ruleString)", file: file, line: line)
            return -1
        }
        return rule.score(forHostname: hostname,
                          username: username,
                          path: path,
                          job: job,
                          commandLine: commandLine,
                          expressionValueProvider: provider)
    }

    // MARK: - Parsing

    func testParseNil() {
        assertRule(nil)
    }

    func testParseEmpty() {
        assertRule("")
    }

    func testParseBangAlone() {
        assertRule("!", sticky: true)
    }

    func testParseDoubleBang() {
        assertRule("!!host", hostname: "!host", sticky: true)
    }

    func testParseExpressionContainingDelimiters() {
        assertRule("{a&b@c:d}", expression: "a&b@c:d")
    }

    func testParseStickyEmptyExpression() {
        assertRule("!{}", expression: "", sticky: true)
    }

    func testParseUnclosedBrace() {
        assertRule("{a", hostname: "{a")
    }

    func testParseBracesBeforeJobAreAHostname() {
        assertRule("{a}&j", hostname: "{a}", job: "j")
    }

    func testParseEmptyJob() {
        assertRule("&", job: "")
    }

    func testParseSecondAmpersandBelongsToJob() {
        assertRule("a&b&c", hostname: "a", job: "b&c")
    }

    func testParseSecondAtSignBelongsToHost() {
        assertRule("u@h@x", username: "u", hostname: "h@x")
    }

    func testParseAtSignAlone() {
        assertRule("@", username: "")
    }

    func testParseEmptyUserWithHost() {
        assertRule("@host", username: "", hostname: "host")
    }

    func testParseEmptyHostBetweenAtSignAndColon() {
        assertRule("u@:/p", username: "u", hostname: "", path: "/p")
    }

    func testParseColonBeforeAtSignDropsHostAndPath() {
        assertRule("foo:bar@baz", username: "foo:bar")
    }

    func testParseHostWithEmptyPath() {
        assertRule("host:", hostname: "host", path: "")
    }

    func testParseEmptyHostBeforeColon() {
        assertRule(":/p", path: "/p")
    }

    func testParseSecondColonBelongsToPath() {
        assertRule("h:p:q", hostname: "h", path: "p:q")
    }

    func testParseAtSignInPath() {
        assertRule("u@h:p@q", username: "u", hostname: "h", path: "p@q")
    }

    func testParsePathRuleKeepsColonsAndAtSigns() {
        assertRule("/a:b@c&j", path: "/a:b@c", job: "j")
    }

    func testParseStickyPath() {
        assertRule("!/p", path: "/p", sticky: true)
    }

    func testParseTildePathIsAHostname() {
        assertRule("~/p", hostname: "~/p")
    }

    func testParseNonASCII() {
        assertRule("ü@höst:/päth&jöb", username: "ü", hostname: "höst", path: "/päth", job: "jöb")
    }

    func testParseCharactersOutsideTheBasicPlane() {
        assertRule("😀@h😀:/p😀&j😀", username: "😀", hostname: "h😀", path: "/p😀", job: "j😀")
    }

    func testParseKeepsDecomposedTextExactly() {
        assertRule(foundationString("cafe\u{301}@ho\u{301}st:/e\u{301}"),
                   username: "cafe\u{301}",
                   hostname: "ho\u{301}st",
                   path: "/e\u{301}")
    }

    // NSString's search does not find an at sign that a combining mark
    // follows, so the whole rule is a hostname.
    func testParseAtSignFollowedByCombiningMark() {
        let rule = foundationString("u@\u{301}host")
        assertRule(rule, hostname: rule)
    }

    func testParseAmpersandFollowedByCombiningMark() {
        let rule = foundationString("h&\u{301}j")
        assertRule(rule, hostname: rule)
    }

    func testParseColonFollowedByCombiningMark() {
        let rule = foundationString("h:\u{301}p")
        assertRule(rule, hostname: rule)
    }

    // A rule read from a profile is a Foundation string, whose -hasPrefix:
    // compares code units, so a combining mark after the ! does not stop the
    // rule from being sticky.
    func testParseBangFollowedByCombiningMarkInFoundationString() {
        assertRule(foundationString("!\u{301}host"), hostname: "\u{301}host", sticky: true)
    }

    // A string made in Swift answers -hasPrefix: by comparing characters, and
    // "!" followed by a combining mark is one character that is not "!".
    func testParseBangFollowedByCombiningMarkInSwiftString() {
        assertRule("!\u{301}host", hostname: "!\u{301}host")
    }

    // MARK: - Description

    func testDescriptionOfFullRule() throws {
        let rule = try XCTUnwrap(iTermRule(string: "u@h:/p&j"))
        XCTAssertEqual(rule.description,
                       String(format: "<iTermRule: %p hostname=h username=u path=/p job=j>", rule))
    }

    func testDescriptionOfEmptyRule() throws {
        let rule = try XCTUnwrap(iTermRule(string: "{x}"))
        XCTAssertEqual(rule.description,
                       String(format: "<iTermRule: %p hostname=(null) username=(null) path=(null) job=(null)>", rule))
    }

    // MARK: - Scoring

    func testScoreExactHost() {
        XCTAssertEqual(score("host", hostname: "host"), 32)
    }

    func testScoreHostMismatch() {
        XCTAssertEqual(score("host", hostname: "other"), 0)
    }

    func testScoreHostWithoutSessionHost() {
        XCTAssertEqual(score("host"), 0)
    }

    func testScoreUser() {
        XCTAssertEqual(score("u@", hostname: "anything", username: "u"), 4)
        XCTAssertEqual(score("u@", hostname: "anything", username: "v"), 0)
        XCTAssertEqual(score("u@", hostname: "anything"), 0)
    }

    func testScoreEmptyUserMatchesOnlyEmptyUser() {
        XCTAssertEqual(score("@", username: ""), 4)
        XCTAssertEqual(score("@", username: "x"), 0)
    }

    func testScoreExactPath() {
        XCTAssertEqual(score("/p", path: "/p"), 2)
        XCTAssertEqual(score("/p", path: "/p/"), 0)
        XCTAssertEqual(score("/p"), 0)
    }

    func testScoreJob() {
        XCTAssertEqual(score("&vim", job: "vim"), 8)
        XCTAssertEqual(score("&vim", job: "zsh", commandLine: "vim"), 8)
        XCTAssertEqual(score("&vim", job: "zsh", commandLine: "vim x"), 0)
        XCTAssertEqual(score("&vim*", job: "zsh", commandLine: "vim x"), 8)
        XCTAssertEqual(score("&vim", job: "VIM"), 0)
        XCTAssertEqual(score("&vim"), 0)
    }

    func testScoreAllParts() {
        XCTAssertEqual(score("u@h:/p&j", hostname: "h", username: "u", path: "/p", job: "j"), 46)
        XCTAssertEqual(score("u@h:/p&j", hostname: "h", username: "x", path: "/p", job: "j"), 0)
        XCTAssertEqual(score("u@h:/p&j", hostname: "h", username: "u", path: "/q", job: "j"), 0)
    }

    func testScoreExpressionAsksTheProvider() {
        let provider = iTermRuleTestScoreProvider(answer: 7.5)
        XCTAssertEqual(score("{x}", hostname: "h", provider: provider), 7.5)
        XCTAssertEqual(provider.requestedExpressions, ["x"])
        XCTAssertEqual(score("{x}", hostname: "h"), 0)
    }

    // A decomposed host is not the same text as a precomposed rule, so the
    // rule matches only as a case-insensitive pattern, which treats them as
    // equivalent.
    func testScoreDecomposedHostIsNotAnExactMatch() {
        XCTAssertEqual(score(foundationString("caf\u{e9}"), hostname: foundationString("cafe\u{301}")),
                       16 * (1 + 4.0 / 5.0),
                       accuracy: 1e-9)
    }

    func testScoreDecomposedPathIsNotAnExactMatch() {
        XCTAssertEqual(score(foundationString("/caf\u{e9}"), path: foundationString("/cafe\u{301}")),
                       5.0 / 6.0,
                       accuracy: 1e-9)
    }

    // MARK: - The catch-all rule

    func testScoreStarAloneIsACatchAll() {
        XCTAssertEqual(score("*", hostname: "anything"), 1)
        XCTAssertEqual(score("*"), 1)
    }

    func testScoreStarWithUserIsNotACatchAll() {
        XCTAssertEqual(score("u@*", hostname: "anything", username: "u"), 4)
    }

    func testScoreStarWithPathIsNotACatchAll() {
        XCTAssertEqual(score("*:/p", hostname: "anything", path: "/p"), 2)
    }

    func testScoreStarWithJobIsNotACatchAll() {
        XCTAssertEqual(score("*&vim", hostname: "anything", job: "vim"), 8)
    }

    // MARK: - Partial matches, whose score grows with the pattern's length

    func testScoreCaseInsensitiveHost() {
        XCTAssertEqual(score("HOST", hostname: "host"), 16 * (1 + 4.0 / 5.0), accuracy: 1e-9)
    }

    func testScoreWildcardHost() {
        XCTAssertEqual(score("h*", hostname: "host"), 16 * (1 + 2.0 / 3.0), accuracy: 1e-9)
    }

    func testScoreWildcardHostThatMatchesLiterally() {
        XCTAssertEqual(score("h*st", hostname: "h*st"), 16 * (1 + 4.0 / 5.0), accuracy: 1e-9)
    }

    // The pattern's length is counted in UTF-16 code units: "😀*" is 3.
    func testScoreWildcardHostLengthCountsUTF16() {
        XCTAssertEqual(score("😀*", hostname: "😀x"), 16 * (1 + 3.0 / 4.0), accuracy: 1e-9)
    }

    func testScoreWildcardPath() {
        XCTAssertEqual(score("/p/*", path: "/p"), 4.0 / 5.0, accuracy: 1e-9)
        XCTAssertEqual(score("/p/*", path: "/p/q"), 4.0 / 5.0, accuracy: 1e-9)
        XCTAssertEqual(score("/p/*", path: "/r"), 0)
        XCTAssertEqual(score("/p/*"), 0)
    }

    // "/😀*" is 4 UTF-16 code units.
    func testScoreWildcardPathLengthCountsUTF16() {
        XCTAssertEqual(score("/😀*", path: "/😀x"), 4.0 / 5.0, accuracy: 1e-9)
    }
}
