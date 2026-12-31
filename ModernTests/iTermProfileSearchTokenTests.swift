//
//  iTermProfileSearchTokenTests.swift
//  ModernTests
//
//  Characterizes iTermProfileSearchToken, one term of the profile and
//  snippet search fields: how a phrase is parsed (negation, operators,
//  quotation marks, the ^ and $ anchors and the legacy *), which words it
//  matches, and the range of the match, counted in UTF-16 units of the
//  words joined by single spaces.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermProfileSearchTokenTests: XCTestCase {
    private let tagAndName = ["tag:", "name:"]

    private func token(_ phrase: String, _ operators: [String]? = nil) -> iTermProfileSearchToken {
        return iTermProfileSearchToken(phrase: phrase, operators: operators ?? tagAndName)
    }

    private func matches(_ token: iTermProfileSearchToken, _ words: [String]) -> Bool {
        return token.matchesAnyWord(inNameWords: words)
    }

    private func assertRange(_ token: iTermProfileSearchToken,
                             _ location: Int,
                             _ length: Int,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        XCTAssertEqual(token.range.location, location, "location", file: file, line: line)
        XCTAssertEqual(token.range.length, length, "length", file: file, line: line)
    }

    // MARK: - initWithPhrase:

    func testDefaultPhraseOperatorsAreTagNameAndCommand() {
        XCTAssertEqual(iTermProfileSearchToken(phrase: "command:ls").operator, "command:")
        XCTAssertEqual(iTermProfileSearchToken(phrase: "name:x").operator, "name:")
        XCTAssertEqual(iTermProfileSearchToken(phrase: "tag:x").operator, "tag:")
        XCTAssertNil(iTermProfileSearchToken(phrase: "title:x").operator)
        XCTAssertTrue(iTermProfileSearchToken(phrase: "tag:x").isTag)
        XCTAssertFalse(iTermProfileSearchToken(phrase: "x").negated)
        XCTAssertTrue(iTermProfileSearchToken(phrase: "-command:ls").negated)
    }

    // MARK: - initWithPhrase:operators:, negation

    func testLeadingMinusNegatesAndIsRemoved() {
        let negated = token("-foo")
        XCTAssertTrue(negated.negated)
        XCTAssertNil(negated.operator)
        XCTAssertTrue(matches(negated, ["foo"]))
        assertRange(negated, 0, 3)

        XCTAssertFalse(token("foo").negated)
        XCTAssertFalse(token("f-oo").negated)

        // Only one minus is removed.
        let doubled = token("--foo")
        XCTAssertTrue(doubled.negated)
        XCTAssertTrue(matches(doubled, ["x-foo"]))
        XCTAssertFalse(matches(doubled, ["foo"]))

        // A minus alone leaves an empty term, which matches anything.
        let bare = token("-")
        XCTAssertTrue(bare.negated)
        XCTAssertTrue(matches(bare, ["anything"]))

        // Non-ASCII text after the minus.
        let emoji = token("-😀")
        XCTAssertTrue(emoji.negated)
        XCTAssertTrue(matches(emoji, ["a😀"]))
        assertRange(emoji, 1, 2)
    }

    // The prefix tests on the caller's own string follow Swift's rules when
    // a Swift caller passes a Swift-native string: a minus or an operator
    // followed by a combining mark is then not a prefix, because the mark
    // joins the character before it. A string cut from it is tested
    // literally, by UTF-16 units.
    func testCombiningMarkAfterSyntaxFromSwift() {
        let native = token("-\u{301}foo")
        XCTAssertFalse(native.negated)
        XCTAssertTrue(matches(native, ["-\u{301}foo"]))
        XCTAssertFalse(matches(native, ["foo"]))

        let nativeOperator = token("name:\u{301}x")
        XCTAssertNil(nativeOperator.operator)
        XCTAssertTrue(matches(nativeOperator, ["name:\u{301}x"]))

        let cutOperator = token("-name:\u{301}x")
        XCTAssertTrue(cutOperator.negated)
        XCTAssertEqual(cutOperator.operator, "name:")
        XCTAssertTrue(matches(cutOperator, ["\u{301}x"]))
    }

    // ProfileModel makes each term from a string Foundation built, whose
    // prefix tests compare UTF-16 units literally, so a minus or an
    // operator followed by a combining mark is recognized.
    func testCombiningMarkAfterSyntaxFromObjectiveC() throws {
        func highlighted(name: String, filter: String) throws -> [NSRange] {
            let result = try XCTUnwrap(ProfileModel.attributedString(forName: name,
                                                                    highlightingMatchesForFilter: filter,
                                                                    defaultAttributes: [:],
                                                                    highlightedAttributes: [NSAttributedString.Key.underlineStyle: 1]))
            var ranges = [NSRange]()
            result.enumerateAttribute(.underlineStyle,
                                      in: NSRange(location: 0, length: result.length)) { value, range, _ in
                if value != nil {
                    ranges.append(range)
                }
            }
            return ranges
        }
        // A plain term is highlighted.
        XCTAssertEqual(try highlighted(name: "😀 \u{301}x", filter: "\u{301}x"),
                       [NSRange(location: 3, length: 2)])
        // The minus negates, so nothing is highlighted. A term
        // "-\u{301}foo" that was not negated would match all five units.
        XCTAssertEqual(try highlighted(name: "-\u{301}foo", filter: "-\u{301}foo"), [])
        // The operator is recognized and removed.
        XCTAssertEqual(try highlighted(name: "\u{301}x", filter: "name:\u{301}x"),
                       [NSRange(location: 0, length: 2)])
    }

    // MARK: - initWithPhrase:operators:, operators

    func testOperatorIsRecognizedAtTheStartAndRemoved() {
        let name = token("name:foo")
        XCTAssertEqual(name.operator, "name:")
        XCTAssertFalse(name.isTag)
        XCTAssertTrue(matches(name, ["foo"]))
        assertRange(name, 0, 3)
        XCTAssertTrue(matches(name, ["name:foo"]))
        assertRange(name, 5, 3)

        // An operator that is not in the list is ordinary text.
        let title = token("title:foo")
        XCTAssertNil(title.operator)
        XCTAssertTrue(matches(title, ["title:foo"]))
        XCTAssertFalse(matches(title, ["foo"]))

        // The first operator in the list that is a prefix wins.
        let first = token("name:x", ["na", "name:"])
        XCTAssertEqual(first.operator, "na")
        XCTAssertTrue(matches(first, ["me:x"]))

        // An operator after a minus is recognized; one after other text is not.
        let negatedTag = token("-tag:foo")
        XCTAssertTrue(negatedTag.negated)
        XCTAssertEqual(negatedTag.operator, "tag:")
        XCTAssertTrue(negatedTag.isTag)
        XCTAssertNil(token("xname:foo").operator)

        // The operator test is case-sensitive.
        XCTAssertNil(token("NAME:foo").operator)

        // An operator alone leaves an empty term.
        let empty = token("name:")
        XCTAssertEqual(empty.operator, "name:")
        XCTAssertTrue(matches(empty, ["anything"]))

        // Quotation marks after an operator are not removed, because the
        // quotation test looks at the phrase before the operator is removed.
        let quotedAfterOperator = token("name:\"foo\"")
        XCTAssertEqual(quotedAfterOperator.operator, "name:")
        XCTAssertTrue(matches(quotedAfterOperator, ["\"foo\""]))
        XCTAssertFalse(matches(quotedAfterOperator, ["foo"]))
    }

    // MARK: - initWithPhrase:operators:, quotation marks

    func testQuotedPhraseLosesItsQuotationMarks() {
        let quoted = token("\"two words\"")
        XCTAssertNil(quoted.operator)
        XCTAssertTrue(matches(quoted, ["one", "two", "words"]))
        assertRange(quoted, 4, 9)

        // An operator inside the quotation marks is ordinary text.
        let quotedOperator = token("\"tag:foo\"")
        XCTAssertNil(quotedOperator.operator)
        XCTAssertFalse(quotedOperator.isTag)
        XCTAssertTrue(matches(quotedOperator, ["tag:foo"]))

        // A negated quoted phrase.
        let negatedQuoted = token("-\"a b\"")
        XCTAssertTrue(negatedQuoted.negated)
        XCTAssertTrue(matches(negatedQuoted, ["a", "b"]))

        // Two quotation marks leave an empty term, which matches anything.
        XCTAssertTrue(matches(token("\"\""), ["x"]))

        // A single quotation mark is not removed.
        let single = token("\"")
        XCTAssertTrue(matches(single, ["a\"b"]))
        assertRange(single, 1, 1)

        // A quotation mark at only one end is not removed.
        XCTAssertTrue(matches(token("\"foo"), ["\"foo"]))
        XCTAssertFalse(matches(token("\"foo"), ["foo"]))

        // Non-ASCII text inside the quotation marks.
        let emoji = token("\"😀 é\"")
        XCTAssertTrue(matches(emoji, ["x", "😀", "é"]))
        assertRange(emoji, 2, 4)
    }

    // MARK: - initWithPhrase:operators:, splitting into words

    func testPhraseWithSpacesMatchesConsecutiveWords() {
        let twoWords = token("two words")
        XCTAssertTrue(matches(twoWords, ["one", "two", "words"]))
        assertRange(twoWords, 4, 9)
        XCTAssertFalse(matches(twoWords, ["two", "x", "words"]))
        XCTAssertFalse(matches(twoWords, ["two"]))

        // Each word of the window may match part of a word at its edges.
        XCTAssertTrue(matches(twoWords, ["xtwo", "wordsy"]))
        assertRange(twoWords, 1, 9)
    }

    // A space splits the term even where it begins or ends a larger
    // character: a space followed by U+200D, or U+0600, which joins the
    // character after it, followed by a space.
    func testEverySpaceSplitsAPhraseFromSwift() {
        let joiner = token("a \u{200D}b")
        XCTAssertTrue(matches(joiner, ["a", "\u{200D}b"]))
        assertRange(joiner, 0, 4)
        XCTAssertFalse(matches(joiner, ["a \u{200D}b"]))

        let prepend = token("a\u{0600} b")
        XCTAssertTrue(matches(prepend, ["x", "a\u{0600}", "b"]))
        assertRange(prepend, 2, 4)
    }

    func testEverySpaceSplitsATag() {
        let joiner = iTermProfileSearchToken(tag: "a \u{200D}b")
        XCTAssertTrue(joiner.matchesAnyWord(inTagWords: ["a", "\u{200D}b"]))
        assertRange(joiner, 0, 4)
        XCTAssertFalse(joiner.matchesAnyWord(inTagWords: ["a \u{200D}b"]))

        let prepend = iTermProfileSearchToken(tag: "a\u{0600} b")
        XCTAssertTrue(prepend.matchesAnyWord(inTagWords: ["a\u{0600}", "b"]))
        assertRange(prepend, 0, 4)
    }

    // MARK: - initWithPhrase:operators:, anchors

    func testCaretAnchorsTheMatchToTheStartOfAWord() {
        let anchored = token("^foo")
        XCTAssertTrue(matches(anchored, ["foo"]))
        XCTAssertTrue(matches(anchored, ["x", "foobar"]))
        assertRange(anchored, 2, 3)
        XCTAssertFalse(matches(anchored, ["afoo"]))

        let unanchored = token("foo")
        XCTAssertTrue(matches(unanchored, ["afoo"]))
        assertRange(unanchored, 1, 3)

        // A caret after an operator anchors too.
        let afterOperator = token("name:^foo")
        XCTAssertEqual(afterOperator.operator, "name:")
        XCTAssertFalse(matches(afterOperator, ["afoo"]))
        XCTAssertTrue(matches(afterOperator, ["foox"]))

        // A caret inside quotation marks anchors too.
        XCTAssertFalse(matches(token("\"^a b\""), ["xa", "b"]))
        XCTAssertTrue(matches(token("\"^a b\""), ["a", "b"]))
    }

    func testLegacyStarIsRemovedAndDoesNotAnchor() {
        let star = token("*foo")
        XCTAssertTrue(matches(star, ["foo"]))
        XCTAssertTrue(matches(star, ["afoo"]))
        assertRange(star, 1, 3)

        // Only one of the two prefixes is removed.
        let caretStar = token("^*foo")
        XCTAssertTrue(matches(caretStar, ["*foo"]))
        XCTAssertFalse(matches(caretStar, ["x*foo"]))
        let starCaret = token("*^foo")
        XCTAssertTrue(matches(starCaret, ["x^foo"]))
        XCTAssertFalse(matches(starCaret, ["foo"]))
    }

    func testDollarAnchorsTheMatchToTheEndOfAWord() {
        let anchored = token("foo$")
        XCTAssertTrue(matches(anchored, ["foo"]))
        XCTAssertTrue(matches(anchored, ["x", "afoo"]))
        assertRange(anchored, 3, 3)
        XCTAssertFalse(matches(anchored, ["foobar"]))

        // Only the first occurrence in a word is tried, so a word that ends
        // with the term after an earlier occurrence does not match.
        XCTAssertFalse(matches(anchored, ["foofoo"]))

        // Both anchors make a whole-word match, case-insensitively.
        let both = token("^foo$")
        XCTAssertTrue(matches(both, ["bar", "FOO"]))
        assertRange(both, 4, 3)
        XCTAssertFalse(matches(both, ["afoo"]))
        XCTAssertFalse(matches(both, ["fooa"]))

        // A dollar alone leaves an empty term.
        XCTAssertTrue(matches(token("$"), ["x"]))
    }

    // MARK: - matchesAnyWordInWords: (through the public methods)

    func testMatchIsCaseInsensitiveButNotDiacriticInsensitive() {
        let upper = token("FOO")
        XCTAssertTrue(matches(upper, ["xfoo"]))
        assertRange(upper, 1, 3)
        XCTAssertTrue(matches(token("é"), ["É"]))
        XCTAssertFalse(matches(token("cafe"), ["café"]))

        // Precomposed and decomposed forms match each other; the range is in
        // the UTF-16 units of the word.
        let precomposed = token("café")
        XCTAssertTrue(matches(precomposed, ["cafe\u{301}"]))
        assertRange(precomposed, 0, 5)
        let decomposed = token("cafe\u{301}")
        XCTAssertTrue(matches(decomposed, ["xcafé"]))
        assertRange(decomposed, 1, 4)
    }

    func testRangeCountsUTF16UnitsOfEarlierWordsAndSpaces() {
        let foo = token("foo")
        XCTAssertTrue(matches(foo, ["😀", "e\u{301}", "foo"]))
        // Two units for the emoji, one space, two units for e and its
        // combining mark, one space.
        assertRange(foo, 6, 3)

        let emoji = token("😀")
        XCTAssertTrue(matches(emoji, ["ab", "c😀d"]))
        assertRange(emoji, 4, 2)

        let flag = token("🇯🇵")
        XCTAssertTrue(matches(flag, ["x🇯🇵"]))
        assertRange(flag, 1, 4)

        // An empty word still counts its separating space.
        XCTAssertTrue(matches(foo, ["", "foo"]))
        assertRange(foo, 1, 3)
    }

    func testRangeIsLeftFromTheLastAttempt() {
        let foo = token("foo")
        // Before any match the range is empty at zero.
        assertRange(foo, 0, 0)

        // A failed search leaves the range at NSNotFound.
        XCTAssertFalse(matches(foo, ["bar"]))
        assertRange(foo, NSNotFound, 0)

        // A match found but rejected by the end anchor keeps its length.
        let anchored = token("foo$")
        XCTAssertFalse(matches(anchored, ["foobar"]))
        assertRange(anchored, NSNotFound, 3)

        // Fewer words than the term has tries nothing and changes nothing.
        let twoWords = token("a b")
        XCTAssertTrue(matches(twoWords, ["a", "b"]))
        assertRange(twoWords, 0, 3)
        XCTAssertFalse(matches(twoWords, ["a"]))
        assertRange(twoWords, 0, 3)
        XCTAssertFalse(matches(twoWords, []))
        assertRange(twoWords, 0, 3)

        // An empty term matches without searching and changes nothing.
        let empty = token("")
        XCTAssertTrue(matches(empty, ["x"]))
        assertRange(empty, 0, 0)
    }

    func testEmptyTermMatchesEvenNoWords() {
        XCTAssertTrue(matches(token(""), []))
        XCTAssertTrue(token("").matchesAnyWord(inNameWords: nil))
        XCTAssertTrue(token("").matchesAnyWord(inTagWords: []))
        XCTAssertTrue(token("\"\"").matchesAnyWord(in: [], operator: "x:"))
        XCTAssertFalse(token("foo").matchesAnyWord(inNameWords: nil))
        XCTAssertFalse(matches(token("foo"), []))
        // A term of one space is two empty words, which is not empty when
        // joined again.
        XCTAssertFalse(matches(token(" "), ["a"]))
        XCTAssertTrue(matches(token(" "), ["a", "b"]))
        assertRange(token(" "), 0, 0)
    }

    // MARK: - matchesAnyWordIn:operator:

    func testMatchesAnyWordInWordsWithOperator() {
        let name = token("name:foo")
        XCTAssertFalse(name.matchesAnyWord(in: ["foo"], operator: "command:"))
        XCTAssertTrue(name.matchesAnyWord(in: ["foo"], operator: "name:"))
        assertRange(name, 0, 3)
        XCTAssertFalse(name.matchesAnyWord(in: ["bar"], operator: "name:"))

        // A term with no operator matches under any operator.
        let plain = token("foo")
        XCTAssertTrue(plain.matchesAnyWord(in: ["xfoo"], operator: "command:"))
        assertRange(plain, 1, 3)

        // A tag term matches under the tag operator too.
        XCTAssertTrue(token("tag:foo").matchesAnyWord(in: ["foo"], operator: "tag:"))
        XCTAssertFalse(token("tag:foo").matchesAnyWord(in: ["foo"], operator: "name:"))
    }

    // MARK: - matchesAnyWordInNameWords:

    func testNameWordsMatchTermsWithoutAnOperatorOrWithANonTagOperator() {
        XCTAssertTrue(token("foo").matchesAnyWord(inNameWords: ["foo"]))
        XCTAssertTrue(token("name:foo").matchesAnyWord(inNameWords: ["foo"]))
        XCTAssertTrue(iTermProfileSearchToken(phrase: "command:foo").matchesAnyWord(inNameWords: ["foo"]))
        XCTAssertFalse(token("tag:foo").matchesAnyWord(inNameWords: ["foo"]))
        XCTAssertFalse(iTermProfileSearchToken(tag: "foo").matchesAnyWord(inNameWords: ["foo"]))
    }

    // MARK: - matchesAnyWordInTagWords:

    func testTagWordsMatchTermsWithoutAnOperatorOrWithTheTagOperator() {
        XCTAssertTrue(token("tag:foo").matchesAnyWord(inTagWords: ["foo"]))
        XCTAssertTrue(token("foo").matchesAnyWord(inTagWords: ["foo"]))
        XCTAssertFalse(token("name:foo").matchesAnyWord(inTagWords: ["foo"]))
        XCTAssertFalse(iTermProfileSearchToken(phrase: "command:foo").matchesAnyWord(inTagWords: ["foo"]))

        // An operator missing from the list is ordinary text, so the term
        // has no operator.
        let unlisted = token("name:foo", ["tag:"])
        XCTAssertTrue(unlisted.matchesAnyWord(inTagWords: ["name:foo"]))
        XCTAssertTrue(unlisted.matchesAnyWord(inNameWords: ["name:foo"]))
    }

    // MARK: - initWithTag: and initWithTag:operators:

    func testTagTermIsTakenLiterallyWithTheTagOperator() {
        for tag in [iTermProfileSearchToken(tag: "-^foo$"),
                    iTermProfileSearchToken(tag: "-^foo$", operators: []),
                    iTermProfileSearchToken(tag: "-^foo$", operators: ["tag:", "name:", "command:"])] {
            XCTAssertEqual(tag.operator, "tag:")
            XCTAssertTrue(tag.isTag)
            XCTAssertFalse(tag.negated)
            XCTAssertTrue(tag.matchesAnyWord(inTagWords: ["x-^foo$y"]))
            assertRange(tag, 1, 6)
            XCTAssertFalse(tag.matchesAnyWord(inTagWords: ["foo"]))
            XCTAssertFalse(tag.matchesAnyWord(inNameWords: ["x-^foo$y"]))
            XCTAssertTrue(tag.matchesAnyWord(in: ["-^FOO$"], operator: "tag:"))
        }
    }

    func testDefaultTagInitKeepsTheTag() {
        let tag = iTermProfileSearchToken(tag: "foo")
        XCTAssertTrue(tag.matchesAnyWord(inTagWords: ["foo"]))
        assertRange(tag, 0, 3)
        XCTAssertFalse(tag.matchesAnyWord(inTagWords: ["fo"]))
    }

    func testTagWithSpacesMatchesConsecutiveWords() {
        let tag = iTermProfileSearchToken(tag: "two words")
        XCTAssertTrue(tag.matchesAnyWord(inTagWords: ["one", "two", "words"]))
        assertRange(tag, 4, 9)
        XCTAssertFalse(tag.matchesAnyWord(inTagWords: ["two words"]))

        let emoji = iTermProfileSearchToken(tag: "😀 é")
        XCTAssertTrue(emoji.matchesAnyWord(inTagWords: ["😀", "é"]))
        assertRange(emoji, 0, 4)
    }

    // MARK: - isTag

    func testIsTag() {
        XCTAssertTrue(token("tag:foo").isTag)
        XCTAssertTrue(token("-tag:foo").isTag)
        XCTAssertFalse(token("name:foo").isTag)
        XCTAssertFalse(token("foo").isTag)
        XCTAssertFalse(token("tag:foo", ["name:"]).isTag)
        XCTAssertTrue(iTermProfileSearchToken(tag: "foo").isTag)
    }
}
