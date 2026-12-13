//
//  iTermTouchbarMappingsTests.swift
//  ModernTests
//
//  Characterization tests for iTermTouchbarMappings, the class methods that
//  read and write the global Touch Bar map: identifiers of the form
//  "touchbar:<uuid>" mapped to key binding action dictionaries, kept in
//  memory after the first read and stored in user defaults under
//  "GlobalTouchBarMap". The tests call the class by the Swift names that
//  the app's own Swift code uses, and check the Objective-C selectors and
//  their type encodings through the runtime. Tests that change the map save
//  the stored value and the map in memory first and put both back.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermTouchbarMappingsTests: XCTestCase {
    private let unitClassName = "iTermTouchbarMappings"
    private let defaultsKey = "GlobalTouchBarMap"
    private var savedDefault: Any?
    private var savedMap: [AnyHashable: Any]?

    override func setUp() {
        super.setUp()
        savedDefault = iTermUserDefaults.userDefaults().object(forKey: defaultsKey)
        savedMap = iTermTouchbarMappings.globalTouchBarMap()
    }

    override func tearDown() {
        if let savedMap {
            iTermTouchbarMappings.setGlobalTouchBarMap(savedMap)
        }
        if let savedDefault {
            iTermUserDefaults.userDefaults().set(savedDefault, forKey: defaultsKey)
        } else {
            iTermUserDefaults.userDefaults().removeObject(forKey: defaultsKey)
        }
        savedMap = nil
        savedDefault = nil
        super.tearDown()
    }

    private func storedMap() -> NSDictionary? {
        return iTermUserDefaults.userDefaults().object(forKey: defaultsKey) as? NSDictionary
    }

    private func actionDictionary(label: String, text: String) throws -> [AnyHashable: Any] {
        let action = try XCTUnwrap(iTermKeyBindingAction.withAction(.ACTION_TEXT,
                                                                    parameter: text,
                                                                    label: label,
                                                                    escaping: .none,
                                                                    applyMode: .currentSession))
        return action.dictionaryValue
    }

    // iTermTouchbarItem's initializer is nil unless the identifier begins
    // with "touchbar:".
    private func item(_ identifier: String) throws -> iTermTouchbarItem {
        return try XCTUnwrap(iTermTouchbarItem(identifier: identifier))
    }

    private func sortedIdentifiers(_ dictionary: [String: [AnyHashable: Any]]) -> [String] {
        return iTermTouchbarMappings.sortedTouchbarItems(in: dictionary).map(\.identifier)
    }

    private func encoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getClassMethod(cls, NSSelectorFromString(name)),
              let types = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: types)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testClassMethodsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(encoding(cls, "globalTouchBarMap"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "setGlobalTouchBarMap:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "removeTouchbarItem:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "sortedTouchbarItemsInDictionary:"), "@24@0:8@16")
        XCTAssertEqual(encoding(cls, "dictionaryByRemovingTouchbarItem:fromDictionary:"), "@32@0:8@16@24")
        XCTAssertEqual(encoding(cls, "updateDictionary:forTouchbarItem:action:"), "v40@0:8@16@24@32")
    }

    // MARK: - The global map

    // Setting the map stores it in user defaults, and the getter returns it.
    func testSetStoresTheMapInUserDefaults() throws {
        let map: [AnyHashable: Any] = ["touchbar:test-a": try actionDictionary(label: "A", text: "a")]
        iTermTouchbarMappings.setGlobalTouchBarMap(map)
        XCTAssertEqual(iTermTouchbarMappings.globalTouchBarMap() as NSDictionary, map as NSDictionary)
        XCTAssertEqual(storedMap(), map as NSDictionary)
    }

    // A stored map in the form the app writes, kept as a literal, round trips.
    func testLiteralMapRoundTrips() {
        let literal: [AnyHashable: Any] = [
            "touchbar:4A1E3C9B-0000-4000-8000-000000000001": [
                "Action": NSNumber(value: 12),
                "Text": "hello",
                "Label": "Hello",
            ],
        ]
        iTermTouchbarMappings.setGlobalTouchBarMap(literal)
        XCTAssertEqual(iTermTouchbarMappings.globalTouchBarMap() as NSDictionary, literal as NSDictionary)
        XCTAssertEqual(storedMap(), literal as NSDictionary)
    }

    // The map is copied when set: changing the dictionary afterwards does
    // not change it. Objective-C callers pass a mutable dictionary, so the
    // setter is sent by selector here; a call from Swift would bridge the
    // argument to a new dictionary before the setter saw it.
    func testSetCopiesTheMap() throws {
        let mutable = NSMutableDictionary(dictionary: ["touchbar:test-b": try actionDictionary(label: "B", text: "b")])
        _ = (iTermTouchbarMappings.self as AnyObject).perform(NSSelectorFromString("setGlobalTouchBarMap:"),
                                                              with: mutable)
        mutable["touchbar:test-c"] = try actionDictionary(label: "C", text: "c")
        let map = iTermTouchbarMappings.globalTouchBarMap()
        XCTAssertEqual(map.count, 1)
        XCTAssertNotNil(map["touchbar:test-b"])
        XCTAssertNil(map["touchbar:test-c"])
    }

    func testRemoveTouchbarItemRemovesItFromTheStoredMap() throws {
        let map: [AnyHashable: Any] = ["touchbar:test-d": try actionDictionary(label: "D", text: "d"),
                                       "touchbar:test-e": try actionDictionary(label: "E", text: "e")]
        iTermTouchbarMappings.setGlobalTouchBarMap(map)
        iTermTouchbarMappings.remove(try item("touchbar:test-d"))
        let after = iTermTouchbarMappings.globalTouchBarMap()
        XCTAssertEqual(after.keys.compactMap { $0 as? String }, ["touchbar:test-e"])
        XCTAssertEqual(storedMap(), after as NSDictionary)
    }

    // Removing an item that is not in the map still stores the map in user
    // defaults, because the map is set again whether or not it changed.
    func testRemovingAMissingItemStillStoresTheMap() throws {
        let map: [AnyHashable: Any] = ["touchbar:test-g": try actionDictionary(label: "G", text: "g")]
        iTermTouchbarMappings.setGlobalTouchBarMap(map)
        iTermUserDefaults.userDefaults().removeObject(forKey: defaultsKey)
        iTermTouchbarMappings.remove(try item("touchbar:test-missing"))
        XCTAssertEqual(iTermTouchbarMappings.globalTouchBarMap() as NSDictionary, map as NSDictionary)
        XCTAssertEqual(storedMap(), map as NSDictionary)
    }

    // After a remove, the stored map is an Objective-C dictionary made the
    // way the class makes it (a copy of the set map, a mutable copy without
    // the removed key, and a copy of that), so items with equal labels keep
    // that dictionary's -allKeys order, which is the same on every launch.
    // The map is set and read by selector, as the Objective-C callers do,
    // so that no Swift dictionary, whose key order changes from one launch
    // to the next, comes between them.
    func testRemoveKeepsTheOrderOfEqualLabelsThatAnObjectiveCDictionaryHas() throws {
        let original = NSMutableDictionary()
        for i in 0..<12 {
            original[String(format: "touchbar:%02d", i)] = try actionDictionary(label: "Same", text: "\(i)")
        }
        original["touchbar:extra"] = try actionDictionary(label: "Other", text: "x")
        let mappings: AnyObject = iTermTouchbarMappings.self
        _ = mappings.perform(NSSelectorFromString("setGlobalTouchBarMap:"), with: original)
        iTermTouchbarMappings.remove(try item("touchbar:extra"))

        let copied = try XCTUnwrap(original.copy() as? NSDictionary)
        let afterRemove = try XCTUnwrap(copied.mutableCopy() as? NSMutableDictionary)
        afterRemove.removeObject(forKey: "touchbar:extra")
        let expectedMap = try XCTUnwrap(afterRemove.copy() as? NSDictionary)
        let expected = try XCTUnwrap(expectedMap.allKeys as? [String])
        // Without this, the test could not tell -allKeys order from a sort
        // by identifier.
        XCTAssertNotEqual(expected, expected.sorted { ($0 as NSString).compare($1) == .orderedAscending })

        let stored = try XCTUnwrap(mappings.perform(NSSelectorFromString("globalTouchBarMap"))?.takeUnretainedValue() as? NSDictionary)
        XCTAssertEqual(stored, expectedMap)
        let sorted = mappings.perform(NSSelectorFromString("sortedTouchbarItemsInDictionary:"), with: stored)
        let items = try XCTUnwrap(sorted?.takeUnretainedValue() as? [iTermTouchbarItem])
        XCTAssertEqual(items.map(\.identifier), expected)
    }

    // MARK: - Helpers on dictionaries

    func testDictionaryByRemovingAPresentItem() throws {
        let dictionary: [AnyHashable: Any] = ["touchbar:x": ["Action": 1], "touchbar:y": ["Action": 2]]
        let result = iTermTouchbarMappings.dictionary(byRemoving: try item("touchbar:x"),
                                                      from: dictionary)
        XCTAssertEqual(result as NSDictionary, ["touchbar:y": ["Action": 2]] as NSDictionary)
        XCTAssertEqual(dictionary.count, 2)
    }

    // An item that is not in the dictionary gives back a dictionary with the
    // same contents. Whether it is the same object is not checked, because
    // no caller outside the class can tell.
    func testDictionaryByRemovingAMissingItemKeepsTheContents() throws {
        let dictionary: [AnyHashable: Any] = ["touchbar:x": ["Action": 1]]
        let result = iTermTouchbarMappings.dictionary(byRemoving: try item("touchbar:z"),
                                                      from: dictionary)
        XCTAssertEqual(result as NSDictionary, ["touchbar:x": ["Action": 1]] as NSDictionary)
    }

    func testUpdateDictionarySetsTheActionsDictionaryValue() throws {
        let dictionary = NSMutableDictionary(dictionary: ["touchbar:keep": ["Action": 1]])
        let action = try XCTUnwrap(iTermKeyBindingAction.withAction(.ACTION_TEXT,
                                                                    parameter: "f",
                                                                    label: "F",
                                                                    escaping: .none,
                                                                    applyMode: .currentSession))
        iTermTouchbarMappings.update(dictionary, for: try item("touchbar:f"), action: action)
        XCTAssertEqual(dictionary.count, 2)
        XCTAssertEqual(dictionary["touchbar:f"] as? NSDictionary, action.dictionaryValue as NSDictionary)
        XCTAssertNotNil(dictionary["touchbar:keep"])
    }

    // MARK: - Sorting

    // Items come back sorted by their actions' labels, not by identifier.
    func testSortedTouchbarItemsAreOrderedByLabel() throws {
        let dictionary = ["touchbar:1": try actionDictionary(label: "Charlie", text: "c"),
                          "touchbar:2": try actionDictionary(label: "Alpha", text: "a"),
                          "touchbar:3": try actionDictionary(label: "Bravo", text: "b")]
        XCTAssertEqual(sortedIdentifiers(dictionary), ["touchbar:2", "touchbar:3", "touchbar:1"])
    }

    // The labels are compared the way Finder sorts names, so case decides
    // only between labels that are otherwise the same: "apple" sorts before
    // "Banana". The comparison uses the current locale, so the labels are
    // plain Latin letters whose order is the same in every locale.
    func testSortedTouchbarItemsCompareLabelsCaseInsensitively() throws {
        let dictionary = ["touchbar:lower": try actionDictionary(label: "apple", text: "a"),
                          "touchbar:upper": try actionDictionary(label: "Banana", text: "b")]
        XCTAssertEqual(sortedIdentifiers(dictionary), ["touchbar:lower", "touchbar:upper"])
    }

    // An accented letter sorts with its base letter: "Éditer" comes after
    // "apple" and before "Fermer", where a comparison of character codes
    // would put it before "apple" or after "Fermer". The comparison uses the
    // current locale, so the labels start with the letters a, E and F,
    // which Latin-script locales order this way. Those that give "É" a
    // place of its own put it next to "E", not after "F".
    func testSortedTouchbarItemsSortAccentedLettersWithTheirBaseLetters() throws {
        let dictionary = ["touchbar:close": try actionDictionary(label: "Fermer", text: "f"),
                          "touchbar:edit": try actionDictionary(label: "Éditer", text: "e"),
                          "touchbar:apple": try actionDictionary(label: "apple", text: "a")]
        XCTAssertEqual(sortedIdentifiers(dictionary), ["touchbar:apple", "touchbar:edit", "touchbar:close"])
    }

    // Runs of digits in labels compare by their numeric value, so "Item 2"
    // sorts before "Item 10". The labels differ only in ASCII digits, whose
    // numeric order does not depend on the locale.
    func testSortedTouchbarItemsCompareNumbersInLabelsNumerically() throws {
        let dictionary = ["touchbar:ten": try actionDictionary(label: "Item 10", text: "t"),
                          "touchbar:two": try actionDictionary(label: "Item 2", text: "w")]
        XCTAssertEqual(sortedIdentifiers(dictionary), ["touchbar:two", "touchbar:ten"])
    }

    // Items whose labels are equal keep the order of the dictionary's
    // -allKeys, because the sort is stable and runs over -allKeys. That
    // order comes from NSString's hash, which is the same on every launch,
    // and it is not the identifiers' order. The selector is sent with an
    // NSDictionary, as the Objective-C callers send it; a call from Swift
    // would bridge the argument to a Swift dictionary first.
    func testSortedTouchbarItemsKeepTheOrderOfAllKeysForEqualLabels() throws {
        let mutable = NSMutableDictionary()
        for suffix in ["B7A1", "03FF", "Z9", "a12", "4C", "QQ", "m0"] {
            mutable["touchbar:\(suffix)"] = try actionDictionary(label: "Same", text: suffix)
        }
        let dictionary = try XCTUnwrap(mutable.copy() as? NSDictionary)
        let allKeys = try XCTUnwrap(dictionary.allKeys as? [String])
        // Without this, the test could not tell -allKeys order from a sort
        // by identifier.
        XCTAssertNotEqual(allKeys, allKeys.sorted { ($0 as NSString).compare($1) == .orderedAscending })

        let result = (iTermTouchbarMappings.self as AnyObject).perform(NSSelectorFromString("sortedTouchbarItemsInDictionary:"),
                                                                       with: dictionary)
        let items = try XCTUnwrap(result?.takeUnretainedValue() as? [iTermTouchbarItem])
        XCTAssertEqual(items.map(\.identifier), allKeys)
    }

    func testSortedTouchbarItemsOfAnEmptyDictionary() {
        XCTAssertEqual(sortedIdentifiers([:]).count, 0)
    }

    // A key that does not begin with "touchbar:" makes no Touch Bar item, so
    // it is left out of the result.
    func testSortedTouchbarItemsLeaveOutKeysWithoutTheTouchbarPrefix() throws {
        let dictionary = ["touchbar:kept": try actionDictionary(label: "Kept", text: "k"),
                          "other:dropped": try actionDictionary(label: "Dropped", text: "d")]
        XCTAssertEqual(sortedIdentifiers(dictionary), ["touchbar:kept"])
    }

    // An action dictionary with no "Label" entry has the empty label, which
    // sorts before every other label.
    func testSortedTouchbarItemsTreatAMissingLabelAsEmpty() throws {
        let dictionary: [String: [AnyHashable: Any]] = [
            "touchbar:labeled": try actionDictionary(label: "A", text: "a"),
            "touchbar:unlabeled": ["Action": NSNumber(value: 12), "Text": "u"],
        ]
        XCTAssertEqual(sortedIdentifiers(dictionary), ["touchbar:unlabeled", "touchbar:labeled"])
    }
}
