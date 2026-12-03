//
//  iTermOpenQuicklyTableCellViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermOpenQuicklyTableCellView, the cell view
//  of the Open Quickly table. It is an NSTableCellView with one more
//  outlet, detailTextField, which holds the smaller line of text under an
//  item's title. The prototype cell in iTermOpenQuicklyWindowController.xib
//  names the class and connects that outlet along with NSTableCellView's
//  textField and imageView. The class is found by its runtime name, as nib
//  loading finds it. Nothing is put on screen: no window is ordered in.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The cell's own accessors, sent by name through AnyObject.
@objc private protocol OpenQuicklyTableCellViewSelectors {
    @objc func detailTextField() -> NSTextField?
    @objc func setDetailTextField(_ field: NSTextField?)
}

final class iTermOpenQuicklyTableCellViewTests: XCTestCase {
    private let unitClassName = "iTermOpenQuicklyTableCellView"

    private func cellClass() throws -> NSTableCellView.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSTableCellView.Type)
    }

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

    private func detail(of cell: NSTableCellView) -> NSTextField? {
        return (cell as AnyObject).detailTextField?() ?? nil
    }

    private func setDetail(_ field: NSTextField?, of cell: NSTableCellView) {
        (cell as AnyObject).setDetailTextField?(field)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try cellClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSTableCellView.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try cellClass()
        XCTAssertEqual(instanceMethodEncoding(cls, "detailTextField"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setDetailTextField:"), "v24@0:8@16")
    }

    func testDetailTextFieldIsAStrongReadWriteTextFieldProperty() throws {
        let cls: AnyClass = try cellClass()
        let attributes = propertyAttributes(cls, "detailTextField")
        XCTAssertEqual(attributes.first, "T@\"NSTextField\"", "\(attributes)")
        XCTAssertTrue(attributes.contains("&"), "\(attributes)")
        XCTAssertTrue(attributes.contains("N"), "\(attributes)")
        XCTAssertFalse(attributes.contains("R"), "\(attributes)")
    }

    // MARK: - The outlet

    func testDetailTextFieldStartsNilAndKeepsWhatWasSet() throws {
        let cell = try cellClass().init(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        XCTAssertNil(detail(of: cell))
        let field = NSTextField(labelWithString: "detail")
        setDetail(field, of: cell)
        XCTAssertTrue(detail(of: cell) === field)
        setDetail(nil, of: cell)
        XCTAssertNil(detail(of: cell))
    }

    // The cell keeps the field alive while it holds it, and lets it go when
    // the outlet is cleared.
    func testDetailTextFieldIsHeldStrongly() throws {
        let cell = try cellClass().init(frame: .zero)
        weak var weakField: NSTextField?
        autoreleasepool {
            let field = NSTextField(labelWithString: "held")
            weakField = field
            setDetail(field, of: cell)
        }
        XCTAssertNotNil(weakField)
        autoreleasepool {
            setDetail(nil, of: cell)
        }
        XCTAssertNil(weakField)
    }

    // A cell that goes away releases the field it held.
    func testDeallocatedCellReleasesItsDetailTextField() throws {
        let cls = try cellClass()
        weak var weakField: NSTextField?
        weak var weakCell: NSTableCellView?
        autoreleasepool {
            let cell = cls.init(frame: .zero)
            let field = NSTextField(labelWithString: "owned")
            weakField = field
            weakCell = cell
            setDetail(field, of: cell)
        }
        XCTAssertNil(weakCell)
        XCTAssertNil(weakField)
    }

    // MARK: - The nib

    func testTheNibMakesTheCellWithItsOutletsConnected() throws {
        let nib = try XCTUnwrap(NSNib(nibNamed: "iTermOpenQuicklyWindowController", bundle: nil))
        var objects: NSArray?
        XCTAssertTrue(nib.instantiate(withOwner: nil, topLevelObjects: &objects))
        let windows = (objects as? [Any] ?? []).compactMap { $0 as? NSWindow }
        XCTAssertEqual(windows.count, 1)
        let window = try XCTUnwrap(windows.first)
        XCTAssertFalse(window.isVisible)
        func tables(in view: NSView) -> [NSTableView] {
            return ((view as? NSTableView).map { [$0] } ?? []) + view.subviews.flatMap { tables(in: $0) }
        }
        let table = try XCTUnwrap(window.contentView.flatMap { tables(in: $0).first })
        let column = try XCTUnwrap(table.tableColumns.first)
        let made = table.makeView(withIdentifier: column.identifier, owner: nil)
        let cell = try XCTUnwrap(made as? NSTableCellView)
        XCTAssertEqual(NSStringFromClass(type(of: cell)), unitClassName)

        let detailField = try XCTUnwrap(detail(of: cell))
        let titleField = try XCTUnwrap(cell.textField)
        XCTAssertNotNil(cell.imageView)
        XCTAssertFalse(detailField === titleField)
        XCTAssertTrue(detailField.superview === cell)
        XCTAssertTrue(titleField.superview === cell)
        XCTAssertEqual(detailField.stringValue, "Detail")
        XCTAssertEqual(titleField.stringValue, "Table View Cell")
    }
}
