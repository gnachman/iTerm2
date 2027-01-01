//
//  iTermOrderedDictionaryTests.swift
//  ModernTests
//
//  Tests of iTermOrderedDictionary through the interface Objective-C uses:
//  +byMapping:block:, +byMappingEnumerator:block:, +withTuples:, -keys,
//  -values, -objectForKeyedSubscript: and -debugString. Keys are compared
//  with -isEqual: and -hash.
//

import XCTest
@testable import iTerm2SharedARC

// The object as a string, or a marker that fails the test's comparison when it is not one.
private func asNSString(_ object: AnyObject) -> NSString {
    return (object as? NSString) ?? ("<not a string: \(object)>" as NSString)
}

final class iTermOrderedDictionaryTests: XCTestCase {
    private func strings(_ objects: [AnyObject]) -> [String] {
        return objects.map { asNSString($0) as String }
    }

    private func tuple(_ first: AnyObject?, _ second: AnyObject?) -> iTermTuple<AnyObject, AnyObject> {
        return iTermTuple<AnyObject, AnyObject>(object: first, andObject: second)
    }

    // MARK: - byMapping:block:

    func testByMappingKeepsKeysInElementOrder() {
        let elements: [AnyObject] = ["one" as NSString, "two" as NSString, "three" as NSString]
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (_: UInt, object: AnyObject) -> NSObject? in
            return ("key-" + (asNSString(object) as String)) as NSString
        }
        XCTAssertEqual(strings(dictionary.keys()), ["key-one", "key-two", "key-three"])
        XCTAssertEqual(strings(dictionary.values()), ["one", "two", "three"])
    }

    func testByMappingValuesAreTheSameObjects() {
        let first = NSObject()
        let second = NSObject()
        let elements: [AnyObject] = [first, second]
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (index: UInt, _: AnyObject) -> NSObject? in
            return "\(index)" as NSString
        }
        let values = dictionary.values()
        XCTAssertEqual(values.count, 2)
        XCTAssertTrue(values[0] === first)
        XCTAssertTrue(values[1] === second)
    }

    func testByMappingSkipsElementsWhoseKeyIsNil() {
        let elements: [AnyObject] = ["a" as NSString, "skip" as NSString, "b" as NSString]
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (_: UInt, object: AnyObject) -> NSObject? in
            let string = asNSString(object) as String
            return string == "skip" ? nil : (string.uppercased() as NSString)
        }
        XCTAssertEqual(strings(dictionary.keys()), ["A", "B"])
        XCTAssertEqual(strings(dictionary.values()), ["a", "b"])
    }

    // The first element with a given key is kept and later ones are dropped.
    func testByMappingKeepsTheFirstElementForADuplicateKey() {
        let elements: [AnyObject] = ["apple" as NSString, "avocado" as NSString, "banana" as NSString]
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (_: UInt, object: AnyObject) -> NSObject? in
            return (asNSString(object).substring(to: 1)) as NSString
        }
        XCTAssertEqual(strings(dictionary.keys()), ["a", "b"])
        XCTAssertEqual(strings(dictionary.values()), ["apple", "banana"])
        XCTAssertEqual(dictionary.debugString, "ok")
    }

    // The index the block receives is the number of keys accepted so far, not
    // the element's position: it does not advance for a nil or duplicate key.
    func testByMappingIndexCountsAcceptedKeys() {
        let elements: [AnyObject] = ["a" as NSString, "nil" as NSString, "a" as NSString, "b" as NSString, "c" as NSString]
        var indexes = [UInt]()
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (index: UInt, object: AnyObject) -> NSObject? in
            indexes.append(index)
            let string = asNSString(object) as String
            return string == "nil" ? nil : (string as NSString)
        }
        XCTAssertEqual(indexes, [0, 1, 1, 1, 2])
        XCTAssertEqual(strings(dictionary.keys()), ["a", "b", "c"])
    }

    func testByMappingNilArrayAndNilBlockIsEmpty() {
        let elements: [AnyObject]? = nil
        let block: ((UInt, AnyObject) -> NSObject?)? = nil
        let dictionary = iTermOrderedDictionary.byMapping(elements, block: block)
        XCTAssertEqual(dictionary.keys().count, 0)
        XCTAssertEqual(dictionary.values().count, 0)
        XCTAssertEqual(dictionary.debugString, "ok")
    }

    // Keys are compared with -isEqual:, which compares UTF-16 code units, so a
    // precomposed and a decomposed spelling of the same text are two keys.
    func testByMappingKeepsCanonicallyEquivalentStringsApart() {
        let precomposed = NSString(string: "\u{e9}")
        let decomposed = NSString(string: "e\u{301}")
        let elements: [AnyObject] = [precomposed, decomposed]
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (_: UInt, object: AnyObject) -> NSObject? in
            return object as? NSObject
        }
        XCTAssertEqual(dictionary.keys().count, 2)
        XCTAssertTrue(dictionary[precomposed] === precomposed)
        XCTAssertTrue(dictionary[decomposed] === decomposed)
    }

    // Two distinct tuples with equal contents are the same key, because
    // iTermTuple defines -isEqual: and -hash by contents.
    func testByMappingTreatsEqualTuplesAsOneKey() {
        let first = NSObject()
        let second = NSObject()
        let third = NSObject()
        let elements: [AnyObject] = [first, second, third]
        var calls = 0
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (_: UInt, _: AnyObject) -> NSObject? in
            calls += 1
            return iTermTuple<NSString, NSString>(object: "key" as NSString,
                                                  andObject: (calls == 3 ? "other" : "id") as NSString)
        }
        XCTAssertEqual(dictionary.keys().count, 2)
        let probe = iTermTuple<NSString, NSString>(object: NSString(string: "key"), andObject: NSString(string: "id"))
        XCTAssertTrue(dictionary[probe] === first)
        let otherProbe = iTermTuple<NSString, NSString>(object: "key" as NSString, andObject: "other" as NSString)
        XCTAssertTrue(dictionary[otherProbe] === third)
    }

    // The lookup table keeps a copy of each key, as NSDictionary does, so a
    // mutable key changed after the dictionary is made still finds its value
    // under its old contents, and not under its new ones.
    func testByMappingStoresACopyOfEachKey() {
        let mutableKey = NSMutableString(string: "abc")
        let value = NSObject()
        let elements: [AnyObject] = [value]
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (_: UInt, _: AnyObject) -> NSObject? in
            return mutableKey
        }
        mutableKey.append("d")
        XCTAssertTrue(dictionary["abc" as NSString] === value)
        XCTAssertNil(dictionary["abcd" as NSString])
        XCTAssertTrue(dictionary.keys()[0] === mutableKey)
        XCTAssertEqual(dictionary.values().count, 0)
    }

    // MARK: - byMappingEnumerator:block:

    func testByMappingEnumeratorFollowsTheEnumeratorsOrder() {
        let array: NSArray = ["x" as NSString, "y" as NSString, "z" as NSString]
        let dictionary = iTermOrderedDictionary.byMappingEnumerator(array.reverseObjectEnumerator()) { (_: UInt, object: AnyObject) -> NSString in
            return (asNSString(object) as String + "!") as NSString
        }
        XCTAssertEqual(strings(dictionary.keys()), ["z!", "y!", "x!"])
        XCTAssertEqual(strings(dictionary.values()), ["z", "y", "x"])
    }

    func testByMappingEnumeratorKeepsTheFirstElementForADuplicateKey() {
        let array: NSArray = ["a1" as NSString, "b1" as NSString, "a2" as NSString]
        var indexes = [UInt]()
        let dictionary = iTermOrderedDictionary.byMappingEnumerator(array.objectEnumerator()) { (index: UInt, object: AnyObject) -> NSString in
            indexes.append(index)
            return asNSString(object).substring(to: 1) as NSString
        }
        XCTAssertEqual(strings(dictionary.keys()), ["a", "b"])
        XCTAssertEqual(strings(dictionary.values()), ["a1", "b1"])
        XCTAssertEqual(indexes, [0, 1, 2])
    }

    func testByMappingEnumeratorNilIsEmpty() {
        let enumerator: NSEnumerator? = nil
        let dictionary = iTermOrderedDictionary.byMappingEnumerator(enumerator) { (_: UInt, object: AnyObject) -> NSString in
            return asNSString(object)
        }
        XCTAssertEqual(dictionary.keys().count, 0)
        XCTAssertEqual(dictionary.values().count, 0)
    }

    // MARK: - withTuples:

    func testWithTuplesKeepsTupleOrder() {
        let dictionary = iTermOrderedDictionary.withTuples([tuple("\\" as NSString, "\\\\" as NSString),
                                                            tuple("\n" as NSString, "\\n" as NSString),
                                                            tuple(" " as NSString, "\\_" as NSString)])
        XCTAssertEqual(strings(dictionary.keys()), ["\\", "\n", " "])
        XCTAssertEqual(strings(dictionary.values()), ["\\\\", "\\n", "\\_"])
        XCTAssertEqual(dictionary.debugString, "ok")
    }

    // A repeated key stays in the key list each time, and the last tuple's
    // value wins.
    func testWithTuplesKeepsRepeatedKeysAndTheLastValue() {
        let dictionary = iTermOrderedDictionary.withTuples([tuple("k" as NSString, "first" as NSString),
                                                            tuple("m" as NSString, "middle" as NSString),
                                                            tuple("k" as NSString, "last" as NSString)])
        XCTAssertEqual(strings(dictionary.keys()), ["k", "m", "k"])
        XCTAssertEqual(strings(dictionary.values()), ["last", "middle", "last"])
        XCTAssertEqual(dictionary["k" as NSString] as? NSString, "last")
    }

    // A tuple with a nil second object removes its key's value, so the key is
    // listed but has no value.
    func testWithTuplesNilValueRemovesTheKeysValue() {
        let dictionary = iTermOrderedDictionary.withTuples([tuple("a" as NSString, "1" as NSString),
                                                            tuple("b" as NSString, nil),
                                                            tuple("c" as NSString, "3" as NSString),
                                                            tuple("c" as NSString, nil)])
        XCTAssertEqual(strings(dictionary.keys()), ["a", "b", "c", "c"])
        XCTAssertEqual(strings(dictionary.values()), ["1"])
        XCTAssertNil(dictionary["b" as NSString])
        XCTAssertNil(dictionary["c" as NSString])
    }

    func testWithTuplesEmpty() {
        let dictionary = iTermOrderedDictionary.withTuples([iTermTuple<AnyObject, AnyObject>]())
        XCTAssertEqual(dictionary.keys().count, 0)
        XCTAssertEqual(dictionary.values().count, 0)
    }

    // MARK: - objectForKeyedSubscript:

    func testSubscriptFindsAnEqualKeyAndReturnsNilForAMissingOne() {
        let value = NSObject()
        let elements: [AnyObject] = [value]
        let dictionary = iTermOrderedDictionary.byMapping(elements) { (_: UInt, _: AnyObject) -> NSObject? in
            return "guid" as NSString
        }
        XCTAssertTrue(dictionary[NSString(string: "gu").appending("id") as NSString] === value)
        XCTAssertNil(dictionary["missing" as NSString])
        XCTAssertNil(dictionary[NSNumber(value: 1)])
    }

    // MARK: - debugString

    func testDebugStringNamesASingleDuplicateKey() {
        let dictionary = iTermOrderedDictionary.withTuples([tuple("dup" as NSString, "1" as NSString),
                                                            tuple("other" as NSString, "2" as NSString),
                                                            tuple("dup" as NSString, "3" as NSString),
                                                            tuple("dup" as NSString, "4" as NSString)])
        XCTAssertEqual(dictionary.debugString, "dup")
    }

    // Each duplicated key is named once, by its -description, separated by a
    // comma and a space. The order of the names is not specified.
    func testDebugStringNamesEachDuplicateKeyOnce() {
        let dictionary = iTermOrderedDictionary.withTuples([tuple("x" as NSString, "1" as NSString),
                                                            tuple(NSNumber(value: 7), "2" as NSString),
                                                            tuple("y" as NSString, "3" as NSString),
                                                            tuple("x" as NSString, "4" as NSString),
                                                            tuple(NSNumber(value: 7), "5" as NSString)])
        let debugString = dictionary.debugString
        XCTAssertEqual(debugString.count, "x, 7".count)
        XCTAssertEqual(Set(debugString.components(separatedBy: ", ")), Set(["x", "7"]))
    }
}
