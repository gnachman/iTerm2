//
//  iTermTmuxSessionObjectTests.swift
//  ModernTests
//
//  Characterization tests for iTermTmuxSessionObject, the model object for
//  one tmux session: its name and its number (the digits after the `$` in a
//  tmux session ID). TmuxController makes one for each line of a
//  list-sessions response, the tmux dashboard's sessions table shows them,
//  and the window cache keeps a renamed copy made with -copyWithName:.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermTmuxSessionObjectTests: XCTestCase {
    private let unitClassName = "iTermTmuxSessionObject"

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func propertyAttributes(_ cls: AnyClass, _ name: String) -> [String] {
        guard let property = class_getProperty(cls, name),
              let attributes = property_getAttributes(property) else {
            return []
        }
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    private func make(name: String, number: Int32) -> iTermTmuxSessionObject {
        let object = iTermTmuxSessionObject()
        object.name = name
        object.number = number
        return object
    }

    // The object's address as %p prints it.
    private func address(_ object: AnyObject) -> String {
        return "0x" + String(UInt(bitPattern: ObjectIdentifier(object)), radix: 16)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeName() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls.superclass() === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(instanceMethodEncoding(cls, "name"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setName:"), "v24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "number"), "i16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setNumber:"), "v20@0:8i16")
        XCTAssertEqual(instanceMethodEncoding(cls, "copyWithName:"), "@24@0:8@16")
        XCTAssertNotNil(class_getInstanceMethod(cls, NSSelectorFromString("description")))
    }

    func testNameIsACopyingProperty() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let attributes = propertyAttributes(cls, "name")
        XCTAssertTrue(attributes.contains("C"), "\(attributes)")
        XCTAssertFalse(attributes.contains("R"), "\(attributes)")
    }

    func testNumberIsAnIntProperty() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let attributes = propertyAttributes(cls, "number")
        XCTAssertEqual(attributes.first, "Ti")
        XCTAssertFalse(attributes.contains("R"), "\(attributes)")
    }

    // MARK: - Properties

    func testFreshObjectHasNumberZero() {
        XCTAssertEqual(iTermTmuxSessionObject().number, 0)
    }

    func testPropertiesKeepWhatWasSet() {
        let object = make(name: "work", number: 7)
        XCTAssertEqual(object.name, "work")
        XCTAssertEqual(object.number, 7)
    }

    func testNumberKeepsExtremeValues() {
        let object = iTermTmuxSessionObject()
        object.number = Int32.max
        XCTAssertEqual(object.number, Int32.max)
        object.number = Int32.min
        XCTAssertEqual(object.number, Int32.min)
    }

    // A mutable string set from Objective-C and changed afterwards must not
    // change the name.
    func testMutableNameIsCopied() {
        let object = iTermTmuxSessionObject()
        let mutable = NSMutableString(string: "before")
        object.setValue(mutable, forKey: "name")
        mutable.setString("after")
        XCTAssertEqual(object.name, "before")
    }

    // MARK: - copyWithName:

    func testCopyWithNameKeepsTheNumberAndTakesTheNewName() {
        let original = make(name: "old", number: 12)
        let copy = original.copy(withName: "new")
        XCTAssertFalse(copy === original)
        XCTAssertEqual(copy.name, "new")
        XCTAssertEqual(copy.number, 12)
        XCTAssertEqual(original.name, "old")
        XCTAssertEqual(original.number, 12)
    }

    // The copy is always the base class, even when the receiver is an
    // instance of a subclass.
    func testCopyWithNameOfASubclassInstanceIsTheBaseClass() {
        let original = SessionObjectSubclass()
        original.name = "sub"
        original.number = 3
        let copy = original.copy(withName: "renamed")
        XCTAssertTrue(type(of: copy) == iTermTmuxSessionObject.self)
        XCTAssertEqual(copy.number, 3)
        XCTAssertEqual(copy.name, "renamed")
    }

    func testCopyWithNameAcceptsNonASCIIAndEmptyNames() {
        let original = make(name: "x", number: 1)
        XCTAssertEqual(original.copy(withName: "日本語 ☃").name, "日本語 ☃")
        XCTAssertEqual(original.copy(withName: "").name, "")
    }

    // A copy made and dropped inside an autorelease pool must be gone when
    // the pool ends, so nothing keeps an extra reference to it. The call is
    // made from Swift, so this does not check the ownership convention of the
    // copy-family selector as Objective-C callers see it.
    func testCopyWithNameResultIsNotOverRetained() {
        let original = make(name: "a", number: 2)
        weak var weakCopy: iTermTmuxSessionObject?
        autoreleasepool {
            let copy = original.copy(withName: "b")
            weakCopy = copy
            XCTAssertNotNil(weakCopy)
        }
        XCTAssertNil(weakCopy)
    }

    // MARK: - description

    func testDescription() {
        let object = make(name: "main", number: 42)
        XCTAssertEqual(object.description,
                       "<iTermTmuxSessionObject: \(address(object)) name=main number=42>")
    }

    func testDescriptionUsesTheReceiversClassName() {
        let object = SessionObjectSubclass()
        object.name = "n"
        object.number = -5
        XCTAssertEqual(object.description,
                       "<\(NSStringFromClass(SessionObjectSubclass.self)): \(address(object)) name=n number=-5>")
    }
}

private class SessionObjectSubclass: iTermTmuxSessionObject {}
