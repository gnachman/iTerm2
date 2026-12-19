//
//  iTermRecordedVariableTests.swift
//  ModernTests
//
//  iTermRecordedVariable is one remembered variable name for autocompletion: a terminal name
//  (a value) or a nonterminal name (a scope that leads to another suggestion context).
//  iTermVariableHistory keeps every record in the user default NoSyncRecordedVariables, as
//  the dictionary that -dictionaryValue makes and -initWithDictionary: reads, so these tests
//  pin that dictionary's keys and value types in both directions, including dictionaries
//  that lack a key or hold a value of another type, and every dictionary in the stored-state
//  corpus written by iTerm2 3.4.0 to 3.7.8. Nothing here reads or writes user defaults.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermRecordedVariableTests: XCTestCase {
    private let noContext = iTermVariablesSuggestionContext(rawValue: 0)

    private func isBoolean(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else {
            return false
        }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    // MARK: - Initializers

    func testTerminalInitializer() {
        let record = iTermRecordedVariable(terminalWithName: "session.name")
        XCTAssertEqual(record.name, "session.name")
        XCTAssertTrue(record.isTerminal)
        XCTAssertEqual(record.nonterminalContext.rawValue, 0)
    }

    func testNonterminalInitializer() {
        let record = iTermRecordedVariable(nonterminalWithName: "tab", context: .tab)
        XCTAssertEqual(record.name, "tab")
        XCTAssertFalse(record.isTerminal)
        XCTAssertEqual(record.nonterminalContext, .tab)
    }

    // MARK: - recordByPrependingPath:

    func testPrependingPathToTerminalRecord() {
        let record = iTermRecordedVariable(terminalWithName: "pid")
        let prefixed = record.record(byPrependingPath: "iterm2.")
        XCTAssertEqual(prefixed.name, "iterm2.pid")
        XCTAssertTrue(prefixed.isTerminal)
        XCTAssertEqual(prefixed.nonterminalContext.rawValue, 0)
        XCTAssertFalse(prefixed === record)
        XCTAssertEqual(record.name, "pid")
    }

    func testPrependingPathToNonterminalRecordKeepsItsContext() {
        let record = iTermRecordedVariable(nonterminalWithName: "currentSession", context: .session)
        let prefixed = record.record(byPrependingPath: "tab.")
        XCTAssertEqual(prefixed.name, "tab.currentSession")
        XCTAssertFalse(prefixed.isTerminal)
        XCTAssertEqual(prefixed.nonterminalContext, .session)
        XCTAssertEqual(record.name, "currentSession")
    }

    // MARK: - dictionaryValue

    func testDictionaryValueOfTerminalRecord() {
        let dict = iTermRecordedVariable(terminalWithName: "hostname").dictionaryValue()
        XCTAssertEqual(Set(dict.keys.compactMap { $0 as? String }), ["name", "isTerminal", "nonterminalContext"])
        XCTAssertEqual(dict.count, 3)
        XCTAssertEqual(dict["name"] as? String, "hostname")
        XCTAssertTrue(isBoolean(dict["isTerminal"]), "isTerminal must be written as a boolean")
        XCTAssertEqual((dict["isTerminal"] as? NSNumber)?.boolValue, true)
        XCTAssertFalse(isBoolean(dict["nonterminalContext"]), "nonterminalContext must be written as an integer")
        XCTAssertEqual((dict["nonterminalContext"] as? NSNumber)?.uint64Value, 0)
    }

    func testDictionaryValueOfNonterminalRecord() {
        let context: iTermVariablesSuggestionContext = [.session, .window]
        let dict = iTermRecordedVariable(nonterminalWithName: "window", context: context).dictionaryValue()
        XCTAssertEqual(Set(dict.keys.compactMap { $0 as? String }), ["name", "isTerminal", "nonterminalContext"])
        XCTAssertEqual(dict.count, 3)
        XCTAssertEqual(dict["name"] as? String, "window")
        XCTAssertTrue(isBoolean(dict["isTerminal"]), "isTerminal must be written as a boolean")
        XCTAssertEqual((dict["isTerminal"] as? NSNumber)?.boolValue, false)
        XCTAssertFalse(isBoolean(dict["nonterminalContext"]), "nonterminalContext must be written as an integer")
        XCTAssertEqual((dict["nonterminalContext"] as? NSNumber)?.uint64Value, 17)
    }

    // The user default holds an array of these dictionaries. Its property list form is exact:
    // a boolean for isTerminal and an integer for nonterminalContext.
    func testDictionaryValuePropertyListForm() throws {
        let records = [iTermRecordedVariable(terminalWithName: "path"),
                       iTermRecordedVariable(nonterminalWithName: "iterm2", context: .app)]
        let data = try PropertyListSerialization.data(fromPropertyList: records.map { $0.dictionaryValue() },
                                                      format: .xml,
                                                      options: 0)
        let xml = String(decoding: data, as: UTF8.self)
        let body = """
            <array>
            \t<dict>
            \t\t<key>isTerminal</key>
            \t\t<true/>
            \t\t<key>name</key>
            \t\t<string>path</string>
            \t\t<key>nonterminalContext</key>
            \t\t<integer>0</integer>
            \t</dict>
            \t<dict>
            \t\t<key>isTerminal</key>
            \t\t<false/>
            \t\t<key>name</key>
            \t\t<string>iterm2</string>
            \t\t<key>nonterminalContext</key>
            \t\t<integer>4</integer>
            \t</dict>
            </array>
            """
        XCTAssertTrue(xml.contains(body), xml)
    }

    // MARK: - initWithDictionary:

    func testInitWithTerminalDictionary() {
        let record = iTermRecordedVariable(dictionary: ["name": "jobName",
                                                        "isTerminal": true,
                                                        "nonterminalContext": 0])
        XCTAssertEqual(record.name, "jobName")
        XCTAssertTrue(record.isTerminal)
        XCTAssertEqual(record.nonterminalContext.rawValue, 0)
    }

    func testInitWithNonterminalDictionary() {
        let record = iTermRecordedVariable(dictionary: ["name": "parentSession",
                                                        "isTerminal": false,
                                                        "nonterminalContext": 1])
        XCTAssertEqual(record.name, "parentSession")
        XCTAssertFalse(record.isTerminal)
        XCTAssertEqual(record.nonterminalContext, .session)
    }

    // A terminal record never has a context, whatever the dictionary says.
    func testInitWithTerminalDictionaryIgnoresStoredContext() {
        let record = iTermRecordedVariable(dictionary: ["name": "x",
                                                        "isTerminal": true,
                                                        "nonterminalContext": 4])
        XCTAssertTrue(record.isTerminal)
        XCTAssertEqual(record.nonterminalContext.rawValue, 0)
        XCTAssertTrue(record.isEqual(iTermRecordedVariable(terminalWithName: "x")))
    }

    func testInitWithDictionaryLackingIsTerminalMakesNonterminal() {
        let record = iTermRecordedVariable(dictionary: ["name": "tab", "nonterminalContext": 2])
        XCTAssertEqual(record.name, "tab")
        XCTAssertFalse(record.isTerminal)
        XCTAssertEqual(record.nonterminalContext, .tab)
    }

    func testInitWithDictionaryLackingContextHasNoContext() {
        let record = iTermRecordedVariable(dictionary: ["name": "tab", "isTerminal": false])
        XCTAssertFalse(record.isTerminal)
        XCTAssertEqual(record.nonterminalContext.rawValue, 0)
    }

    func testInitWithDictionaryHoldingOnlyName() {
        let record = iTermRecordedVariable(dictionary: ["name": "lonely"])
        XCTAssertEqual(record.name, "lonely")
        XCTAssertFalse(record.isTerminal)
        XCTAssertEqual(record.nonterminalContext.rawValue, 0)
    }

    // isTerminal is read with -boolValue, so any nonzero number and any string that
    // -[NSString boolValue] accepts make a terminal record.
    func testInitWithDictionaryReadsIsTerminalAsBoolValue() {
        let cases: [(Any, Bool)] = [(NSNumber(value: 2), true),
                                    (NSNumber(value: 1), true),
                                    (NSNumber(value: 0), false),
                                    ("true", true),
                                    ("1", true),
                                    ("no", false)]
        for (value, expected) in cases {
            let record = iTermRecordedVariable(dictionary: ["name": "n",
                                                            "isTerminal": value,
                                                            "nonterminalContext": 2])
            XCTAssertEqual(record.isTerminal, expected, "isTerminal = \(value)")
            XCTAssertEqual(record.nonterminalContext.rawValue, expected ? 0 : 2, "isTerminal = \(value)")
        }
    }

    // nonterminalContext is read with -unsignedIntegerValue, so any number works and a
    // fraction is truncated.
    func testInitWithDictionaryReadsContextAsUnsignedIntegerValue() {
        let cases: [(NSNumber, UInt)] = [(NSNumber(value: Int32(16)), 16),
                                         (NSNumber(value: UInt64(1) << 40), UInt(1) << 40),
                                         (NSNumber(value: 4.0), 4),
                                         (NSNumber(value: 2.5), 2)]
        for (value, expected) in cases {
            let record = iTermRecordedVariable(dictionary: ["name": "n",
                                                            "isTerminal": false,
                                                            "nonterminalContext": value])
            XCTAssertEqual(record.nonterminalContext.rawValue, expected, "nonterminalContext = \(value)")
        }
    }

    // Every recorded variable that iTerm2 3.4.0 to 3.7.8 saved reads back to a record whose
    // dictionaryValue is the saved dictionary, with the same value types.
    func testStoredStateCorpusRoundTrips() throws {
        let corpus = BindingRepository.url("tests/stored-state-corpus")
        let versions = try FileManager.default.contentsOfDirectory(atPath: corpus.path).sorted()
        var checked = 0
        for version in versions {
            let plistURL = corpus.appendingPathComponent(version)
                .appendingPathComponent("home/Library/Preferences/com.googlecode.iterm2.plist")
            guard FileManager.default.fileExists(atPath: plistURL.path) else {
                continue
            }
            let plist = try PropertyListSerialization.propertyList(from: try Data(contentsOf: plistURL),
                                                                   format: nil)
            let prefs = try XCTUnwrap(plist as? NSDictionary, version)
            let recorded = try XCTUnwrap(prefs["NoSyncRecordedVariables"] as? NSDictionary, version)
            for (_, value) in recorded {
                let entries = try XCTUnwrap(value as? [NSDictionary], version)
                for entry in entries {
                    let stored = try XCTUnwrap(entry as? [AnyHashable: Any], version)
                    let record = iTermRecordedVariable(dictionary: stored)
                    XCTAssertEqual(record.name, entry["name"] as? String, version)
                    XCTAssertEqual(record.isTerminal, (entry["isTerminal"] as? NSNumber)?.boolValue, version)
                    let encoded = record.dictionaryValue() as NSDictionary
                    XCTAssertEqual(encoded, entry, version)
                    XCTAssertTrue(isBoolean(encoded["isTerminal"]), "\(version) \(entry)")
                    XCTAssertFalse(isBoolean(encoded["nonterminalContext"]), "\(version) \(entry)")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 1000)
    }

    // MARK: - Equality and hash

    func testHashIsTheNameHash() {
        let name = "session.columns"
        XCTAssertEqual(iTermRecordedVariable(terminalWithName: name).hash, (name as NSString).hash)
        XCTAssertEqual(iTermRecordedVariable(nonterminalWithName: name, context: .window).hash,
                       (name as NSString).hash)
    }

    func testEquality() {
        let terminal = iTermRecordedVariable(terminalWithName: "a")
        XCTAssertTrue(terminal.isEqual(iTermRecordedVariable(terminalWithName: "a")))
        XCTAssertFalse(terminal.isEqual(iTermRecordedVariable(terminalWithName: "b")))
        XCTAssertFalse(terminal.isEqual(iTermRecordedVariable(nonterminalWithName: "a", context: noContext)))

        let nonterminal = iTermRecordedVariable(nonterminalWithName: "a", context: .tab)
        XCTAssertTrue(nonterminal.isEqual(iTermRecordedVariable(nonterminalWithName: "a", context: .tab)))
        XCTAssertFalse(nonterminal.isEqual(iTermRecordedVariable(nonterminalWithName: "a", context: .session)))
        XCTAssertFalse(nonterminal.isEqual(iTermRecordedVariable(nonterminalWithName: "b", context: .tab)))

        XCTAssertFalse(terminal.isEqual("a"))
        XCTAssertFalse(terminal.isEqual(NSNull()))
        XCTAssertFalse(terminal.isEqual(nil))
    }

    // Names compare as NSString does, code unit by code unit, so a precomposed and a decomposed
    // spelling of the same text are different records, as their different hashes require.
    func testNamesCompareByCodeUnits() {
        let precomposed = "caf\u{e9}"
        let decomposed = "cafe\u{301}"
        XCTAssertFalse(iTermRecordedVariable(terminalWithName: precomposed)
            .isEqual(iTermRecordedVariable(terminalWithName: decomposed)))
        XCTAssertTrue(iTermRecordedVariable(terminalWithName: decomposed)
            .isEqual(iTermRecordedVariable(terminalWithName: decomposed)))
    }

    // iTermVariableHistory keeps records in sets and asks whether a new record is already there.
    func testSetMembershipUsesEqualityAndHash() {
        let set = NSMutableSet()
        set.add(iTermRecordedVariable(terminalWithName: "a"))
        set.add(iTermRecordedVariable(nonterminalWithName: "a", context: .tab))
        XCTAssertTrue(set.contains(iTermRecordedVariable(terminalWithName: "a")))
        XCTAssertTrue(set.contains(iTermRecordedVariable(nonterminalWithName: "a", context: .tab)))
        XCTAssertFalse(set.contains(iTermRecordedVariable(nonterminalWithName: "a", context: .app)))
        set.add(iTermRecordedVariable(terminalWithName: "a"))
        XCTAssertEqual(set.count, 2)
    }

    // MARK: - description

    func testDescriptionOfTerminalRecord() {
        let record = iTermRecordedVariable(terminalWithName: "rows")
        XCTAssertEqual(record.description,
                       String(format: "<iTermRecordedVariable: %p name=rows terminal>", record))
    }

    func testDescriptionOfNonterminalRecord() {
        let record = iTermRecordedVariable(nonterminalWithName: "tab", context: [.session, .tab])
        XCTAssertEqual(record.description,
                       String(format: "<iTermRecordedVariable: %p name=tab nonterminal Session|Tab>", record))
        let none = iTermRecordedVariable(nonterminalWithName: "x", context: noContext)
        XCTAssertEqual(none.description,
                       String(format: "<iTermRecordedVariable: %p name=x nonterminal None>", none))
    }
}
