//
//  iTermKeyLabelsTests.swift
//  ModernTests
//
//  Tests for iTermKeyLabels, one entry of a session's stack of key labels.
//  A program pushes the current labels (a map from key name to label) with
//  a name and pops them later by that name. The session saves the stack in
//  its window arrangement as the dictionaries that dictionaryValue returns,
//  under the keys "map" and "name", and restores it with
//  initWithDictionary:, so these tests pin that format, including what a
//  dictionary with missing keys restores to.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermKeyLabelsTests: XCTestCase {
    // An object made with plain init has neither a map nor a name until the
    // session sets them.
    func testInitLeavesMapAndNameNil() {
        let labels = iTermKeyLabels()
        XCTAssertNil(labels.map)
        XCTAssertNil(labels.name)
    }

    // A missing map is saved as an empty dictionary and a missing name as
    // the empty string, so the saved dictionary always has both keys.
    func testDictionaryValueOfFreshObjectHasEmptyMapAndEmptyName() {
        let value: NSDictionary = iTermKeyLabels().dictionaryValue
        XCTAssertEqual(value.count, 2)
        XCTAssertEqual(value["map"] as? NSDictionary, NSDictionary())
        XCTAssertEqual(value["name"] as? String, "")
    }

    func testSettersStoreMapAndName() {
        let labels = iTermKeyLabels()
        let map = NSMutableDictionary(dictionary: ["F1": "Help"])
        labels.map = map
        labels.name = "vim"
        XCTAssertTrue(labels.map === map, "The map is held, not copied")
        XCTAssertEqual(labels.name, "vim")
    }

    // The saved dictionary holds the map object itself, not a copy of it.
    func testDictionaryValueHoldsTheMapAndTheName() {
        let labels = iTermKeyLabels()
        let map = NSMutableDictionary(dictionary: ["F1": "Help", "F2": "Save"])
        labels.map = map
        labels.name = "editor"
        let value: NSDictionary = labels.dictionaryValue
        XCTAssertEqual(value.count, 2)
        XCTAssertTrue((value["map"] as AnyObject) === map)
        XCTAssertEqual(value["name"] as? String, "editor")
    }

    func testInitWithDictionaryReadsMapAndName() {
        let labels: iTermKeyLabels = iTermKeyLabels(dictionary: ["map": ["F1": "Help", "F2": "Save"],
                                                                 "name": "vim"])
        XCTAssertEqual(labels.map as NSDictionary?, NSDictionary(dictionary: ["F1": "Help", "F2": "Save"]))
        XCTAssertEqual(labels.name, "vim")
    }

    // The restored map is a mutable copy: changing it leaves the saved
    // dictionary alone, and it can be changed at all.
    func testInitWithDictionaryCopiesTheMapMutably() {
        let saved = NSMutableDictionary(dictionary: ["F1": "Help"])
        let labels: iTermKeyLabels = iTermKeyLabels(dictionary: ["map": saved, "name": "vim"])
        XCTAssertFalse(labels.map === saved)
        labels.map?.setObject("Quit", forKey: "F10" as NSString)
        XCTAssertEqual(saved as NSDictionary, NSDictionary(dictionary: ["F1": "Help"]))
        XCTAssertEqual(labels.map as NSDictionary?, NSDictionary(dictionary: ["F1": "Help", "F10": "Quit"]))
    }

    // An arrangement entry without the keys restores to an empty, mutable
    // map and the empty name.
    func testInitWithDictionaryWithoutKeysGivesEmptyMapAndEmptyName() {
        let labels: iTermKeyLabels = iTermKeyLabels(dictionary: [:])
        XCTAssertEqual(labels.map as NSDictionary?, NSDictionary())
        XCTAssertEqual(labels.name, "")
        labels.map?.setObject("Help", forKey: "F1" as NSString)
        XCTAssertEqual(labels.map?.count, 1)
    }

    func testInitWithNilDictionaryGivesEmptyMapAndEmptyName() {
        let labels: iTermKeyLabels = iTermKeyLabels(dictionary: nil)
        XCTAssertEqual(labels.map as NSDictionary?, NSDictionary())
        XCTAssertEqual(labels.name, "")
    }

    // Saving and restoring gives back the same dictionary.
    func testDictionaryValueRoundTripsThroughInitWithDictionary() {
        let original = iTermKeyLabels()
        original.map = NSMutableDictionary(dictionary: ["F1": "Help", "F5": "Run"])
        original.name = ".nested"
        let restored: iTermKeyLabels = iTermKeyLabels(dictionary: original.dictionaryValue as? [AnyHashable: Any])
        XCTAssertEqual(restored.map as NSDictionary?, NSDictionary(dictionary: ["F1": "Help", "F5": "Run"]))
        XCTAssertEqual(restored.name, ".nested")
        XCTAssertEqual(restored.dictionaryValue,
                       NSDictionary(dictionary: ["map": ["F1": "Help", "F5": "Run"],
                                                 "name": ".nested"]))
    }

    // The keyed archive of the saved dictionary for a map of F1 = Help and
    // the name "vim", as the Objective-C version of this class wrote it,
    // with requiringSecureCoding. The archive lists the dictionary's keys in
    // its enumeration order, so these bytes also pin the order of "map" and
    // "name".
    private static let archivedDictionaryValueBase64 =
        "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVj" +
        "dHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGqCwwXGBkfICEoKVUk" +
        "bnVsbNMNDg8QExZXTlMua2V5c1pOUy5vYmplY3RzViRjbGFzc6IREoACgAOiFBWA" +
        "BIAIgAlTbWFwVG5hbWXTDQ4PGhweoRuABaEdgAaAB1JGMVRIZWxw0iIjJCVaJGNs" +
        "YXNzbmFtZVgkY2xhc3Nlc18QE05TTXV0YWJsZURpY3Rpb25hcnmjJCYnXE5TRGlj" +
        "dGlvbmFyeVhOU09iamVjdFN2aW3SIiMmKqImJwAIABEAGgAkACkAMgA3AEkATABR" +
        "AFMAXgBkAGsAcwB+AIUAiACKAIwAjwCRAJMAlQCZAJ4ApQCnAKkAqwCtAK8AsgC3" +
        "ALwAxwDQAOYA6gD3AQABBAEJAAAAAAAAAgEAAAAAAAAAKwAAAAAAAAAAAAAAAAAA" +
        "AQw="

    // A saved arrangement holds the same bytes in every launch. The result is
    // made many times, each kept alive, because a dictionary whose key order
    // depends on a per-instance hash seed would give the other order for
    // about half of the instances.
    func testDictionaryValueArchivesToTheSameBytesEveryTime() throws {
        let expected = try XCTUnwrap(Data(base64Encoded: Self.archivedDictionaryValueBase64))
        let map = NSMutableDictionary()
        map.setObject("Help", forKey: "F1" as NSString)
        let labels = iTermKeyLabels()
        labels.map = map
        labels.name = "vim"
        var results: [NSDictionary] = []
        var mismatches = 0
        for _ in 0..<64 {
            let value = labels.dictionaryValue
            results.append(value)
            let data = try NSKeyedArchiver.archivedData(withRootObject: value,
                                                        requiringSecureCoding: true)
            if data != expected {
                mismatches += 1
            }
        }
        XCTAssertEqual(results.count, 64)
        XCTAssertEqual(mismatches, 0)
    }

    // A damaged arrangement entry whose map is not a dictionary, or whose
    // name is not a string, restores to an empty map and the empty name.
    func testInitWithDictionaryOfWrongTypesGivesEmptyMapAndEmptyName() {
        let labels: iTermKeyLabels = iTermKeyLabels(dictionary: ["map": "not a dictionary",
                                                                 "name": 3])
        XCTAssertEqual(labels.map as NSDictionary?, NSDictionary())
        XCTAssertEqual(labels.name, "")

        let nulls: iTermKeyLabels = iTermKeyLabels(dictionary: ["map": NSNull(), "name": NSNull()])
        XCTAssertEqual(nulls.map as NSDictionary?, NSDictionary())
        XCTAssertEqual(nulls.name, "")
    }

    // Key names that differ only in Unicode normalization (a precomposed
    // e with acute accent, and e followed by a combining acute accent) are
    // different keys in an NSDictionary, and restoring keeps both.
    func testInitWithDictionaryKeepsCanonicallyEquivalentKeysApart() {
        let precomposed = "\u{e9}" as NSString
        let decomposed = "e\u{301}" as NSString
        let saved = NSMutableDictionary()
        saved.setObject("first", forKey: precomposed)
        saved.setObject("second", forKey: decomposed)
        XCTAssertEqual(saved.count, 2)

        let labels: iTermKeyLabels = iTermKeyLabels(dictionary: ["map": saved, "name": "x"])
        XCTAssertEqual(labels.map?.count, 2)
        XCTAssertEqual(labels.map?.object(forKey: precomposed) as? String, "first")
        XCTAssertEqual(labels.map?.object(forKey: decomposed) as? String, "second")
    }
}
