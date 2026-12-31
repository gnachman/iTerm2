//
//  ChangeTrackingDictionaryTests.swift
//  ModernTests
//
//  Tests of ChangeTrackingDictionary through its Swift interface, with real type arguments. The
//  Objective-C interface, iTermChangeTrackingDictionary, has its own tests in
//  iTermChangeTrackingDictionaryTests.m.
//

import XCTest
@testable import iTerm2SharedARC

final class ChangeTrackingDictionaryTests: XCTestCase {
    private func makeDictionary() -> ChangeTrackingDictionary<NSString, NSNumber> {
        ChangeTrackingDictionary<NSString, NSNumber>()
    }

    // Encodes the dictionary with a new encoder and returns the encoder's whole record.
    private func encodedRecord(of dict: ChangeTrackingDictionary<NSString, NSNumber>) -> iTermEncoderGraphRecord? {
        let encoder = iTermGraphEncoder(key: "", identifier: "", generation: 1)
        XCTAssertTrue(dict.encodeGraph(with: encoder))
        return encoder.record
    }

    func testCountCountsKeysWithValues() {
        let dict = makeDictionary()
        XCTAssertEqual(dict.count, 0)
        dict["a"] = 1
        dict["b"] = 2
        dict["b"] = 3
        XCTAssertEqual(dict.count, 2)
        dict.removeValue(forKey: "a")
        XCTAssertEqual(dict.count, 1)
    }

    func testSubscriptReadsTheStoredValue() {
        let dict = makeDictionary()
        let value = NSNumber(value: 7)
        dict["a"] = value
        XCTAssertTrue(dict["a"] === value)
        XCTAssertNil(dict["missing"])
    }

    func testStoringGivesTheKeyAFreshGeneration() {
        let dict = makeDictionary()
        XCTAssertEqual(dict.generation(forKey: "a"), 0)
        let before = iTermGenerationNext()
        dict["a"] = 1
        let first = dict.generation(forKey: "a")
        XCTAssertGreaterThan(first, before)

        // Storing an equal value again is still a change.
        dict["a"] = 1
        XCTAssertGreaterThan(dict.generation(forKey: "a"), first)
    }

    func testStoringNilRemovesTheValueAndIsAChange() {
        let dict = makeDictionary()
        dict["a"] = 1
        let stored = dict.generation(forKey: "a")
        dict["a"] = nil
        XCTAssertNil(dict["a"])
        XCTAssertEqual(dict.count, 0)
        XCTAssertGreaterThan(dict.generation(forKey: "a"), stored)
    }

    func testRemoveValueRemovesAndIsAChange() {
        let dict = makeDictionary()
        dict["a"] = 1
        let stored = dict.generation(forKey: "a")
        dict.removeValue(forKey: "a")
        XCTAssertNil(dict["a"])
        XCTAssertGreaterThan(dict.generation(forKey: "a"), stored)

        // Removing a key that was never stored also gives it a generation.
        dict.removeValue(forKey: "never")
        XCTAssertGreaterThan(dict.generation(forKey: "never"), 0)
    }

    func testKeysAreCopiedWhenStored() {
        let dict = makeDictionary()
        let key = NSMutableString(string: "abc")
        dict[key] = 1
        let generation = dict.generation(forKey: "abc")
        key.append("d")

        XCTAssertEqual(dict["abc"], 1)
        XCTAssertNil(dict["abcd"])
        XCTAssertEqual(dict.generation(forKey: "abc"), generation)
        XCTAssertEqual(dict.generation(forKey: "abcd"), 0)
        XCTAssertEqual(dict.keys, ["abc"])
    }

    func testKeysCompareWithIsEqual() {
        let dict = makeDictionary()
        // The same text, precomposed and decomposed. NSString's -isEqual: compares UTF-16 code
        // units, so these are two keys, where Swift String keys would be one.
        let precomposed = "caf\u{e9}" as NSString
        let decomposed = "cafe\u{301}" as NSString
        dict[precomposed] = 1
        dict[decomposed] = 2
        XCTAssertEqual(dict.count, 2)
        XCTAssertEqual(dict[precomposed], 1)
        XCTAssertEqual(dict[decomposed], 2)
    }

    // The order of the keys is not specified, so this compares them as sets: every stored key is
    // reported exactly once, by keys and by forEach, with its own value.
    func testKeysAndForEachReportEachKeyOnceWithItsValue() {
        let dict = makeDictionary()
        let keys = (0..<40).map { "key-\($0)" as NSString }
        for (i, key) in keys.enumerated() {
            dict[key] = NSNumber(value: i)
        }

        XCTAssertEqual(dict.keys.count, keys.count)
        XCTAssertEqual(Set(dict.keys), Set(keys))

        var enumerated = [NSString: NSNumber]()
        var calls = 0
        dict.forEach { key, value in
            enumerated[key] = value
            calls += 1
        }
        XCTAssertEqual(calls, keys.count)
        XCTAssertEqual(enumerated, Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, NSNumber(value: $0)) }))
    }

    func testDictionaryIsAnImmutableSnapshot() {
        let dict = makeDictionary()
        dict["a"] = 1
        let snapshot = dict.dictionary
        dict["b"] = 2
        dict.removeValue(forKey: "a")
        XCTAssertEqual(snapshot, ["a": 1] as NSDictionary)
        XCTAssertEqual(dict.dictionary, ["b": 2] as NSDictionary)
    }

    func testEncodingAndLoadingKeepContentsAndGenerations() {
        let dict = makeDictionary()
        dict["a"] = 1
        dict["b"] = 2
        dict["c"] = 3
        dict.removeValue(forKey: "c")

        let loaded = makeDictionary()
        loaded.load(from: encodedRecord(of: dict), keyClass: NSString.self, valueClass: NSNumber.self)

        XCTAssertEqual(loaded.dictionary, ["a": 1, "b": 2] as NSDictionary)
        XCTAssertEqual(loaded.generation(forKey: "a"), dict.generation(forKey: "a"))
        XCTAssertEqual(loaded.generation(forKey: "b"), dict.generation(forKey: "b"))
        // A removed key is not encoded, so its generation is not loaded.
        XCTAssertEqual(loaded.generation(forKey: "c"), 0)
    }
}
