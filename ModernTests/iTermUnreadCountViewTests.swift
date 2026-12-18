//
//  iTermUnreadCountViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermUnreadCountView, the red badge that a
//  status bar component's container view shows with the component's unread
//  count. The container makes it with -init and sets its count property.
//  A nonzero count builds a bubble view: a white 11 point label holding the
//  count formatted by a decimal NSNumberFormatter, centered in a view whose
//  layer is a CAShapeLayer filled with a rounded rectangle; the badge then
//  takes the bubble's size. A count of zero hides the badge. Everything goes
//  through the Objective-C runtime: the class is found by name and its
//  accessors are sent by selector. Nothing is put on screen. Sizes are read
//  from the label the view made, never assumed, so the tests do not depend
//  on font metrics; the number's text is compared with what a decimal
//  formatter gives in the test's own locale.
//

import XCTest
import ObjectiveC
import QuartzCore
@testable import iTerm2SharedARC

// The selectors of the badge's count accessors, sent by name through
// AnyObject.
@objc private protocol UnreadCountViewSelectors {
    @objc(count)
    func countBySelector() -> Int

    @objc(setCount:)
    func setCountBySelector(_ count: Int)
}

final class iTermUnreadCountViewTests: XCTestCase {
    private let unitClassName = "iTermUnreadCountView"

    private func viewClass() throws -> NSView.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSView.Type)
    }

    private func makeView() throws -> NSView {
        let cls = try viewClass()
        return try XCTUnwrap((cls as NSObject.Type).init() as? NSView)
    }

    private func setCount(_ view: NSView, _ count: Int) {
        (view as AnyObject).setCountBySelector(count)
    }

    private func count(_ view: NSView) -> Int {
        return (view as AnyObject).countBySelector()
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func decimalString(_ count: Int) -> String? {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: count))
    }

    private func bubble(_ view: NSView) throws -> NSView {
        XCTAssertEqual(view.subviews.count, 1)
        return try XCTUnwrap(view.subviews.last)
    }

    private func label(_ bubble: NSView) throws -> NSTextField {
        XCTAssertEqual(bubble.subviews.count, 1)
        return try XCTUnwrap(bubble.subviews.first as? NSTextField)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls = try viewClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSView.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls = try viewClass()
        XCTAssertEqual(instanceMethodEncoding(cls, "count"), "q16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setCount:"), "v24@0:8q16")
        XCTAssertEqual(instanceMethodEncoding(cls, "init"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "wantsDefaultClipping"), "B16@0:8")
    }

    func testCountPropertyIsANonatomicReadwriteInteger() throws {
        let cls = try viewClass()
        let property = try XCTUnwrap(class_getProperty(cls, "count"))
        let attributes = try XCTUnwrap(property_getAttributes(property).map { String(cString: $0) })
        let parts = attributes.split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "Tq", attributes)
        XCTAssertTrue(parts.contains("N"), attributes)
        XCTAssertFalse(parts.contains("R"), attributes)
    }

    // MARK: - Initialization

    func testInitMakesAnEmptyLayerBackedViewThatDoesNotClip() throws {
        let view = try makeView()
        XCTAssertEqual(view.frame, .zero)
        XCTAssertTrue(view.wantsLayer)
        let layer = try XCTUnwrap(view.layer)
        XCTAssertFalse(layer.masksToBounds)
        XCTAssertFalse(view.wantsDefaultClipping)
        XCTAssertEqual(count(view), 0)
        XCTAssertFalse(view.isHidden)
        XCTAssertEqual(view.subviews.count, 0)
    }

    // MARK: - Setting the count

    // Setting the count it already has, zero on a new badge, does nothing:
    // the badge is not hidden and gets no bubble.
    func testSettingZeroOnANewBadgeChangesNothing() throws {
        let view = try makeView()
        setCount(view, 0)
        XCTAssertEqual(count(view), 0)
        XCTAssertFalse(view.isHidden)
        XCTAssertEqual(view.subviews.count, 0)
        XCTAssertEqual(view.frame, .zero)
    }

    func testANonzeroCountBuildsALabelWithTheFormattedNumber() throws {
        let view = try makeView()
        setCount(view, 7)
        XCTAssertEqual(count(view), 7)
        XCTAssertFalse(view.isHidden)
        let label = try label(try bubble(view))
        XCTAssertEqual(label.stringValue, decimalString(7))
        XCTAssertEqual(label.font, NSFont.systemFont(ofSize: 11))
        XCTAssertEqual(label.textColor, NSColor.white)
        XCTAssertFalse(label.drawsBackground)
        XCTAssertFalse(label.isEditable)
        XCTAssertFalse(label.isBezeled)
    }

    // A large number is grouped as the decimal style of the current locale
    // groups it.
    func testALargeCountIsFormattedInTheDecimalStyle() throws {
        let view = try makeView()
        setCount(view, 1234567)
        let label = try label(try bubble(view))
        XCTAssertEqual(label.stringValue, decimalString(1234567))
    }

    // The bubble is two points taller than the label and at least as wide as
    // it is tall; the label is centered in it, and the badge takes the
    // bubble's size while keeping its own origin.
    private func assertGeometry(count value: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let view = try makeView()
        view.frame = NSRect(x: 30, y: 40, width: 5, height: 6)
        setCount(view, value)
        let bubble = try bubble(view)
        let label = try label(bubble)
        let labelSize = label.frame.size
        let height = labelSize.height + 2
        let width = max(height, labelSize.width + 2)
        XCTAssertEqual(bubble.frame, NSRect(x: 0, y: 0, width: width, height: height), file: file, line: line)
        XCTAssertEqual(label.frame.origin.x, (width - labelSize.width) / 2.0, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(label.frame.origin.y, (height - labelSize.height) / 2.0, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(view.frame, NSRect(x: 30, y: 40, width: width, height: height), file: file, line: line)
        XCTAssertGreaterThan(labelSize.width, 0, file: file, line: line)
        XCTAssertGreaterThan(labelSize.height, 0, file: file, line: line)
    }

    func testGeometryForASingleDigit() throws {
        try assertGeometry(count: 1)
    }

    // A long number makes the label wider than the bubble is tall, so the
    // width follows the label.
    func testGeometryForAWideNumber() throws {
        try assertGeometry(count: 123456789)
        let view = try makeView()
        setCount(view, 123456789)
        let label = try label(try bubble(view))
        XCTAssertGreaterThan(label.frame.width + 2, label.frame.height + 2)
    }

    // The bubble's layer is a CAShapeLayer whose path is a rounded rectangle
    // filling the bubble with corners of half its height, filled with a
    // translucent red, with a faint black shadow and no clipping.
    func testTheBubbleIsAFilledRoundedRectangleShapeLayer() throws {
        let view = try makeView()
        setCount(view, 42)
        let bubble = try bubble(view)
        XCTAssertTrue(bubble.wantsLayer)
        let shape = try XCTUnwrap(bubble.layer as? CAShapeLayer)
        XCTAssertFalse(shape.masksToBounds)
        let path = try XCTUnwrap(shape.path)
        let box = path.boundingBox
        XCTAssertEqual(box.minX, 0, accuracy: 1e-6)
        XCTAssertEqual(box.minY, 0, accuracy: 1e-6)
        XCTAssertEqual(box.width, bubble.bounds.width, accuracy: 1e-6)
        XCTAssertEqual(box.height, bubble.bounds.height, accuracy: 1e-6)
        let radius = bubble.bounds.height / 2.0
        // A rounded rectangle with that radius leaves its corner point
        // outside the shape and the point half a radius in along the
        // diagonal inside.
        XCTAssertFalse(path.contains(CGPoint(x: 0.05, y: 0.05)))
        XCTAssertTrue(path.contains(CGPoint(x: radius, y: radius)))
        XCTAssertTrue(path.contains(CGPoint(x: bubble.bounds.midX, y: 0.05)))

        let fill = try XCTUnwrap(shape.fillColor)
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let fillInSRGB = try XCTUnwrap(fill.converted(to: srgb, intent: .defaultIntent, options: nil))
        let components = try XCTUnwrap(fillInSRGB.components)
        XCTAssertEqual(components.count, 4)
        XCTAssertEqual(components[0], 0.976, accuracy: 0.002)
        XCTAssertEqual(components[1], 0.243, accuracy: 0.002)
        XCTAssertEqual(components[2], 0.223, accuracy: 0.002)
        XCTAssertEqual(components[3], 0.92, accuracy: 0.002)

        XCTAssertEqual(shape.shadowRadius, 1)
        XCTAssertEqual(shape.shadowOpacity, 0.25)
        XCTAssertEqual(shape.shadowOffset, .zero)
        let shadow = try XCTUnwrap(shape.shadowColor)
        let shadowInSRGB = try XCTUnwrap(shadow.converted(to: srgb, intent: .defaultIntent, options: nil))
        let shadowComponents = try XCTUnwrap(shadowInSRGB.components)
        XCTAssertEqual(shadowComponents[0], 0, accuracy: 0.002)
        XCTAssertEqual(shadowComponents[1], 0, accuracy: 0.002)
        XCTAssertEqual(shadowComponents[2], 0, accuracy: 0.002)
        XCTAssertEqual(shadowInSRGB.alpha, 1, accuracy: 0.002)
    }

    // Setting the same nonzero count again keeps the bubble that is there.
    func testSettingTheSameCountKeepsTheBubble() throws {
        let view = try makeView()
        setCount(view, 3)
        let first = try bubble(view)
        setCount(view, 3)
        let second = try bubble(view)
        XCTAssertTrue(first === second)
    }

    // A new count replaces the bubble with a new one.
    func testANewCountReplacesTheBubble() throws {
        let view = try makeView()
        setCount(view, 3)
        let first = try bubble(view)
        setCount(view, 1000)
        let second = try bubble(view)
        XCTAssertFalse(first === second)
        XCTAssertNil(first.superview)
        XCTAssertEqual(try label(second).stringValue, decimalString(1000))
    }

    // Going back to zero hides the badge and leaves the last bubble and the
    // badge's size as they were; a later nonzero count shows it again with
    // one new bubble.
    func testZeroHidesTheBadgeAndKeepsTheOldBubble() throws {
        let view = try makeView()
        setCount(view, 12)
        let first = try bubble(view)
        let frame = view.frame
        setCount(view, 0)
        XCTAssertEqual(count(view), 0)
        XCTAssertTrue(view.isHidden)
        XCTAssertTrue(try bubble(view) === first)
        XCTAssertEqual(view.frame, frame)
        setCount(view, 5)
        XCTAssertFalse(view.isHidden)
        let second = try bubble(view)
        XCTAssertFalse(first === second)
        XCTAssertEqual(try label(second).stringValue, decimalString(5))
    }
}
