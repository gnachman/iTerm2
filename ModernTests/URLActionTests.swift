//
//  URLActionTests.swift
//  ModernTests
//
//  Tests of URLAction, the object that describes what a Command-click (or
//  the pointer hovering) over terminal text resolves to: a URL to open, an
//  existing file, an image, a file to copy with scp, a smart selection
//  action or a command's info. Objective-C code makes these with the class
//  methods below and reads their properties, so the tests reach the class
//  methods by their Objective-C selectors.
//

import XCTest
@testable import iTerm2SharedARC

// The class methods that make a URLAction, declared by selector so that a
// test can send them to the class object, through AnyObject, as Objective-C
// code does.
@objc private protocol URLActionClassMethods {
    @objc(urlActionToSecureCopyFile:)
    func makeSecureCopy(_ scpPath: SCPPath?) -> URLAction

    @objc(urlActionToOpenURL:)
    func makeOpenURL(_ filename: String?) -> URLAction

    @objc(urlActionToPerformSmartSelectionRule:onString:)
    func makeSmartSelection(_ rule: NSDictionary?, onString content: String?) -> URLAction

    @objc(urlActionToOpenExistingFile:)
    func makeOpenExistingFile(_ filename: String?) -> URLAction

    @objc(urlActionToOpenImage:)
    func makeOpenImage(_ imageInfo: iTermImageInfoReading?) -> URLAction

    @objc(actionToShowCommandInfoForMark:coord:)
    func makeShowCommandInfo(_ mark: VT100ScreenMarkReading?, coord: VT100GridCoord) -> URLAction
}

// A subclass with nothing of its own, to show that the class methods make
// an instance of the class they are sent to.
private class URLActionTestSubclass: URLAction {
}

final class URLActionTests: XCTestCase {
    private let urlActionClass: AnyObject = URLAction.self

    private func openURL(_ filename: String, receiver: AnyObject? = nil) throws -> URLAction {
        return try XCTUnwrap((receiver ?? urlActionClass).makeOpenURL?(filename))
    }

    private func range(_ x0: Int32, _ y0: Int32, _ x1: Int32, _ y1: Int32,
                       window: Int32, _ width: Int32) -> VT100GridWindowedRange {
        return VT100GridWindowedRange(coordRange: VT100GridCoordRange(start: VT100GridCoord(x: x0, y: y0),
                                                                      end: VT100GridCoord(x: x1, y: y1)),
                                      columnWindow: VT100GridRange(location: window, length: width))
    }

    // MARK: - Class methods

    func testOpenURLMakesAHoverableURLAction() throws {
        let action = try openURL("https://example.com/a")
        XCTAssertEqual(action.actionType, .openURL)
        XCTAssertEqual(action.string, "https://example.com/a")
        XCTAssertTrue(action.hover)
        XCTAssertFalse(action.osc8)
        XCTAssertNil(action.identifier)
        XCTAssertNil(action.rule)
    }

    func testSecureCopyFileKeepsThePathAndItsStringValue() throws {
        let path = SCPPath()
        path.username = "user"
        path.hostname = "example.com"
        path.path = "/home/user/report.txt"
        let action = try XCTUnwrap(urlActionClass.makeSecureCopy?(path))
        XCTAssertEqual(action.actionType, .secureCopyFile)
        XCTAssertEqual(action.string, "user@example.com:/home/user/report.txt")
        XCTAssertTrue((action.identifier as AnyObject?) === path)
        XCTAssertFalse(action.hover)
    }

    func testSmartSelectionRuleKeepsTheRuleAndTheContent() throws {
        let rule: NSDictionary = ["regex": "[a-z]+", "precision": "high"]
        let action = try XCTUnwrap(urlActionClass.makeSmartSelection?(rule, onString: "hello"))
        XCTAssertEqual(action.actionType, .smartSelectionAction)
        XCTAssertEqual(action.string, "hello")
        XCTAssertEqual(action.rule.map { $0 as NSDictionary }, rule)
        XCTAssertFalse(action.hover)
        XCTAssertNil(action.identifier)
    }

    func testOpenExistingFileMakesAFileAction() throws {
        let action = try XCTUnwrap(urlActionClass.makeOpenExistingFile?("/tmp/some file.txt"))
        XCTAssertEqual(action.actionType, .openExistingFile)
        XCTAssertEqual(action.string, "/tmp/some file.txt")
        XCTAssertFalse(action.hover)
        XCTAssertNil(action.identifier)
    }

    func testOpenImageUsesTheImageFilenameAndKeepsTheImage() throws {
        let imageInfo = try XCTUnwrap(iTermImageInfo(code: 7))
        imageInfo.filename = "picture.png"
        let action = try XCTUnwrap(urlActionClass.makeOpenImage?(imageInfo))
        XCTAssertEqual(action.actionType, .openImage)
        XCTAssertEqual(action.string, "picture.png")
        XCTAssertTrue((action.identifier as AnyObject?) === imageInfo)
        XCTAssertFalse(action.hover)
    }

    func testShowCommandInfoKeepsTheMarkAndTheCoord() throws {
        let mark = VT100ScreenMark()
        let action = try XCTUnwrap(urlActionClass.makeShowCommandInfo?(mark, coord: VT100GridCoord(x: 12, y: 34)))
        XCTAssertEqual(action.actionType, .showCommandInfo)
        XCTAssertTrue(action.mark === mark)
        XCTAssertEqual(action.coord.x, 12)
        XCTAssertEqual(action.coord.y, 34)
        XCTAssertNil(action.string)
        XCTAssertFalse(action.hover)
    }

    func testClassMethodsMakeAnInstanceOfTheReceiver() throws {
        let made = try openURL("x", receiver: URLActionTestSubclass.self)
        XCTAssertTrue(type(of: made) == URLActionTestSubclass.self)
    }

    // MARK: - Description

    func testDescriptionListsTheActionAndItsRanges() throws {
        let action = try openURL("https://example.com/")
        let logical = range(1, 2, 3, 4, window: 0, 80)
        let visual = range(5, 6, 7, 8, window: 10, 20)
        action.logicalRange = logical
        action.visualRange = visual
        action.coord = VT100GridCoord(x: 9, y: 10)
        let expected = String(format: "<URLAction: %p actionType=OpenURL string=https://example.com/ rule=(null) "
                              + "logicalRange=<((1, 2) to (3, 4)) restricted to cols [0, 79]> "
                              + "visualRange=<((5, 6) to (7, 8)) restricted to cols [10, 29]> coord=(9, 10)>",
                              action)
        XCTAssertEqual(action.description, expected)
    }

    func testDescriptionPrintsTheRule() throws {
        let rule: NSDictionary = ["regex": "x"]
        let action = try XCTUnwrap(urlActionClass.makeSmartSelection?(rule, onString: "x"))
        let expected = String(format: "<URLAction: %p actionType=SmartSelectionAction string=x rule=%@ "
                              + "logicalRange=<((0, 0) to (0, 0)) restricted to cols [0, -1]> "
                              + "visualRange=<((0, 0) to (0, 0)) restricted to cols [0, -1]> coord=(0, 0)>",
                              action, rule.description)
        XCTAssertEqual(action.description, expected)
    }

    func testDescriptionNamesEachActionType() throws {
        let action = try openURL("u")
        let names: [(URLActionType, String)] = [
            (.openURL, "OpenURL"),
            (.smartSelectionAction, "SmartSelectionAction"),
            (.openExistingFile, "OpenExistingFile"),
            (.openImage, "OpenImage"),
            (.secureCopyFile, "SecureCopyFile"),
            (.showCommandInfo, "ShowCommandInfo"),
        ]
        for (type, name) in names {
            action.actionType = type
            XCTAssertTrue(action.description.contains(" actionType=\(name) "), action.description)
        }
    }

    func testDescriptionPrintsAQuestionMarkForAnUnknownActionType() throws {
        let action = try openURL("u")
        action.actionType = try XCTUnwrap(URLActionType(rawValue: 99))
        XCTAssertTrue(action.description.contains(" actionType=? "), action.description)
    }

    // MARK: - Properties

    // Smart selection actions receive the URLAction as their sender and read
    // its represented object with a message sent to an untyped object.
    func testRepresentedObjectIsReadBySelector() throws {
        let action = try openURL("u")
        let context: NSDictionary = ["key": "value"]
        action.representedObject = context
        let read = action.perform(NSSelectorFromString("representedObject"))?.takeUnretainedValue()
        XCTAssertTrue(read === context)
    }

    // The string properties are declared copy: a mutable string set from
    // Objective-C and changed afterward leaves the property as it was set.
    func testStringPropertiesKeepACopyOfAMutableString() throws {
        let action = try XCTUnwrap(urlActionClass.makeOpenExistingFile?("f"))
        let setters = ["setFullPath:", "setRawFilename:", "setLineNumber:", "setColumnNumber:",
                       "setWorkingDirectory:", "setTarget:"]
        var mutables = [NSMutableString]()
        for setter in setters {
            let mutable = NSMutableString(string: "before")
            mutables.append(mutable)
            action.perform(NSSelectorFromString(setter), with: mutable)
        }
        for mutable in mutables {
            mutable.setString("after")
        }
        XCTAssertEqual(action.fullPath, "before")
        XCTAssertEqual(action.rawFilename, "before")
        XCTAssertEqual(action.lineNumber, "before")
        XCTAssertEqual(action.columnNumber, "before")
        XCTAssertEqual(action.workingDirectory, "before")
        XCTAssertEqual(action.target, "before")
    }
}
