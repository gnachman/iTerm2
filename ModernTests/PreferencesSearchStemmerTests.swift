//
//  PreferencesSearchStemmerTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class PreferencesSearchStemmerTests: XCTestCase {
    private func stemmer(_ localization: String,
                         file: StaticString = #filePath,
                         line: UInt = #line) throws -> PreferencesSearchStemmer {
        return try XCTUnwrap(PreferencesSearchStemmer(localization: localization), file: file, line: line)
    }

    // MARK: - Languages

    func testEveryLocalizationWithASnowballStemmerGetsOne() throws {
        let expected = [
            "en": "english", "en-GB": "english", "en_US": "english", "ca": "catalan", "cs": "czech",
            "da": "danish", "de": "german", "el": "greek", "es": "spanish", "es-419": "spanish",
            "fi": "finnish", "fr": "french", "fr-CA": "french", "hi": "hindi", "hu": "hungarian",
            "id": "indonesian", "it": "italian", "nb": "norwegian", "nl": "dutch", "pl": "polish",
            "pt-BR": "portuguese", "pt-PT": "portuguese", "ro": "romanian", "ru": "russian",
            "sv": "swedish", "tr": "turkish", "uk": "ukrainian",
        ]
        for (localization, algorithm) in expected {
            XCTAssertEqual(try stemmer(localization).algorithm, algorithm, localization)
        }
    }

    // Snowball has no stemmer for these, and the ones in Chinese, Japanese, Korean, Thai and
    // Vietnamese have no inflections to remove.
    func testLocalizationsWithoutAStemmerGetNone() {
        for localization in ["ja", "ko", "th", "vi", "zh-Hans", "zh-Hant", "zh-HK", "yue-Hans", "ms", "sk", "sl", "hr"] {
            XCTAssertNil(PreferencesSearchStemmer(localization: localization), localization)
        }
        XCTAssertNil(PreferencesSearchStemmer(localization: nil))
    }

    // The Swift table of algorithms and the C library imported by tools/import_libstemmer.py
    // are kept in step by hand. A stemmer missing from the library would fail to create.
    func testTheLibraryHasEveryAlgorithm() {
        for algorithm in Set(PreferencesSearchStemmer.algorithms.values) {
            XCTAssertNotNil(PreferencesSearchStemmer(algorithm: algorithm, locale: Locale(identifier: "en")), algorithm)
        }
    }

    // MARK: - Stems

    func testStemsInflectedWords() throws {
        XCTAssertEqual(try stemmer("en").stems(ofWord: "Running"), ["run"])
        XCTAssertEqual(try stemmer("en").stems(ofWord: "connections"), ["connect"])
        XCTAssertEqual(try stemmer("de").stems(ofWord: "Farben"), try stemmer("de").stems(ofWord: "Farbe"))
        XCTAssertEqual(try stemmer("ru").stems(ofWord: "цвета"), try stemmer("ru").stems(ofWord: "цвет"))
    }

    // Removing accents before stemming hides the suffixes the stemmer knows: Russian “ой” would
    // become “ои”, so “алгеброй” would keep its ending and miss “алгебра”.
    func testStemsTheWordAsWrittenBeforeRemovingAccents() throws {
        let russian = try stemmer("ru")
        XCTAssertEqual(russian.stems(ofWord: "алгеброй").first, "алгебр")
        XCTAssertEqual(russian.stems(ofWord: "алгебра").first, "алгебр")
        let french = try stemmer("fr")
        XCTAssertEqual(french.stems(ofWord: "adversité").first, french.stems(ofWord: "adverse").first)
    }

    // Stems are normalized like the words they're compared with.
    func testStemsAreNormalized() throws {
        XCTAssertEqual(try stemmer("fr").stems(ofWord: "fenêtres"), ["fenetr"])
    }

    // Someone typing without accents gets the stem of the unaccented word, which isn't always the
    // stem of the accented one. A word's stems include both, so such a query still finds it.
    func testStemsIncludeTheStemOfTheWordWithoutAccents() throws {
        let russian = try stemmer("ru")
        let stems = russian.stems(ofWord: "беднейшей")
        XCTAssertEqual(stems.count, 2)
        XCTAssertTrue(stems.contains(russian.stems(ofWord: "беднеишеи")[0]), "\(stems)")
    }

    // Turkish lowercases I to dotless ı and İ to i, which its stemmer expects. English rules
    // would make “KİTAPLIĞI” “ki̇tapliği”, whose suffix the stemmer doesn't know.
    func testLowercasesWithTheLanguagesRules() throws {
        let turkish = try stemmer("tr")
        XCTAssertEqual(turkish.stems(ofWord: "KİTAPLIĞI").first, "kitaplik")
        XCTAssertEqual(turkish.stems(ofWord: "KİTAPLIĞI"), turkish.stems(ofWord: "kitaplığı"))
    }

    // MARK: - Unusual input

    func testEmptyWordHasNoStems() throws {
        XCTAssertEqual(try stemmer("en").stems(ofWord: ""), [])
    }

    func testVeryLongWord() throws {
        let long = String(repeating: "a", count: 1000) + "ing"
        let stems = try stemmer("en").stems(ofWord: long)
        XCTAssertEqual(stems, [String(repeating: "a", count: 1000)])
    }

    // A lone surrogate can't be encoded as UTF-8.
    func testUnencodableStringDoesNotCrash() throws {
        let unpaired = NSString(characters: [0xD800, 0x0061], length: 2)
        XCTAssertFalse(try stemmer("en").stems(ofWord: unpaired as String).isEmpty)
    }

    // Words outside the stemmer's alphabet pass through.
    func testWordsInAnotherScriptAreUnchanged() throws {
        XCTAssertEqual(try stemmer("en").stems(ofWord: "背景色"), ["背景色"])
    }

    func testStemmingFromManyThreadsAtOnce() throws {
        let english = try stemmer("en")
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            XCTAssertEqual(english.stems(ofWord: i.isMultiple(of: 2) ? "running" : "connections"),
                           [i.isMultiple(of: 2) ? "run" : "connect"])
        }
    }
}
