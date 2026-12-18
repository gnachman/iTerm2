//
//  iTermWindowSizeViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermWindowSizeView, the overlay that the root
//  terminal view shows in the middle of a window while it is resized. It is
//  made with -initWithDetail:, which takes an optional second line of text,
//  and -setWindowSize: puts the session's size in columns and rows in a 22
//  point label as “80 ⨉ 25”, sizes the overlay to fit the labels with a
//  margin of 12 points, and keeps it centered where it was. A visual effect
//  view fills the overlay and holds the labels. Everything goes through the
//  Objective-C runtime: the class is found by name and its methods are sent
//  by selector. Nothing is put on screen. Sizes are read from the labels the
//  view made, never assumed, so the tests do not depend on font metrics.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The view's selectors, sent by name through AnyObject.
@objc private protocol WindowSizeViewSelectors {
    @objc(initWithDetail:)
    func initBySelector(detail: NSString?) -> NSView

    @objc(detail)
    func detailBySelector() -> NSString?

    @objc(setWindowSize:)
    func setWindowSizeBySelector(_ size: VT100GridSize)
}

final class iTermWindowSizeViewTests: XCTestCase {
    private let unitClassName = "iTermWindowSizeView"
    private let margin: CGFloat = 12

    private func viewClass() throws -> NSView.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSView.Type)
    }

    // Sends +alloc and then -initWithDetail: by selector, as Objective-C
    // callers do. +alloc returns an object the caller owns, so its result
    // is taken as retained.
    private func makeView(detail: NSString?) throws -> NSView {
        let cls: AnyClass = try viewClass()
        let allocated = try XCTUnwrap((cls as AnyObject).perform(NSSelectorFromString("alloc"))?
            .takeRetainedValue())
        return allocated.initBySelector(detail: detail)
    }

    private func detail(_ view: NSView) -> NSString? {
        return (view as AnyObject).detailBySelector()
    }

    private func setWindowSize(_ view: NSView, width: Int32, height: Int32) {
        (view as AnyObject).setWindowSizeBySelector(VT100GridSize(width: width, height: height))
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func effectView(_ view: NSView) throws -> NSVisualEffectView {
        XCTAssertEqual(view.subviews.count, 1)
        return try XCTUnwrap(view.subviews.first as? NSVisualEffectView)
    }

    private func labels(_ view: NSView) throws -> [NSTextField] {
        return try effectView(view).subviews.map { try XCTUnwrap($0 as? NSTextField) }
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls = try viewClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSView.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls = try viewClass()
        XCTAssertEqual(instanceMethodEncoding(cls, "initWithDetail:"), "@24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "detail"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setWindowSize:"), "v24@0:8{?=ii}16")
        XCTAssertEqual(instanceMethodEncoding(cls, "resizeSubviewsWithOldSize:"), "v32@0:8{CGSize=dd}16")
        XCTAssertFalse(cls.instancesRespond(to: NSSelectorFromString("setDetail:")))
    }

    func testDetailPropertyIsANonatomicReadonlyString() throws {
        let cls = try viewClass()
        let property = try XCTUnwrap(class_getProperty(cls, "detail"))
        let attributes = try XCTUnwrap(property_getAttributes(property).map { String(cString: $0) })
        let parts = attributes.split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "T@\"NSString\"", attributes)
        XCTAssertTrue(parts.contains("N"), attributes)
        XCTAssertTrue(parts.contains("R"), attributes)
    }

    // MARK: - Initialization

    func testInitWithoutDetailMakesAnEffectViewWithOneLabel() throws {
        let view = try makeView(detail: nil)
        XCTAssertTrue(type(of: view) == (try viewClass()))
        XCTAssertEqual(view.frame, .zero)
        XCTAssertNil(detail(view))
        let effect = try effectView(view)
        XCTAssertEqual(effect.frame, .zero)
        XCTAssertEqual(effect.material, .hudWindow)
        XCTAssertEqual(effect.blendingMode, .behindWindow)
        XCTAssertTrue(effect.wantsLayer)
        let labels = try labels(view)
        XCTAssertEqual(labels.count, 1)
        let label = try XCTUnwrap(labels.first)
        XCTAssertEqual(label.font, NSFont.systemFont(ofSize: 22))
        XCTAssertEqual(label.alignment, .center)
        XCTAssertFalse(label.isEditable)
        XCTAssertEqual(label.alphaValue, 1)
    }

    func testInitWithDetailAddsASmallerDimmerSecondLabel() throws {
        let view = try makeView(detail: "Window size locked")
        XCTAssertEqual(detail(view), "Window size locked")
        let labels = try labels(view)
        XCTAssertEqual(labels.count, 2)
        let detailLabel = labels[1]
        XCTAssertEqual(detailLabel.font, NSFont.systemFont(ofSize: 14))
        XCTAssertEqual(detailLabel.alignment, .center)
        XCTAssertEqual(detailLabel.alphaValue, 0.75, accuracy: 1e-6)
        XCTAssertFalse(detailLabel.isEditable)
        XCTAssertEqual(labels[0].font, NSFont.systemFont(ofSize: 22))
    }

    // The detail is copied: changing the string passed in afterwards does
    // not change it.
    func testDetailIsCopied() throws {
        let mutable = NSMutableString(string: "first")
        let view = try makeView(detail: mutable)
        mutable.setString("second")
        XCTAssertEqual(detail(view), "first")
    }

    // MARK: - Showing a size

    // The text is the two numbers in decimal with “ ⨉ ” (U+2A09) between
    // them, negative numbers included.
    func testTheSizeTextFormat() throws {
        let view = try makeView(detail: nil)
        let label = try XCTUnwrap(try labels(view).first)
        setWindowSize(view, width: 80, height: 25)
        XCTAssertEqual(label.stringValue, "80 \u{2A09} 25")
        setWindowSize(view, width: -1, height: 0)
        XCTAssertEqual(label.stringValue, "-1 \u{2A09} 0")
        setWindowSize(view, width: Int32.max, height: Int32.min)
        XCTAssertEqual(label.stringValue, "2147483647 \u{2A09} -2147483648")
    }

    // Without a detail the overlay is the label plus two margins on each
    // side, centered on the old frame's center; the effect view fills it and
    // the label spans the inset width, centered vertically with its
    // position rounded (to whole points, since the view has no window).
    func testLayoutWithoutDetail() throws {
        let view = try makeView(detail: nil)
        view.frame = NSRect(x: 100, y: 200, width: 0, height: 0)
        setWindowSize(view, width: 80, height: 25)
        let label = try XCTUnwrap(try labels(view).first)
        let labelHeight = label.frame.height
        let labelWidth = try XCTUnwrap(sizedWidth(of: label))
        let size = NSSize(width: labelWidth + margin * 2,
                          height: labelHeight + margin * 2 + margin * 2)
        XCTAssertEqual(view.frame.size.width, size.width, accuracy: 1e-9)
        XCTAssertEqual(view.frame.size.height, size.height, accuracy: 1e-9)
        XCTAssertEqual(view.frame.midX, 100, accuracy: 1e-9)
        XCTAssertEqual(view.frame.midY, 200, accuracy: 1e-9)
        XCTAssertEqual(try effectView(view).frame, view.bounds)
        XCTAssertEqual(label.frame.origin.x, margin)
        XCTAssertEqual(label.frame.width, size.width - margin * 2, accuracy: 1e-9)
        XCTAssertEqual(label.frame.origin.y, ((size.height - labelHeight) / 2.0).rounded())
    }

    // With a detail, the detail label sits at the bottom margin and the size
    // label one margin above it. The overlay's height counts the margin
    // between the labels and two margins above and below, and its width
    // follows the wider label.
    func testLayoutWithDetail() throws {
        let view = try makeView(detail: "A detail line that is wider than the size")
        view.frame = NSRect(x: 50, y: 60, width: 10, height: 10)
        setWindowSize(view, width: 1, height: 2)
        let labels = try labels(view)
        let label = labels[0]
        let detailLabel = labels[1]
        XCTAssertEqual(detailLabel.stringValue, "A detail line that is wider than the size")
        XCTAssertEqual(label.stringValue, "1 \u{2A09} 2")
        let labelHeight = label.frame.height
        let detailHeight = detailLabel.frame.height
        let labelWidth = try XCTUnwrap(sizedWidth(of: label))
        let detailWidth = try XCTUnwrap(sizedWidth(of: detailLabel))
        XCTAssertGreaterThan(detailWidth, labelWidth)
        let size = NSSize(width: max(labelWidth, detailWidth) + margin * 2,
                          height: labelHeight + margin * 2 + margin + detailHeight + margin * 2)
        XCTAssertEqual(view.frame.size.width, size.width, accuracy: 1e-9)
        XCTAssertEqual(view.frame.size.height, size.height, accuracy: 1e-9)
        XCTAssertEqual(view.frame.midX, 55, accuracy: 1e-9)
        XCTAssertEqual(view.frame.midY, 65, accuracy: 1e-9)
        XCTAssertEqual(try effectView(view).frame, view.bounds)
        XCTAssertEqual(detailLabel.frame, NSRect(x: margin, y: margin,
                                                 width: size.width - margin * 2,
                                                 height: detailHeight))
        XCTAssertEqual(label.frame, NSRect(x: margin, y: margin + detailHeight + margin,
                                           width: size.width - margin * 2,
                                           height: labelHeight))
    }

    // A size label wider than the detail decides the width.
    func testLayoutWithDetailNarrowerThanTheSize() throws {
        let view = try makeView(detail: "x")
        setWindowSize(view, width: 123456, height: 654321)
        let labels = try labels(view)
        let labelWidth = try XCTUnwrap(sizedWidth(of: labels[0]))
        let detailWidth = try XCTUnwrap(sizedWidth(of: labels[1]))
        XCTAssertGreaterThan(labelWidth, detailWidth)
        XCTAssertEqual(view.frame.width, labelWidth + margin * 2, accuracy: 1e-9)
    }

    // Resizing the overlay from outside lays the subviews out again for the
    // new bounds.
    func testResizingLaysOutTheSubviewsAgain() throws {
        let view = try makeView(detail: nil)
        setWindowSize(view, width: 80, height: 25)
        let label = try XCTUnwrap(try labels(view).first)
        let labelHeight = label.frame.height
        view.setFrameSize(NSSize(width: 301, height: 151))
        XCTAssertEqual(try effectView(view).frame, NSRect(x: 0, y: 0, width: 301, height: 151))
        XCTAssertEqual(label.frame, NSRect(x: margin,
                                           y: ((151 - labelHeight) / 2.0).rounded(),
                                           width: 301 - margin * 2,
                                           height: labelHeight))
    }

    // Bounds narrower than two margins inset to a rectangle of negative
    // width, which NSInsetRect standardizes: it then runs from the bounds'
    // width less one margin to one margin, and the label gets that span.
    func testResizingBelowTwoMarginsGivesTheLabelAStandardizedSpan() throws {
        let view = try makeView(detail: nil)
        setWindowSize(view, width: 80, height: 25)
        let label = try XCTUnwrap(try labels(view).first)
        let labelHeight = label.frame.height
        view.setFrameSize(NSSize(width: 10, height: 7))
        XCTAssertEqual(try effectView(view).frame, NSRect(x: 0, y: 0, width: 10, height: 7))
        XCTAssertEqual(label.frame.origin.x, 10 - margin)
        XCTAssertEqual(label.frame.origin.y, ((7 - labelHeight) / 2.0).rounded())
        XCTAssertEqual(label.frame.size.width, margin * 2 - 10)
        XCTAssertEqual(label.frame.size.height, labelHeight)
    }

    func testResizingWithDetailLaysOutBothLabels() throws {
        let view = try makeView(detail: "detail")
        setWindowSize(view, width: 80, height: 25)
        let labels = try labels(view)
        let labelHeight = labels[0].frame.height
        let detailHeight = labels[1].frame.height
        view.setFrameSize(NSSize(width: 400, height: 300))
        XCTAssertEqual(try effectView(view).frame, NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertEqual(labels[1].frame, NSRect(x: margin, y: margin, width: 400 - margin * 2, height: detailHeight))
        XCTAssertEqual(labels[0].frame, NSRect(x: margin, y: margin + detailHeight + margin,
                                               width: 400 - margin * 2, height: labelHeight))
    }

    // The width a label has right after -sizeToFit, measured on a copy of
    // its text and font, since the overlay's layout then stretches the label
    // to the overlay's inset width.
    private func sizedWidth(of label: NSTextField) -> CGFloat? {
        let copy = NSTextField.newLabelStyled()
        copy.font = label.font
        copy.alignment = label.alignment
        copy.stringValue = label.stringValue
        copy.sizeToFit()
        return copy.frame.width
    }
}
