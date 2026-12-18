//
//  iTermLegacyViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermLegacyView, the view a session draws its
//  text into when the GPU renderer is not in use. The view does no drawing of
//  its own: it clips the dirty rectangle to its bounds and hands it to its
//  delegate. It is flipped, it frees its layer's contents when it is hidden,
//  and it asks to be redrawn when it is shown again. Nothing is put on
//  screen: the views are never added to a window.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermLegacyViewTests: XCTestCase {
    // Records each drawRect: call the view forwards.
    private final class RecordingDelegate: NSObject, iTermLegacyViewDelegate {
        var calls: [(view: iTermLegacyView, rect: NSRect)] = []

        func legacyView(_ legacyView: iTermLegacyView, draw dirtyRect: NSRect) {
            calls.append((legacyView, dirtyRect))
        }
    }

    private func makeView() -> iTermLegacyView {
        return iTermLegacyView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
    }

    // MARK: - drawRect:

    func testDrawRectPassesTheDirtyRectClippedToTheBoundsToTheDelegate() {
        let view = makeView()
        let delegate = RecordingDelegate()
        view.delegate = delegate

        view.draw(NSRect(x: -10, y: 20, width: 50, height: 100))

        XCTAssertEqual(delegate.calls.count, 1)
        XCTAssertTrue(delegate.calls.first?.view === view)
        XCTAssertEqual(delegate.calls.first?.rect, NSRect(x: 0, y: 20, width: 40, height: 30))
    }

    func testDrawRectInsideTheBoundsIsPassedUnchanged() {
        let view = makeView()
        let delegate = RecordingDelegate()
        view.delegate = delegate

        view.draw(NSRect(x: 5, y: 6, width: 7, height: 8))

        XCTAssertEqual(delegate.calls.map(\.rect), [NSRect(x: 5, y: 6, width: 7, height: 8)])
    }

    // NSIntersectionRect gives the zero rectangle when the two rectangles do
    // not overlap, including when they only share an edge. CGRect's
    // intersection(_:) would give the null rectangle or an empty rectangle on
    // the shared edge instead.
    func testDrawRectOutsideTheBoundsPassesTheZeroRect() {
        let view = makeView()
        let delegate = RecordingDelegate()
        view.delegate = delegate

        view.draw(NSRect(x: 200, y: 200, width: 10, height: 10))
        view.draw(NSRect(x: 100, y: 0, width: 10, height: 10))

        XCTAssertEqual(delegate.calls.map(\.rect), [NSRect.zero, NSRect.zero])
    }

    func testDrawRectWithoutADelegateDoesNothing() {
        let view = makeView()
        view.draw(NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertNil(view.delegate)
    }

    // MARK: - delegate

    func testDelegateIsWeak() {
        let view = makeView()
        autoreleasepool {
            let delegate = RecordingDelegate()
            view.delegate = delegate
            XCTAssertTrue(view.delegate === delegate)
        }
        XCTAssertNil(view.delegate)
    }

    // MARK: - isFlipped

    func testIsFlipped() {
        XCTAssertTrue(makeView().isFlipped)
    }

    // MARK: - setHidden:

    private func makeLayerBackedView() throws -> (iTermLegacyView, CALayer) {
        let view = makeView()
        view.wantsLayer = true
        let layer = try XCTUnwrap(view.layer)
        return (view, layer)
    }

    private func someContents() -> NSImage {
        return NSImage(size: NSSize(width: 4, height: 4))
    }

    func testHidingAVisibleViewFreesTheLayerContents() throws {
        let (view, layer) = try makeLayerBackedView()
        layer.contents = someContents()

        view.isHidden = true

        XCTAssertTrue(view.isHidden)
        XCTAssertNil(layer.contents)
    }

    func testHidingAnAlreadyHiddenViewKeepsTheLayerContents() throws {
        let (view, layer) = try makeLayerBackedView()
        view.isHidden = true
        let contents = someContents()
        layer.contents = contents

        view.isHidden = true

        XCTAssertTrue(view.isHidden)
        XCTAssertTrue((layer.contents as AnyObject?) === contents)
    }

    func testShowingAVisibleViewKeepsTheLayerContents() throws {
        let (view, layer) = try makeLayerBackedView()
        let contents = someContents()
        layer.contents = contents

        view.isHidden = false

        XCTAssertFalse(view.isHidden)
        XCTAssertTrue((layer.contents as AnyObject?) === contents)
    }

    // Records each value given to -setNeedsDisplay:, so a test can see
    // whether the view asked for redisplay, and passes it on to the class
    // under test.
    private final class RecordingLegacyView: iTermLegacyView {
        var needsDisplayRequests: [Bool] = []

        override var needsDisplay: Bool {
            get {
                return super.needsDisplay
            }
            set {
                needsDisplayRequests.append(newValue)
                super.needsDisplay = newValue
            }
        }
    }

    func testShowingAHiddenViewAsksForRedisplay() {
        let view = RecordingLegacyView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
        view.isHidden = true
        view.needsDisplayRequests.removeAll()

        view.isHidden = false

        XCTAssertFalse(view.isHidden)
        XCTAssertEqual(view.needsDisplayRequests, [true])
    }

    func testShowingAVisibleViewDoesNotAskForRedisplay() {
        let view = RecordingLegacyView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))

        view.isHidden = false

        XCTAssertFalse(view.isHidden)
        XCTAssertEqual(view.needsDisplayRequests, [])
    }

    func testHidingAVisibleViewDoesNotAskForRedisplay() {
        let view = RecordingLegacyView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))

        view.isHidden = true

        XCTAssertTrue(view.isHidden)
        XCTAssertEqual(view.needsDisplayRequests, [])
    }

    // MARK: - setNeedsDisplay:

    // NSView passes a request for redisplay of a layer-backed view on to its
    // layer. Displaying the layer first clears the layer's flag, so the flag
    // is set again only if the request reaches NSView.
    func testSetNeedsDisplayReachesNSView() throws {
        let view = makeView()
        view.wantsLayer = true
        let layer = try XCTUnwrap(view.layer)
        layer.displayIfNeeded()
        XCTAssertFalse(layer.needsDisplay())

        view.needsDisplay = true

        XCTAssertTrue(layer.needsDisplay())
    }

    // MARK: - Runtime shape

    // SessionView creates the view with -init and reaches the class and its
    // members by these names from Objective-C.
    func testRuntimeNameSuperclassAndSelectors() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermLegacyView"))
        XCTAssertTrue(class_getSuperclass(cls) === NSView.self)
        for name in ["delegate", "setDelegate:", "drawRect:", "isFlipped", "setHidden:", "setNeedsDisplay:"] {
            XCTAssertTrue(class_getInstanceMethod(cls, NSSelectorFromString(name)) != nil, name)
        }
        let view = iTermLegacyView()
        XCTAssertEqual(view.frame, .zero)
    }
}
