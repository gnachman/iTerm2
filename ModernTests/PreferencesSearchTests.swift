//
//  PreferencesSearchTests.swift
//  ModernTests
//
//  Ported from iTerm2XCTests/iTermPreferencesSearchTests.m. Covers document tokenization and
//  querying in iTermPreferencesSearchEngine.
//

import XCTest
@testable import iTerm2SharedARC

final class PreferencesSearchTests: XCTestCase {
    private var engine: iTermPreferencesSearchEngine!

    override func setUp() {
        super.setUp()
        // Fixed, so the tests don’t depend on the language of the machine running them.
        engine = Self.makeEngine("en")
    }

    override func tearDown() {
        engine = nil
        super.tearDown()
    }

    /// An engine that stems as for `localization`, or doesn't stem when it's nil.
    private static func makeEngine(_ localization: String?) -> iTermPreferencesSearchEngine {
        return iTermPreferencesSearchEngine(stemmer: localization.flatMap { PreferencesSearchStemmer(localization: $0) })
    }

    private func document(_ displayName: String,
                          identifier: String,
                          keywordPhrases: [String] = [],
                          profileTypes: ProfileType = .all) -> iTermPreferencesSearchDocument {
        return iTermPreferencesSearchDocument(displayName: displayName,
                                              identifier: identifier,
                                              keywordPhrases: keywordPhrases,
                                              profileTypes: profileTypes)
    }

    private func index(_ documents: iTermPreferencesSearchDocument...) {
        for document in documents {
            engine.addDocument(toIndex: document)
        }
    }

    private func matches(_ query: String) -> [iTermPreferencesSearchDocument] {
        return engine.documents(matchingQuery: query, allowedProfileTypes: .all)
    }

    private func identifiersMatching(_ query: String) -> Set<String> {
        return Set(matches(query).map { $0.identifier })
    }

    private func identifiersInOrder(_ query: String,
                                    allowedProfileTypes: ProfileType = .all) -> [String] {
        return engine.documents(matchingQuery: query,
                                allowedProfileTypes: allowedProfileTypes).map { $0.identifier }
    }

    func testDocumentTokenization() {
        let doc = document("foo bar",
                           identifier: "id1",
                           keywordPhrases: ["lorem ipsum dolor", "sit amet"])
        let expected = ["foo", "bar", "lorem", "ipsum", "dolor", "sit", "amet"].sorted()
        XCTAssertEqual(doc.allKeywords.sorted(), expected)
    }

    func testSimple() {
        let doc1 = document("1", identifier: "id1")
        let doc2 = document("2", identifier: "id2")
        index(doc1, doc2)

        XCTAssertEqual(matches("1"), [doc1])
    }

    func testMultiword() {
        index(document("foo bar", identifier: "id1"),
              document("bar baz foo", identifier: "id2"),
              document("baz foo", identifier: "id3"))

        XCTAssertEqual(identifiersMatching("bar foo"), ["id1", "id2"])
    }

    func testPrefixMatches_SingleLetterMatchesEveryWordStartingWithIt() {
        index(document("aa ab ba", identifier: "id1"),
              document("a", identifier: "id2"),
              document("abc", identifier: "id3"))

        XCTAssertEqual(identifiersMatching("a"), ["id1", "id2", "id3"])
    }

    func testPrefixMatches_EveryQueryTokenMustMatch() {
        index(document("aa ab ba", identifier: "id1"),
              document("a", identifier: "id2"),
              document("abc", identifier: "id3"))

        XCTAssertEqual(identifiersMatching("a b"), ["id1"])
    }

    func testPrefixMatches_LongerPrefix() {
        index(document("aa ab ba", identifier: "id1"),
              document("a", identifier: "id2"),
              document("abc", identifier: "id3"))

        XCTAssertEqual(identifiersMatching("ab"), ["id1", "id3"])
    }

    func testDocumentWithKey() {
        let doc1 = document("one", identifier: "id1")
        let doc2 = document("two", identifier: "id2")
        index(doc1, doc2)

        XCTAssertEqual(engine.document(withKey: "id2"), doc2)
        XCTAssertNil(engine.document(withKey: "id3"))
    }

    // MARK: - Queries with no words

    // A query with no words, only spaces or punctuation, gives no results. Such queries are
    // common: clearing the search field sends an empty one. The documents' names and keywords
    // hold punctuation too, in which Foundation's word enumeration finds no word. (It does
    // return a space or a hyphen as a word in some contexts, such as "? -", so those queries
    // are avoided here.)
    private func indexDocumentsForQueriesWithNoWords() {
        index(document("Alpha?", identifier: "alpha"),
              document("Beta...", identifier: "beta", keywordPhrases: ["!?"]))
    }

    func testEmptyQueryFindsNothing() {
        indexDocumentsForQueriesWithNoWords()

        XCTAssertEqual(identifiersInOrder(""), [])
    }

    func testQueryOfSpacesFindsNothing() {
        indexDocumentsForQueriesWithNoWords()

        XCTAssertEqual(identifiersInOrder("   "), [])
        XCTAssertEqual(identifiersInOrder(" \n\t "), [])
    }

    func testQueryOfPunctuationFindsNothing() {
        indexDocumentsForQueriesWithNoWords()

        XCTAssertEqual(identifiersInOrder("?"), [])
        XCTAssertEqual(identifiersInOrder("-"), [])
        XCTAssertEqual(identifiersInOrder("!?"), [])
        XCTAssertEqual(identifiersInOrder("..."), [])
        XCTAssertEqual(identifiersInOrder("\"\""), [])
        XCTAssertEqual(identifiersInOrder("!?", allowedProfileTypes: .terminal), [])
    }

    // MARK: - Documents

    func testFactoryKeepsTheValuesItIsGiven() {
        let doc = document("Display Name",
                           identifier: "the-identifier",
                           keywordPhrases: ["one two", "three"],
                           profileTypes: .terminal)

        XCTAssertEqual(doc.displayName, "Display Name")
        XCTAssertEqual(doc.identifier, "the-identifier")
        XCTAssertEqual(doc.keywordPhrases, ["one two", "three"])
        XCTAssertEqual(doc.profileTypes, .terminal)
        XCTAssertEqual(doc.queryIndependentScore, 0)

        doc.queryIndependentScore = -1
        XCTAssertEqual(doc.queryIndependentScore, -1)
        doc.ownerIdentifier = "owner"
        XCTAssertEqual(doc.ownerIdentifier, "owner")
    }

    // The initializer leaves the owner unset. Only the classic Settings panel's view controllers
    // give their documents one.
    func testOwnerIdentifierStartsNil() {
        let doc = document("Display Name", identifier: "the-identifier")

        XCTAssertNil(doc.ownerIdentifier)
    }

    func testOwnerIdentifierCanBeSetBackToNil() {
        let doc = document("Display Name", identifier: "the-identifier")
        doc.ownerIdentifier = "owner"

        doc.ownerIdentifier = nil

        XCTAssertNil(doc.ownerIdentifier)
    }

    // Every document takes the next value of one process-wide counter, so documents made one
    // after another have consecutive docids whatever other tests made before.
    func testDocidsAreConsecutive() {
        let first = document("a", identifier: "a")
        let second = document("a", identifier: "a")
        let third = document("b", identifier: "b")

        XCTAssertEqual(second.docid.intValue, first.docid.intValue + 1)
        XCTAssertEqual(third.docid.intValue, second.docid.intValue + 1)
        XCTAssertEqual(String(cString: first.docid.objCType), "q")
    }

    // Two documents are equal only when they are the same document: equality and the hash
    // depend on the docid alone, not on the text.
    func testEqualityAndHashUseOnlyTheDocid() {
        let doc = document("Same", identifier: "same", keywordPhrases: ["words"])
        let twin = document("Same", identifier: "same", keywordPhrases: ["words"])

        XCTAssertTrue(doc.isEqual(doc))
        XCTAssertFalse(doc.isEqual(twin))
        XCTAssertFalse(doc.isEqual(nil))
        XCTAssertFalse(doc.isEqual("same"))
        XCTAssertFalse(doc.isEqual(doc.docid))
        XCTAssertEqual(doc.hash, doc.docid.hash)
        XCTAssertEqual(NSSet(array: [doc, twin, doc]).count, 2)
    }

    func testCopyReturnsTheSameDocument() {
        let doc = document("Copied", identifier: "copied")

        XCTAssertTrue((doc.copy() as AnyObject) === doc)
    }

    // -compare: is in no header, so it is reached the way a sort by selector reaches it. It orders
    // documents by docid, which here is the opposite of their display names' order.
    func testCompareOrdersByDocid() {
        let first = document("c", identifier: "c")
        let second = document("b", identifier: "b")
        let third = document("a", identifier: "a")

        let sorted = ([third, first, second] as NSArray).sortedArray(using: NSSelectorFromString("compare:"))

        XCTAssertEqual(sorted.compactMap { ($0 as? iTermPreferencesSearchDocument)?.identifier },
                       ["c", "b", "a"])
    }

    func testDescription() {
        let doc = document("Shown Name", identifier: "shown-identifier")
        let address = String(UInt(bitPattern: ObjectIdentifier(doc)), radix: 16)

        XCTAssertEqual(doc.description,
                       "<iTermPreferencesSearchDocument: 0x\(address) docid=\(doc.docid) identifier=shown-identifier displayName=Shown Name>")
    }

    // The keywords are the lowercased, diacritic-folded words of each keyword phrase in order,
    // then those of the display name, with repeated words kept.
    func testAllKeywordsListsPhraseWordsThenDisplayNameWords() {
        let doc = document("\u{00C9}diter Color",
                           identifier: "id",
                           keywordPhrases: ["Color Space", "\u{00C9}diter"])

        XCTAssertEqual(doc.allKeywords, ["color", "space", "editer", "editer", "color"])
    }

    // MARK: - Queries

    // "runs" is not a prefix of "running", but its stem "run" is a prefix of the stem of
    // "running", so the document is found through the stem index.
    func testQueryMatchesThroughStems() {
        index(document("Running", identifier: "run"),
              document("Rugby", identifier: "rug"))

        XCTAssertEqual(identifiersInOrder("runs"), ["run"])
        XCTAssertEqual(identifiersInOrder("runn"), ["run"])
        XCTAssertEqual(identifiersInOrder("ru"), ["rug", "run"])
    }

    // Words in straight double quotes must also appear in that order, next to each other and
    // whole, within one phrase of a document: its display name or one of its keyword phrases.
    func testQuotedPhrasesMustAppearContiguouslyInOnePhrase() {
        index(document("Blue Green", identifier: "a"),
              document("Green Blue", identifier: "b"),
              document("Other", identifier: "c", keywordPhrases: ["blue sky green"]))

        XCTAssertEqual(identifiersInOrder("blue green"), ["a", "b", "c"])
        XCTAssertEqual(identifiersInOrder("\"blue green\""), ["a"])
        XCTAssertEqual(identifiersInOrder("\"BLUE Green\""), ["a"])
        XCTAssertEqual(identifiersInOrder("\"green blue\""), ["b"])
        XCTAssertEqual(identifiersInOrder("\"blue gr\""), [])
        XCTAssertEqual(identifiersInOrder("\"sky green\""), ["c"])
        XCTAssertEqual(identifiersInOrder("blue \"sky\""), ["c"])
        XCTAssertEqual(identifiersInOrder("\"blue\" \"green\""), ["a", "b", "c"])
        XCTAssertEqual(identifiersInOrder(" blue \n"), ["a", "b", "c"])
    }

    // A document for browser profiles only is indexed only when browser profiles are allowed,
    // which depends on whether the browser plugin is installed on this computer, so the expected
    // results are computed from the same answer the engine gets.
    func testResultsAreFilteredByProfileType() {
        let browserIndexed = iTermBrowserGateway.browserAllowed(checkIfNo: false)
        index(document("Alpha term", identifier: "term", profileTypes: .terminal),
              document("Alpha both", identifier: "both", profileTypes: .all),
              document("Alpha browser", identifier: "browser", profileTypes: .browser))

        XCTAssertEqual(identifiersInOrder("alpha", allowedProfileTypes: .all),
                       browserIndexed ? ["both", "browser", "term"] : ["both", "term"])
        XCTAssertEqual(identifiersInOrder("alpha", allowedProfileTypes: .terminal),
                       ["both", "term"])
        XCTAssertEqual(identifiersInOrder("alpha", allowedProfileTypes: .browser),
                       browserIndexed ? ["both", "browser"] : ["both"])
        XCTAssertEqual(identifiersInOrder("alpha", allowedProfileTypes: ProfileType(rawValue: 0)),
                       [])
    }

    func testBrowserOnlyDocumentIsIndexedOnlyWhenBrowserProfilesAreAllowed() {
        let browserIndexed = iTermBrowserGateway.browserAllowed(checkIfNo: false)
        let browserOnly = document("Web page", identifier: "browser-only", profileTypes: .browser)
        let both = document("Web page too", identifier: "both", profileTypes: .all)
        index(browserOnly, both)

        XCTAssertEqual(engine.document(withKey: "browser-only"), browserIndexed ? browserOnly : nil)
        XCTAssertEqual(engine.document(withKey: "both"), both)
    }

    // Results are ordered by score, highest first, and then by display name, ignoring case.
    func testResultsAreOrderedByScoreThenDisplayNameIgnoringCase() {
        let scores: [(String, Double)] = [("Banana", 0), ("apple", 0), ("gamma", 1), ("Delta", -1), ("cherry", 0)]
        for (name, score) in scores {
            let doc = document(name, identifier: name, keywordPhrases: ["shared"])
            doc.queryIndependentScore = score
            engine.addDocument(toIndex: doc)
        }

        XCTAssertEqual(identifiersInOrder("shared"), ["gamma", "apple", "Banana", "cherry", "Delta"])
    }

    // MARK: - Documents that share an identifier

    // NSMutableSet.union(_:) takes a Swift Set in Swift, and converting the argument to a Swift
    // Set changes the order in which its members are added, which changes the receiver's
    // enumeration order. Sending -unionSet: keeps the order the engine's own union gives.
    private func union(_ set: NSMutableSet, with other: NSSet) {
        _ = set.perform(NSSelectorFromString("unionSet:"), with: other)
    }

    // The docids of one index entry, built as the engine builds them: a set made with the first
    // document's docid, to which each later document's docid is added in indexing order.
    private func entryDocids(_ documents: [iTermPreferencesSearchDocument]) -> NSMutableSet {
        let set = NSMutableSet(object: documents[0].docid)
        for document in documents.dropFirst() {
            set.add(document.docid)
        }
        return set
    }

    // The document the engine is expected to return for a one-word query that is a prefix of
    // exactly one keyword and one stem, both of which every document in `indexed` has. The
    // engine unions each matching entry's docids into an empty set for the keyword and again
    // for the stem, unions those two into another empty set, copies that set, and keeps the
    // first docid of each identifier in the copy's order. An NSSet's order depends on its
    // members and on the history of its capacity, so the expectation is computed by the same
    // set operations rather than written down.
    private func expectedDocument(identifier: String,
                                  indexed: [iTermPreferencesSearchDocument]) -> iTermPreferencesSearchDocument? {
        let keywordDocids = NSMutableSet()
        union(keywordDocids, with: entryDocids(indexed))
        let stemDocids = NSMutableSet()
        union(stemDocids, with: entryDocids(indexed))
        let combined = NSMutableSet()
        union(combined, with: keywordDocids)
        union(combined, with: stemDocids)
        guard let common = combined.mutableCopy() as? NSMutableSet else {
            return nil
        }
        for case let docid as NSNumber in common.allObjects {
            if let doc = indexed.first(where: { $0.docid == docid }), doc.identifier == identifier {
                return doc
            }
        }
        return nil
    }

    // Several documents can share an identifier (every advanced setting's document does). A
    // query returns one of them, the first in the order of an NSSet of docids. Docids come from a
    // process-wide counter, so the test makes and discards a different number of documents
    // before each round to see the choice at many docid values.
    func testDocumentsSharingAnIdentifierGiveOneResult() {
        for offset in 0..<64 {
            for _ in 0..<offset {
                _ = document("unused", identifier: "unused")
            }
            engine = Self.makeEngine("en")
            let shared = (0..<5).map { _ in document("Zebra", identifier: "shared") }
            let other = document("Zebra crossing", identifier: "other")
            let indexed = shared + [other]
            for doc in indexed {
                engine.addDocument(toIndex: doc)
            }

            let results = matches("zebra")
            let expected = expectedDocument(identifier: "shared", indexed: indexed)

            XCTAssertEqual(results.count, 2, "offset \(offset)")
            XCTAssertEqual(results.first?.docid, expected?.docid, "offset \(offset)")
            XCTAssertEqual(results.last, other, "offset \(offset)")
        }
    }

    // -documentWithKey: returns the first document with the identifier in the order of an
    // NSMutableDictionary keyed by docid and filled in indexing order, computed here by filling
    // such a dictionary the same way.
    func testDocumentWithKeyAmongDocumentsSharingAnIdentifier() {
        for offset in 0..<64 {
            for _ in 0..<offset {
                _ = document("unused", identifier: "unused")
            }
            engine = Self.makeEngine("en")
            let indexed = (0..<5).map { _ in document("Zebra", identifier: "shared") }
                + [document("Zebra crossing", identifier: "other")]
            let reference = NSMutableDictionary()
            for doc in indexed {
                engine.addDocument(toIndex: doc)
                reference.setObject(doc, forKey: doc.docid)
            }
            var expected: iTermPreferencesSearchDocument?
            for (_, value) in reference {
                if let doc = value as? iTermPreferencesSearchDocument, doc.identifier == "shared" {
                    expected = doc
                    break
                }
            }

            XCTAssertNotNil(expected, "offset \(offset)")
            XCTAssertEqual(engine.document(withKey: "shared")?.docid, expected?.docid, "offset \(offset)")
        }
    }

    // MARK: - Canonically equivalent text

    // "が" can be written as one code point (U+304C) or as "か" followed by a combining mark
    // (U+304B U+3099). Normalization composes both into the one code point, so each form finds
    // both, whichever was indexed first.
    func testCanonicallyEquivalentFormsMatchEachOther() {
        let precomposed = "\u{304C}"
        let decomposed = "\u{304B}\u{3099}"
        for precomposedFirst in [true, false] {
            engine = Self.makeEngine("en")
            let pre = document(precomposed, identifier: "pre")
            let dec = document(decomposed, identifier: "dec")
            if precomposedFirst {
                index(pre, dec)
            } else {
                index(dec, pre)
            }

            XCTAssertEqual(identifiersMatching(precomposed), ["pre", "dec"], "precomposed first: \(precomposedFirst)")
            XCTAssertEqual(identifiersMatching(decomposed), ["pre", "dec"], "precomposed first: \(precomposedFirst)")
        }
    }

    // The Hangul syllable "한" (U+D55C) is canonically equivalent to its three jamo
    // (U+1112 U+1161 U+11AB). Normalization composes the jamo into the syllable, so either form
    // finds both. The lone jamo "ᄒ" (U+1112) has no syllable to compose into and is not a
    // prefix of the syllable, so it finds neither.
    func testHangulSyllableAndJamo() {
        let syllable = "\u{D55C}"
        let jamo = "\u{1112}\u{1161}\u{11AB}"
        let initial = "\u{1112}"

        index(document(syllable, identifier: "syllable"),
              document(jamo, identifier: "jamo"))
        XCTAssertEqual(identifiersMatching(initial), [])
        XCTAssertEqual(identifiersMatching(syllable), ["syllable", "jamo"])
        XCTAssertEqual(identifiersMatching(jamo), ["syllable", "jamo"])
    }

    // MARK: - Stemming

    // “running” isn’t a prefix of “run”; only its stem finds the document.
    func testStemmingFindsInflectedWords() {
        engine = Self.makeEngine("en")
        index(document("run", identifier: "id1"))

        XCTAssertEqual(identifiersMatching("running"), ["id1"])
    }

    func testWithoutStemmingOnlyPrefixesMatch() {
        engine = Self.makeEngine(nil)
        index(document("run", identifier: "id1"),
              document("running", identifier: "id2"))

        XCTAssertEqual(identifiersMatching("running"), ["id2"])
        XCTAssertEqual(identifiersMatching("run"), ["id1", "id2"])
    }

    // Each language is stemmed with its own rules: “Farben” isn’t a prefix of “Farbe”.
    func testStemsTheLanguageOfTheLocalization() {
        engine = Self.makeEngine("de")
        index(document("Farbe", identifier: "id1"))
        XCTAssertEqual(identifiersMatching("Farben"), ["id1"])
    }

    // A suffix the stemmer knows only with its accents: stemmed without them, “алгеброй” keeps
    // “ои” and misses “алгебра”.
    func testStemsAccentedQueriesBeforeRemovingAccents() {
        engine = Self.makeEngine("ru")
        index(document("Алгебра", identifier: "id1"))
        XCTAssertEqual(identifiersMatching("алгеброй"), ["id1"])
    }

    // Another form of the word, typed without accents (“беднейшее” as “беднеишее”), finds the
    // document only by the stem of its unaccented words: the accented word stems to “бедн”.
    func testStemsUnaccentedQueries() {
        engine = Self.makeEngine("ru")
        index(document("беднейшей", identifier: "id1"))
        XCTAssertEqual(identifiersMatching("беднеишее"), ["id1"])
    }

    // A word beside unspaced text is stemmed as written too. Stemmed without its accents,
    // “алгеброй” would become “алгебро”, which doesn’t find “алгебра”.
    func testStemsWordsBesideUnspacedTextAsWritten() {
        engine = Self.makeEngine("ru")
        index(document("Алгебра 背景色を変更", identifier: "id1"),
              document("Алгебра", identifier: "id2"))
        XCTAssertEqual(identifiersMatching("алгеброй 背景色"), ["id1"])
    }

    // Quoted phrases are compared word for word, not by stem.
    func testQuotedPhrasesAreNotStemmed() {
        engine = Self.makeEngine("fr")
        index(document("Fenêtres", identifier: "id1"),
              document("Fenêtre", identifier: "id2"))
        XCTAssertEqual(identifiersMatching("\"fenêtres\""), ["id1"])
        XCTAssertEqual(identifiersMatching("fenêtres"), ["id1", "id2"])
    }

    // MARK: - Normalization
    // Users type without the letters their keyboard lacks, so these must match the plain form.

    func testEszettMatchesDoubleS() {
        index(document("Größe", identifier: "id1"))
        XCTAssertEqual(identifiersMatching("grosse"), ["id1"])
    }

    func testLatinLettersWithoutDecompositionsMatchTheirPlainForms() {
        index(document("Włącz", identifier: "pl"),
              document("Cài đặt", identifier: "vi"),
              document("Ayarları", identifier: "tr"),
              document("Øvrige", identifier: "nb"),
              document("Lærred", identifier: "da"))
        XCTAssertEqual(identifiersMatching("wlacz"), ["pl"])
        XCTAssertEqual(identifiersMatching("cai dat"), ["vi"])
        XCTAssertEqual(identifiersMatching("ayarlari"), ["tr"])
        XCTAssertEqual(identifiersMatching("ovrige"), ["nb"])
        XCTAssertEqual(identifiersMatching("laerred"), ["da"])
    }

    func testStraightApostropheMatchesCurlyOne() {
        index(document("Don’t ask again", identifier: "id1"))
        XCTAssertEqual(identifiersMatching("don't"), ["id1"])
    }

    func testFullWidthAndHalfWidthFormsMatch() {
        index(document("Font", identifier: "latin"),
              document("フォント", identifier: "katakana"))
        XCTAssertEqual(identifiersMatching("ｆｏｎｔ"), ["latin"])
        XCTAssertEqual(identifiersMatching("ﾌｫﾝﾄ"), ["katakana"])
    }

    func testNormalizationLeavesOtherScriptsInTheirScript() {
        XCTAssertEqual(("Настройки" as NSString).it_normalized(), "настроики")
        XCTAssertEqual(("Ρυθμίσεις" as NSString).it_normalized(), "ρυθμισεισ")
        XCTAssertEqual(("フォント" as NSString).it_normalized(), "フォント")
        XCTAssertEqual(("字体大小" as NSString).it_normalized(), "字体大小")
    }

    func testFinalSigmaMatchesSigma() {
        XCTAssertEqual(("σοφός" as NSString).it_normalized(), ("ΣΟΦΌΣ" as NSString).it_normalized())
    }

    // MARK: - Scripts written without spaces
    // Word breaks in Chinese, Japanese and Thai depend on the surrounding text: alone, “背景色”
    // splits as 背 + 景色, but in “背景色を変更” as 背景 + 色. So these match anywhere in a run.

    func testUnspacedQueryMatchesWhereverItsWordsFallInTheDocument() {
        index(document("背景色を変更", identifier: "ja"),
              document("青色前景色", identifier: "zh"))
        XCTAssertEqual(identifiersMatching("背景色"), ["ja"])
        XCTAssertEqual(identifiersMatching("前景色"), ["zh"])
    }

    func testUnspacedQueryMatchesInsideARun() {
        index(document("背景色を変更", identifier: "ja"),
              document("การตั้งค่าแบบอักษร", identifier: "th"))
        XCTAssertEqual(identifiersMatching("色を変"), ["ja"])
        XCTAssertEqual(identifiersMatching("変更"), ["ja"])
        XCTAssertEqual(identifiersMatching("ค่าแบบ"), ["th"])
        XCTAssertEqual(identifiersMatching("背景音"), [])
    }

    func testUnspacedRunsDoNotSpanPunctuation() {
        index(document("背景色: 明るい黒", identifier: "ja"))
        XCTAssertEqual(identifiersMatching("明るい"), ["ja"])
        XCTAssertEqual(identifiersMatching("背景色明"), [])
    }

    func testMixedQueryNeedsBothTheWordsAndTheRuns() {
        index(document("背景色を変更", identifier: "ja"),
              document("背景色を変更 Font", identifier: "jaFont"),
              document("Font", identifier: "font"))
        XCTAssertEqual(identifiersMatching("背景色 fo"), ["jaFont"])
        XCTAssertEqual(identifiersMatching("fo 色"), ["jaFont"])
    }

    func testUnspacedQueryReturnsOneDocumentPerIdentifier() {
        index(document("背景色", identifier: "id1"),
              document("背景色を変更", identifier: "id1"))
        XCTAssertEqual(matches("背景").count, 1)
    }

    func testHalfWidthKatakanaQueryMatchesInsideARun() {
        index(document("フォントサイズ", identifier: "ja"))
        XCTAssertEqual(identifiersMatching("ｻｲｽﾞ"), ["ja"])
    }

    func testKoreanIsStillMatchedByWord() {
        index(document("청록색 전경", identifier: "ko"))
        XCTAssertEqual(identifiersMatching("전"), ["ko"])
        XCTAssertEqual(identifiersMatching("록색"), [])
    }

    // Users leave out particles and words in between, as they could when runs matched word by word.
    func testUnspacedQueryMatchesWordByWordToo() {
        index(document("カーソルの色", identifier: "cursor"),
              document("背景色を変更", identifier: "background"),
              document("字体和大小", identifier: "font"))
        XCTAssertEqual(identifiersMatching("カーソル色"), ["cursor"])
        XCTAssertEqual(identifiersMatching("背景変更"), ["background"])
        XCTAssertEqual(identifiersMatching("字体大小"), ["font"])
    }

    func testQuotedUnspacedTextMatchesUnbroken() {
        index(document("背景色を変更", identifier: "background"),
              document("背景の色を変更", identifier: "other"))
        XCTAssertEqual(identifiersMatching("\"背景色\""), ["background"])
        XCTAssertEqual(identifiersMatching("\"色を変更\""), ["background", "other"])
        XCTAssertEqual(identifiersMatching("\"変更色\""), [])
    }

    func testQuotedPhraseMixingWordsAndUnspacedText() {
        index(document("Use 背景色 for tabs", identifier: "id1"))
        XCTAssertEqual(identifiersMatching("\"use 背景\""), ["id1"])
        XCTAssertEqual(identifiersMatching("\"背景色 for\""), ["id1"])
    }

    // When documents share an identifier, the one kept must be one that passed every filter.
    func testDuplicateIdentifierKeepsADocumentThatPassesTheLiteralFilter() {
        for _ in 0..<20 {
            engine = Self.makeEngine("en")
            index(document("foo bar", identifier: "id1"),
                  document("foo baz", identifier: "id1"))
            XCTAssertEqual(identifiersMatching("foo \"baz\""), ["id1"])
        }
    }

    func testQueryWithNoWordsFindsNothingAmongUnspacedDocuments() {
        index(document("foo", identifier: "id1"), document("背景色", identifier: "id2"))
        XCTAssertEqual(identifiersMatching(""), [])
        XCTAssertEqual(identifiersMatching("   "), [])
        XCTAssertEqual(identifiersMatching("、"), [])
    }
}
