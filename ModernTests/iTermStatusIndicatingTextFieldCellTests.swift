//
//  iTermStatusIndicatingTextFieldCellTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusIndicatingTextFieldCell, a text
//  field cell that leaves room at its right edge for a status icon (the
//  warning shown beside an invalid interpolated string in the settings
//  window). Its drawing rectangle is NSTextFieldCell's, made narrower by
//  rightInset, which starts at 23 points whether the cell is made in code
//  or decoded from a nib.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermStatusIndicatingTextFieldCellTests: XCTestCase {
    private let unitClassName = "iTermStatusIndicatingTextFieldCell"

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

    private func archiveAndDecode(_ cell: NSCell) throws -> NSCell {
        let data = try NSKeyedArchiver.archivedData(withRootObject: cell, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        defer { unarchiver.finishDecoding() }
        return try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? NSCell)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(class_getSuperclass(cls) === NSTextFieldCell.self)
        XCTAssertTrue(cls === iTermStatusIndicatingTextFieldCell.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(instanceMethodEncoding(cls, "rightInset"), "d16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setRightInset:"), "v24@0:8d16")
        XCTAssertEqual(instanceMethodEncoding(cls, "drawingRectForBounds:"),
                       instanceMethodEncoding(NSTextFieldCell.self, "drawingRectForBounds:"))
    }

    func testRightInsetIsANonatomicReadWriteDoubleProperty() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let attributes = propertyAttributes(cls, "rightInset")
        XCTAssertEqual(attributes.first, "Td")
        XCTAssertTrue(attributes.contains("N"), "\(attributes)")
        XCTAssertFalse(attributes.contains("R"), "\(attributes)")
    }

    // MARK: - The initial inset

    func testTextCellStartsWithAnInsetOf23() {
        XCTAssertEqual(iTermStatusIndicatingTextFieldCell(textCell: "").rightInset, 23)
        XCTAssertEqual(iTermStatusIndicatingTextFieldCell(textCell: "Some text").rightInset, 23)
    }

    // NSCell's -init makes a text cell, so it starts at 23 too.
    func testPlainInitStartsWithAnInsetOf23() {
        XCTAssertEqual(iTermStatusIndicatingTextFieldCell().rightInset, 23)
    }

    // The inset is not archived: a decoded cell, like one loaded from a nib,
    // starts at 23 whatever the archived cell had.
    func testDecodedCellStartsWithAnInsetOf23() throws {
        let cell = iTermStatusIndicatingTextFieldCell(textCell: "archived")
        cell.rightInset = 5
        let decoded = try archiveAndDecode(cell)
        XCTAssertEqual(NSStringFromClass(type(of: decoded)), unitClassName)
        XCTAssertEqual((decoded as? iTermStatusIndicatingTextFieldCell)?.rightInset, 23)
        XCTAssertEqual(decoded.stringValue, "archived")
    }

    func testRightInsetKeepsWhatWasSet() {
        let cell = iTermStatusIndicatingTextFieldCell(textCell: "")
        for value: CGFloat in [0, 1.5, -7, 1000, .greatestFiniteMagnitude] {
            cell.rightInset = value
            XCTAssertEqual(cell.rightInset, value)
        }
    }

    // MARK: - drawingRectForBounds:

    // The rectangle is NSTextFieldCell's for the same bounds and settings,
    // narrower by the inset (negative when the inset is wider than the
    // cell); its origin and height are unchanged.
    func testDrawingRectIsNarrowerByTheInset() {
        let bounds = NSRect(x: 3, y: 4, width: 300, height: 22)
        for inset: CGFloat in [23, 0, 2.5, -10, 400] {
            for bezeled in [false, true] {
                let cell = iTermStatusIndicatingTextFieldCell(textCell: "text")
                let plain = NSTextFieldCell(textCell: "text")
                cell.isBezeled = bezeled
                plain.isBezeled = bezeled
                cell.rightInset = inset
                let rect = cell.drawingRect(forBounds: bounds)
                let expected = plain.drawingRect(forBounds: bounds)
                XCTAssertEqual(rect.origin, expected.origin, "inset \(inset) bezeled \(bezeled)")
                XCTAssertEqual(rect.size.height, expected.size.height, "inset \(inset) bezeled \(bezeled)")
                XCTAssertEqual(rect.size.width, expected.size.width - inset, "inset \(inset) bezeled \(bezeled)")
            }
        }
    }

    // With the default inset, the right edge moves 23 points to the left
    // and the left edge stays.
    func testDefaultInsetOnABorderlessCell() {
        let cell = iTermStatusIndicatingTextFieldCell(textCell: "text")
        let plain = NSTextFieldCell(textCell: "text")
        let bounds = NSRect(x: 0, y: 0, width: 100, height: 20)
        XCTAssertEqual(cell.drawingRect(forBounds: bounds).size.width, plain.drawingRect(forBounds: bounds).size.width - 23)
        XCTAssertEqual(cell.drawingRect(forBounds: bounds).maxX, plain.drawingRect(forBounds: bounds).maxX - 23)
        XCTAssertEqual(cell.drawingRect(forBounds: bounds).minX, plain.drawingRect(forBounds: bounds).minX)
    }

    func testANaNInsetGivesANaNWidth() {
        let cell = iTermStatusIndicatingTextFieldCell(textCell: "text")
        cell.rightInset = .nan
        XCTAssertTrue(cell.drawingRect(forBounds: NSRect(x: 0, y: 0, width: 100, height: 20)).size.width.isNaN)
    }
}
