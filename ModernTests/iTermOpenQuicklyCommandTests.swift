//
//  iTermOpenQuicklyCommandTests.swift
//  ModernTests
//
//  Characterization tests for iTermOpenQuicklyCommand and its subclasses.
//
//  Open Quickly accepts a query that starts with a slash and a one-letter
//  command, such as “/p work”, to restrict its results to one kind of item.
//  Each command is a subclass of iTermOpenQuicklyCommand. Its class methods
//  give the command letter, a description of the restriction, and the tip
//  title and detail that Open Quickly shows for an empty query. Its instance
//  methods say which kinds of item the command lets Open Quickly offer, and
//  its text property holds the query that follows the command letter.
//  iTermOpenQuicklyNoCommand is used for a query without a command and
//  offers every kind of item.
//
//  iTermOpenQuicklyModel keeps the command classes in an array of Class
//  objects and sends them +command, +tipTitle, +tipDetail and +alloc by
//  name, so several tests below send the class methods through the
//  Objective-C runtime as well as calling them from Swift.
//

import Foundation
import XCTest
@testable import iTerm2SharedARC

final class iTermOpenQuicklyCommandTests: XCTestCase {
    // The capabilities that every command answers with a method returning a
    // Boolean, by selector name, each with a closure that sends that method
    // through the Objective-C runtime (a method looked up on AnyObject is
    // sent with objc_msgSend), as the model's id<iTermOpenQuicklyCommand>
    // sends do. supportsOpenArrangement: is checked separately because it
    // also writes to an out parameter.
    private static let capabilities: [(name: String, send: (AnyObject) -> Bool?)] = [
        ("supportsSessionLocation", { $0.supportsSessionLocation?() }),
        ("supportsWindowLocation", { $0.supportsWindowLocation?() }),
        ("supportsCreateNewTab", { $0.supportsCreateNewTab?() }),
        ("supportsChangeProfile", { $0.supportsChangeProfile?() }),
        ("supportsScript", { $0.supportsScript?() }),
        ("supportsColorPreset", { $0.supportsColorPreset?() }),
        ("supportsAction", { $0.supportsAction?() }),
        ("supportsSnippet", { $0.supportsSnippet?() }),
        ("supportsNamedMarks", { $0.supportsNamedMarks?() }),
        ("supportsMenuItems", { $0.supportsMenuItems?() }),
        ("supportsBookmarks", { $0.supportsBookmarks?() }),
        ("supportsURLs", { $0.supportsURLs?() }),
    ]

    // The command classes in the order iTermOpenQuicklyModel lists them.
    private static let modelCommandClassNames = [
        "iTermOpenQuicklyInTabsWindowArrangementCommand",
        "iTermOpenQuicklyWindowArrangementCommand",
        "iTermOpenQuicklySearchSessionsCommand",
        "iTermOpenQuicklySwitchProfileCommand",
        "iTermOpenQuicklySearchWindowsCommand",
        "iTermOpenQuicklyCreateTabCommand",
        "iTermOpenQuicklyColorPresetCommand",
        "iTermOpenQuicklyScriptCommand",
        "iTermOpenQuicklyActionCommand",
        "iTermOpenQuicklySnippetCommand",
        "iTermOpenQuicklyBookmarkCommand",
    ]

    // What supportsOpenArrangement: does: its result, and the value left in
    // the out parameter when the caller set it to true and to false first.
    private struct ArrangementAnswer: Equatable {
        var result: Bool
        var flagAfterTrue: Bool
        var flagAfterFalse: Bool

        static let declines = ArrangementAnswer(result: false, flagAfterTrue: true, flagAfterFalse: false)
        static let inWindows = ArrangementAnswer(result: true, flagAfterTrue: false, flagAfterFalse: false)
        static let inTabs = ArrangementAnswer(result: true, flagAfterTrue: true, flagAfterFalse: true)
    }

    // Returns the capabilities for which the command answers true, by
    // selector name.
    private func supportedCapabilities(_ command: iTermOpenQuicklyCommand) -> Set<String> {
        var result = Set<String>()
        for capability in Self.capabilities {
            let answer = capability.send(command)
            XCTAssertNotNil(answer, "\(type(of: command)) responds to \(capability.name)")
            if answer == true {
                result.insert(capability.name)
            }
        }
        return result
    }

    private func arrangementAnswer(_ command: iTermOpenQuicklyCommand) -> ArrangementAnswer {
        var flagAfterTrue = ObjCBool(true)
        // SWIFT-MIGRATION-SHIM: supportsOpenArrangement: takes the flag by pointer because iTermOpenQuicklyModel, in Objective-C, passes the address of a BOOL.
        let result = command.supportsOpenArrangement(&flagAfterTrue)
        var flagAfterFalse = ObjCBool(false)
        // SWIFT-MIGRATION-SHIM: supportsOpenArrangement: takes the flag by pointer because iTermOpenQuicklyModel, in Objective-C, passes the address of a BOOL.
        let secondResult = command.supportsOpenArrangement(&flagAfterFalse)
        XCTAssertEqual(result, secondResult, "\(type(of: command)) gives the same answer twice")
        return ArrangementAnswer(result: result,
                                 flagAfterTrue: flagAfterTrue.boolValue,
                                 flagAfterFalse: flagAfterFalse.boolValue)
    }

    // Returns the class object named className. A class method looked up on
    // it as AnyClass is sent with objc_msgSend, as the model sends class
    // methods through its array of Class objects.
    private func classObject(named className: String) -> AnyClass? {
        let cls: AnyClass? = NSClassFromString(className)
        XCTAssertNotNil(cls, "No class named \(className)")
        return cls
    }

    // Checks the class methods of one command class, called both from Swift
    // and by selector through the runtime.
    private func checkClassMembers(_ cls: iTermOpenQuicklyCommand.Type,
                                   name: String,
                                   command: String?,
                                   restriction: String?,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) {
        let expectedTitle = "Tip: Start your query with “/\(command ?? "(null)")”"
        let expectedDetail = "Restricts results to \(restriction ?? "(null)")"

        XCTAssertEqual(cls.command(), command, "\(name) command", file: file, line: line)
        XCTAssertEqual(cls.restrictionDescription(), restriction, "\(name) restrictionDescription", file: file, line: line)
        XCTAssertEqual(cls.tipTitle(), expectedTitle, "\(name) tipTitle", file: file, line: line)
        XCTAssertEqual(cls.tipDetail(), expectedDetail, "\(name) tipDetail", file: file, line: line)

        let receiver = classObject(named: name)
        let sentCommand: String? = receiver?.command?() ?? nil
        let sentRestriction: String? = receiver?.restrictionDescription?() ?? nil
        let sentTitle: String? = receiver?.tipTitle?()
        let sentDetail: String? = receiver?.tipDetail?()
        XCTAssertEqual(sentCommand, command, "\(name) +command by selector", file: file, line: line)
        XCTAssertEqual(sentRestriction, restriction, "\(name) +restrictionDescription by selector", file: file, line: line)
        XCTAssertEqual(sentTitle, expectedTitle, "\(name) +tipTitle by selector", file: file, line: line)
        XCTAssertEqual(sentDetail, expectedDetail, "\(name) +tipDetail by selector", file: file, line: line)
    }

    // Checks the capabilities of a new instance of one command class.
    private func checkCapabilities(_ command: iTermOpenQuicklyCommand,
                                   supported: Set<String>,
                                   arrangement: ArrangementAnswer,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) {
        XCTAssertEqual(supportedCapabilities(command), supported, "\(type(of: command)) capabilities", file: file, line: line)
        XCTAssertEqual(arrangementAnswer(command), arrangement, "\(type(of: command)) supportsOpenArrangement:", file: file, line: line)
    }

    // MARK: - Class members

    func testBaseClassHasNoCommandAndItsTipsFormatNil() {
        // The base class answers nil for its command and restriction, and the
        // tips format that nil as “(null)”, as a %@ format does.
        checkClassMembers(iTermOpenQuicklyCommand.self, name: "iTermOpenQuicklyCommand", command: nil, restriction: nil)
    }

    func testNoCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklyNoCommand.self, name: "iTermOpenQuicklyNoCommand", command: nil, restriction: nil)
    }

    func testInTabsWindowArrangementCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklyInTabsWindowArrangementCommand.self,
                          name: "iTermOpenQuicklyInTabsWindowArrangementCommand",
                          command: "A",
                          restriction: "window arrangements that open in tabs")
    }

    func testWindowArrangementCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklyWindowArrangementCommand.self,
                          name: "iTermOpenQuicklyWindowArrangementCommand",
                          command: "a",
                          restriction: "window arrangements")
    }

    func testSearchSessionsCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklySearchSessionsCommand.self,
                          name: "iTermOpenQuicklySearchSessionsCommand",
                          command: "f",
                          restriction: "existing sessions")
    }

    func testSearchWindowsCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklySearchWindowsCommand.self,
                          name: "iTermOpenQuicklySearchWindowsCommand",
                          command: "w",
                          restriction: "existing windows")
    }

    func testSwitchProfileCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklySwitchProfileCommand.self,
                          name: "iTermOpenQuicklySwitchProfileCommand",
                          command: "p",
                          restriction: "switch profiles")
    }

    func testCreateTabCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklyCreateTabCommand.self,
                          name: "iTermOpenQuicklyCreateTabCommand",
                          command: "t",
                          restriction: "create tab")
    }

    func testScriptCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklyScriptCommand.self,
                          name: "iTermOpenQuicklyScriptCommand",
                          command: "s",
                          restriction: "run script")
    }

    func testColorPresetCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklyColorPresetCommand.self,
                          name: "iTermOpenQuicklyColorPresetCommand",
                          command: "c",
                          restriction: "load color preset")
    }

    func testActionCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklyActionCommand.self,
                          name: "iTermOpenQuicklyActionCommand",
                          command: ":",
                          restriction: "perform action")
    }

    func testSnippetCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklySnippetCommand.self,
                          name: "iTermOpenQuicklySnippetCommand",
                          command: ".",
                          restriction: "send snippet")
    }

    func testBookmarkCommandClassMembers() {
        checkClassMembers(iTermOpenQuicklyBookmarkCommand.self,
                          name: "iTermOpenQuicklyBookmarkCommand",
                          command: "b",
                          restriction: "open bookmark")
    }

    func testCommandLettersOfTheModelsClassesAreDistinct() {
        // The model picks the first class whose letter matches the query, so
        // each letter must belong to one class only. The letters differ in
        // case only for the two arrangement commands.
        let letters: [String?] = Self.modelCommandClassNames.map { classObject(named: $0)?.command?() ?? nil }
        XCTAssertEqual(letters, ["A", "a", "f", "p", "w", "t", "c", "s", ":", ".", "b"])
    }

    // MARK: - Capabilities

    func testBaseClassSupportsNothing() {
        checkCapabilities(iTermOpenQuicklyCommand(), supported: [], arrangement: .declines)
    }

    func testNoCommandSupportsEverything() {
        checkCapabilities(iTermOpenQuicklyNoCommand(),
                          supported: Set(Self.capabilities.map(\.name)),
                          arrangement: .inWindows)
    }

    func testInTabsWindowArrangementCommandSupportsArrangementsInTabs() {
        checkCapabilities(iTermOpenQuicklyInTabsWindowArrangementCommand(), supported: [], arrangement: .inTabs)
    }

    func testWindowArrangementCommandSupportsArrangementsInWindows() {
        checkCapabilities(iTermOpenQuicklyWindowArrangementCommand(), supported: [], arrangement: .inWindows)
    }

    func testSearchSessionsCommandSupportsSessionLocation() {
        checkCapabilities(iTermOpenQuicklySearchSessionsCommand(),
                          supported: ["supportsSessionLocation"],
                          arrangement: .declines)
    }

    func testSearchWindowsCommandSupportsWindowLocation() {
        checkCapabilities(iTermOpenQuicklySearchWindowsCommand(),
                          supported: ["supportsWindowLocation"],
                          arrangement: .declines)
    }

    func testSwitchProfileCommandSupportsChangeProfile() {
        checkCapabilities(iTermOpenQuicklySwitchProfileCommand(),
                          supported: ["supportsChangeProfile"],
                          arrangement: .declines)
    }

    func testCreateTabCommandSupportsCreateNewTab() {
        checkCapabilities(iTermOpenQuicklyCreateTabCommand(),
                          supported: ["supportsCreateNewTab"],
                          arrangement: .declines)
    }

    func testScriptCommandSupportsScript() {
        checkCapabilities(iTermOpenQuicklyScriptCommand(),
                          supported: ["supportsScript"],
                          arrangement: .declines)
    }

    func testColorPresetCommandSupportsColorPreset() {
        checkCapabilities(iTermOpenQuicklyColorPresetCommand(),
                          supported: ["supportsColorPreset"],
                          arrangement: .declines)
    }

    func testActionCommandSupportsAction() {
        checkCapabilities(iTermOpenQuicklyActionCommand(),
                          supported: ["supportsAction"],
                          arrangement: .declines)
    }

    func testSnippetCommandSupportsSnippet() {
        checkCapabilities(iTermOpenQuicklySnippetCommand(),
                          supported: ["supportsSnippet"],
                          arrangement: .declines)
    }

    func testBookmarkCommandSupportsBookmarks() {
        checkCapabilities(iTermOpenQuicklyBookmarkCommand(),
                          supported: ["supportsBookmarks"],
                          arrangement: .declines)
    }

    // MARK: - Runtime shape

    func testEveryCommandClassIsASubclassOfTheBaseAndAdoptsTheProtocol() throws {
        // +conformsToProtocol: also looks at the superclasses, so a subclass
        // conforms through the base class's adoption.
        let commandProtocol = try XCTUnwrap(NSProtocolFromString("iTermOpenQuicklyCommand"))
        let base = try XCTUnwrap(NSClassFromString("iTermOpenQuicklyCommand") as? NSObject.Type)
        XCTAssertTrue(base.conforms(to: commandProtocol))
        XCTAssertTrue(class_getSuperclass(base) == NSObject.self)
        for name in Self.modelCommandClassNames + ["iTermOpenQuicklyNoCommand"] {
            let cls = try XCTUnwrap(NSClassFromString(name) as? NSObject.Type, name)
            XCTAssertTrue(class_getSuperclass(cls) == base, "\(name) superclass")
            XCTAssertTrue(cls.conforms(to: commandProtocol), "\(name) conforms")
        }
    }

    func testInstancesMadeThroughClassObjectsAreOfThatClass() throws {
        // The model makes a command with [[commandClass alloc] init].
        for name in Self.modelCommandClassNames + ["iTermOpenQuicklyNoCommand"] {
            let cls = try XCTUnwrap(NSClassFromString(name) as? NSObject.Type, name)
            let instance = cls.init()
            XCTAssertEqual(NSStringFromClass(type(of: instance)), name)
            XCTAssertNil((instance as? iTermOpenQuicklyCommand)?.text, "\(name) text starts nil")
        }
    }

    // MARK: - Text

    func testTextStartsNilAndKeepsWhatIsSet() {
        let command = iTermOpenQuicklySwitchProfileCommand()
        XCTAssertNil(command.text)
        command.text = "work"
        XCTAssertEqual(command.text, "work")
        command.text = ""
        XCTAssertEqual(command.text, "")
        command.text = nil
        XCTAssertNil(command.text)
    }

    func testTextIsCopiedWhenSetFromObjectiveC() {
        // The model sets text with a string it made; a mutable string set
        // through the runtime is copied, so changing it later does not
        // change the command's text.
        let command = iTermOpenQuicklyNoCommand()
        let mutable = NSMutableString(string: "a long query that is not a tagged pointer")
        _ = command.perform(NSSelectorFromString("setText:"), with: mutable)
        mutable.append(" and more")
        XCTAssertEqual(command.text, "a long query that is not a tagged pointer")
        // A property looked up on AnyObject is read with objc_msgSend.
        let fetched: String? = (command as AnyObject).text ?? nil
        XCTAssertEqual(fetched, "a long query that is not a tagged pointer")
    }

    // MARK: - Lifetime

    func testCommandIsFreedWhenItsLastReferenceGoes() {
        weak var weakCommand: iTermOpenQuicklyCommand?
        autoreleasepool {
            let command = iTermOpenQuicklyScriptCommand()
            command.text = String(repeating: "x", count: 64)
            weakCommand = command
            XCTAssertNotNil(weakCommand)
        }
        XCTAssertNil(weakCommand)
    }
}
