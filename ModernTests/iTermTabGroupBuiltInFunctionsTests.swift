//
//  iTermTabGroupBuiltInFunctionsTests.swift
//  ModernTests
//
//  Characterization tests for iTermTabGroupBuiltInFunctions, which registers
//  four app-scope functions with the shared built-in function registry:
//  iterm2.set_tab_group_name(group_id, name), set_tab_group_color(group_id,
//  color), set_tab_group_collapsed(group_id, collapsed) and
//  set_tab_group_parent(group_id, parent_group_id). Each finds the window
//  that holds a tab of the group and hands the call to it, or completes with
//  an error in the domain com.iterm2.tab-group, code 1, when no window does.
//  The class is found by its runtime name and its methods are sent by
//  selector, the way the registry reaches them. Each test replaces the
//  shared registry's functions and restores them afterwards. The path that
//  reaches a window needs a real window with a tab group and is not reached
//  here.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The class methods of the unit's class, sent by name through AnyObject.
@objc private protocol TabGroupBuiltInFunctionsSelectors {
    @objc(registerBuiltInFunction)
    func registerBySelector()

    @objc(terminalForTabGroupID:)
    func terminalBySelector(groupID: NSString?) -> AnyObject?

    @objc(noSuchGroupError)
    func noSuchGroupErrorBySelector() -> NSError
}

final class iTermTabGroupBuiltInFunctionsTests: XCTestCase {
    private let unitClassName = "iTermTabGroupBuiltInFunctions"
    private let domain = "com.iterm2.tab-group"
    // A group ID shaped like a real one (a UUID) that no group has.
    private let unusedGroupID = "6F1C7F0E-2B7A-4E43-9A57-000000000000"
    private var savedRegistry: Any?

    // A function's name and its second argument's name and class.
    private struct GroupFunction {
        let name: String
        let argument: String
        let argumentClass: AnyClass
    }

    private let functions = [
        GroupFunction(name: "set_tab_group_name", argument: "name", argumentClass: NSString.self),
        GroupFunction(name: "set_tab_group_color", argument: "color", argumentClass: NSString.self),
        GroupFunction(name: "set_tab_group_collapsed", argument: "collapsed", argumentClass: NSNumber.self),
        GroupFunction(name: "set_tab_group_parent", argument: "parent_group_id", argumentClass: NSString.self),
    ]

    override func setUp() {
        super.setUp()
        savedRegistry = iTermBuiltInFunctions.sharedInstance().savedState()
        iTermBuiltInFunctions.sharedInstance().restoreState(NSMutableDictionary())
    }

    override func tearDown() {
        if let savedRegistry {
            iTermBuiltInFunctions.sharedInstance().restoreState(savedRegistry)
        }
        super.tearDown()
    }

    private func unitClass() throws -> AnyObject {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        return cls
    }

    private func register() throws {
        let cls = try unitClass()
        let sent: Void? = cls.registerBySelector?()
        XCTAssertNotNil(sent)
    }

    private func value(for argumentClass: AnyClass) -> Any {
        return argumentClass === NSNumber.self ? NSNumber(value: true) : "x"
    }

    private struct Outcome {
        var called = 0
        var result: Any?
        var error: NSError?
    }

    private func call(_ name: String,
                      _ parameters: [String: Any],
                      sideEffectsAllowed: Bool = true) -> Outcome {
        var outcome = Outcome()
        iTermBuiltInFunctions.sharedInstance().callFunction(withName: name,
                                                            namespace: "iterm2",
                                                            parameters: parameters,
                                                            scope: iTermVariableScope(),
                                                            sideEffectsAllowed: sideEffectsAllowed) { result, error in
            outcome.called += 1
            outcome.result = result
            outcome.error = error as NSError?
        }
        return outcome
    }

    // The description is looked up in the app's strings, so the expected
    // text is looked up the same way rather than written in English.
    private var noSuchGroupDescription: String {
        return Bundle.main.localizedString(forKey: "TabGroup.NoSuchGroup",
                                           value: "No such tab group",
                                           table: nil)
    }

    private func assertNoSuchGroup(_ outcome: Outcome,
                                   _ message: String,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) {
        XCTAssertEqual(outcome.called, 1, message, file: file, line: line)
        XCTAssertNil(outcome.result, message, file: file, line: line)
        XCTAssertEqual(outcome.error?.domain, domain, message, file: file, line: line)
        XCTAssertEqual(outcome.error?.code, 1, message, file: file, line: line)
        XCTAssertEqual(outcome.error?.localizedDescription, noSuchGroupDescription, message, file: file, line: line)
        XCTAssertEqual(outcome.error?.userInfo.count, 1, message, file: file, line: line)
    }

    private func encoding(_ method: Method?) -> String? {
        guard let method, let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    // MARK: - The runtime interface

    func testClassAndSelectors() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls.superclass() === NSObject.self)
        let expected = [
            "registerBuiltInFunction": "v16@0:8",
            "registerSetName": "v16@0:8",
            "registerSetColor": "v16@0:8",
            "registerSetCollapsed": "v16@0:8",
            "registerSetParent": "v16@0:8",
            "terminalForTabGroupID:": "@24@0:8@16",
            "noSuchGroupError": "@16@0:8",
        ]
        for (name, types) in expected {
            XCTAssertEqual(encoding(class_getClassMethod(cls, NSSelectorFromString(name))), types, name)
        }
    }

    // MARK: - Registration

    func testRegistersFourFunctionsInTheITerm2Namespace() throws {
        try register()
        let state = try XCTUnwrap(iTermBuiltInFunctions.sharedInstance().savedState() as? NSDictionary)
        XCTAssertEqual(Set(state.allKeys.compactMap { $0 as? String }),
                       Set(functions.map { "iterm2.\($0.name)" }))
        for entry in functions {
            let name = entry.name
            let registered = try XCTUnwrap(state["iterm2.\(name)"] as? [iTermBuiltInFunction], name)
            XCTAssertEqual(registered.count, 1, name)
            let function = try XCTUnwrap(registered.first, name)
            XCTAssertEqual(function.name, name)
            XCTAssertEqual(Set(function.argumentsAndTypes.keys), ["group_id", entry.argument], name)
            XCTAssertTrue(function.argumentsAndTypes["group_id"] === NSString.self, name)
            XCTAssertTrue(function.argumentsAndTypes[entry.argument] === entry.argumentClass, name)
            XCTAssertEqual(function.optionalArguments, [], name)
            XCTAssertEqual(function.defaultValues, [:], name)
            XCTAssertEqual(function.sideEffectsPlaceholder, "[\(name)]", name)
        }
    }

    func testWithoutSideEffectsEachFunctionGivesItsPlaceholder() throws {
        try register()
        for entry in functions {
            let name = entry.name
            let outcome = call(name,
                               ["group_id": unusedGroupID, entry.argument: value(for: entry.argumentClass)],
                               sideEffectsAllowed: false)
            XCTAssertEqual(outcome.called, 1, name)
            XCTAssertEqual(outcome.result as? String, "[\(name)]", name)
            XCTAssertNil(outcome.error, name)
        }
    }

    // MARK: - A group no window holds

    func testAnUnknownGroupGivesNoSuchGroup() throws {
        try register()
        for entry in functions {
            let name = entry.name
            assertNoSuchGroup(call(name, ["group_id": unusedGroupID, entry.argument: value(for: entry.argumentClass)]), name)
        }
    }

    func testAnEmptyGroupIDGivesNoSuchGroup() throws {
        try register()
        for entry in functions {
            let name = entry.name
            assertNoSuchGroup(call(name, ["group_id": "", entry.argument: value(for: entry.argumentClass)]), name)
        }
    }

    func testAWrongTypedArgumentIsRejectedByTheRegistry() throws {
        try register()
        for entry in functions {
            let name = entry.name
            let wrong: Any = entry.argumentClass === NSNumber.self ? "x" : NSNumber(value: 1)
            let outcome = call(name, ["group_id": unusedGroupID, entry.argument: wrong])
            XCTAssertEqual(outcome.called, 1, name)
            XCTAssertEqual(outcome.error?.domain, "com.iterm2.bif", name)
            XCTAssertEqual(outcome.error?.code, 2, name)
        }
    }

    // MARK: - The class methods behind the functions

    func testNoWindowHoldsAnUnknownEmptyOrNilGroup() throws {
        let cls = try unitClass()
        for groupID in [unusedGroupID, "", nil] as [String?] {
            let found: AnyObject?? = cls.terminalBySelector?(groupID: groupID as NSString?)
            guard case .some(let terminal) = found else {
                XCTFail("not sent for \(groupID ?? "nil")")
                continue
            }
            XCTAssertTrue(terminal == nil, groupID ?? "nil")
        }
    }

    func testNoSuchGroupError() throws {
        let cls = try unitClass()
        let error = try XCTUnwrap(cls.noSuchGroupErrorBySelector?())
        assertNoSuchGroup(Outcome(called: 1, result: nil, error: error), "direct")
    }
}
