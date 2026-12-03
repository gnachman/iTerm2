//
//  iTermUnobtrusiveMessageTests.swift
//  ModernTests
//
//  Characterization tests for iTermUnobtrusiveMessage, the small banner that
//  a session view slides in from its top right corner to show a short
//  message (for example “Password sent.”) and slides out again. The view is
//  made with -initWithMessage:, which sizes it to a label inside a visual
//  effect view and leaves it transparent. -animateFromTopRightWithCompletion:
//  places it just outside the superview's right edge, makes it opaque and
//  starts sliding it in; after a delay of the view's duration it slides it
//  out, fades it, and calls the completion block. A second call while that
//  is in progress does nothing.
//
//  The tests never wait for an animation. The slide in is read through the
//  view's animator, which reports the frame the animation is heading to,
//  while the view's own frame is still where the animation starts. The
//  slide out and the completion are reached by replacing NSView's two
//  animation helpers with recorders whose completion blocks the test calls
//  itself. Nothing is put on screen.
//

import XCTest
import ObjectiveC
import QuartzCore
@testable import iTerm2SharedARC

final class iTermUnobtrusiveMessageTests: XCTestCase {
    private let unitClassName = "iTermUnobtrusiveMessage"

    private func viewClass() throws -> NSView.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSView.Type)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    // The visual effect view that the message view holds as its only subview,
    // and the label inside it.
    private func parts(of view: NSView,
                       file: StaticString = #filePath,
                       line: UInt = #line) throws -> (NSVisualEffectView, NSTextField) {
        XCTAssertEqual(view.subviews.count, 1, file: file, line: line)
        let effectView = try XCTUnwrap(view.subviews.first as? NSVisualEffectView, file: file, line: line)
        XCTAssertEqual(effectView.subviews.count, 1, file: file, line: line)
        let label = try XCTUnwrap(effectView.subviews.first as? NSTextField, file: file, line: line)
        return (effectView, label)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls = try viewClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSView.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls = try viewClass()
        XCTAssertEqual(instanceMethodEncoding(cls, "initWithMessage:"), "@24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "duration"), "d16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setDuration:"), "v24@0:8d16")
        XCTAssertEqual(instanceMethodEncoding(cls, "animateFromTopRightWithCompletion:"), "v24@0:8@?16")
    }

    // duration is a readwrite, nonatomic double.
    func testDurationPropertyAttributes() throws {
        let cls = try viewClass()
        let property = try XCTUnwrap(class_getProperty(cls, "duration"))
        let attributes = try XCTUnwrap(property_getAttributes(property))
        let parts = String(cString: attributes).split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "Td")
        XCTAssertTrue(parts.contains("N"), parts.joined(separator: ","))
        XCTAssertFalse(parts.contains("R"), parts.joined(separator: ","))
    }

    // MARK: - Initialization

    func testInitialDurationIsOneSecondAndRoundTrips() {
        let view = iTermUnobtrusiveMessage(message: "Hello")
        XCTAssertEqual(view.duration, 1)
        view.duration = 2.5
        XCTAssertEqual(view.duration, 2.5)
        view.duration = 0
        XCTAssertEqual(view.duration, 0)
    }

    func testStartsTransparentWithNoSuperview() throws {
        let view = iTermUnobtrusiveMessage(message: "Hello")
        XCTAssertTrue(type(of: view) == (try viewClass()))
        XCTAssertEqual(view.alphaValue, 0)
        XCTAssertNil(view.superview)
    }

    // The label shows the message, sized to fit it, inset by 8 points on
    // every side of the view. The visual effect view fills the view.
    func testLayoutWrapsTheLabelWithAnEightPointMargin() throws {
        let view = iTermUnobtrusiveMessage(message: "Switching to alternate screen")
        let (effectView, label) = try parts(of: view)
        XCTAssertEqual(label.stringValue, "Switching to alternate screen")
        let labelSize = label.frame.size
        XCTAssertGreaterThan(labelSize.width, 0)
        XCTAssertGreaterThan(labelSize.height, 0)
        XCTAssertEqual(label.frame.origin, NSPoint(x: 8, y: 8))
        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: labelSize.width + 16, height: labelSize.height + 16))
        XCTAssertEqual(effectView.frame, view.bounds)

        // The label was sized to fit its text, so fitting it again changes
        // nothing.
        label.sizeToFit()
        XCTAssertEqual(label.frame.size, labelSize)
    }

    func testALongerMessageMakesAWiderView() throws {
        let short = iTermUnobtrusiveMessage(message: "Hi")
        let long = iTermUnobtrusiveMessage(message: "Clipboard contents reported to the application")
        XCTAssertGreaterThan(long.frame.width, short.frame.width)
        XCTAssertEqual(long.frame.height, short.frame.height)
    }

    // The label is a plain, non-editable label without border or background.
    func testLabelIsAPlainLabel() throws {
        let view = iTermUnobtrusiveMessage(message: "Password sent.")
        let (_, label) = try parts(of: view)
        XCTAssertFalse(label.isEditable)
        XCTAssertFalse(label.isBordered)
        XCTAssertFalse(label.isBezeled)
        XCTAssertFalse(label.drawsBackground)
    }

    // The visual effect view is an active sheet material blended within the
    // window, on a layer with rounded corners and a one point gray border.
    func testVisualEffectViewAppearance() throws {
        let view = iTermUnobtrusiveMessage(message: "Password sent.")
        let (effectView, _) = try parts(of: view)
        XCTAssertEqual(effectView.blendingMode, .withinWindow)
        XCTAssertEqual(effectView.material, .sheet)
        XCTAssertEqual(effectView.state, .active)
        XCTAssertTrue(effectView.wantsLayer)
        let layer = try XCTUnwrap(effectView.layer)
        XCTAssertEqual(layer.cornerRadius, 6)
        XCTAssertEqual(layer.borderWidth, 1)
        let border = try XCTUnwrap(layer.borderColor)
        let expected = try XCTUnwrap(NSColor.gray.cgColor.converted(
            to: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), intent: .defaultIntent, options: nil))
        let actual = try XCTUnwrap(border.converted(
            to: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), intent: .defaultIntent, options: nil))
        let expectedComponents = try XCTUnwrap(expected.components)
        let actualComponents = try XCTUnwrap(actual.components)
        XCTAssertEqual(actualComponents.count, expectedComponents.count)
        for (a, e) in zip(actualComponents, expectedComponents) {
            XCTAssertEqual(a, e, accuracy: 0.001)
        }
    }

    // MARK: - Animation

    // The view is placed with its left edge on the superview's right edge, 8
    // points below the superview's top, made opaque, and sent sliding left
    // until its right edge is 8 points inside the superview's right edge.
    func testAnimationStartsJustOutsideTheTopRightCorner() throws {
        let superview = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let view = iTermUnobtrusiveMessage(message: "Switched to profile “Default”.")
        superview.addSubview(view)
        let size = view.frame.size
        var completions = 0
        view.animateFromTopRight {
            completions += 1
        }
        XCTAssertEqual(view.frame, NSRect(x: 400, y: 300 - size.height - 8, width: size.width, height: size.height))
        XCTAssertEqual(view.alphaValue, 1)
        XCTAssertEqual(view.animator().frame,
                       NSRect(x: 400 - size.width - 8, y: 300 - size.height - 8, width: size.width, height: size.height))
        XCTAssertEqual(completions, 0)
    }

    // The placement uses the superview's bounds, not its frame.
    func testAnimationUsesTheSuperviewBounds() throws {
        let superview = NSView(frame: NSRect(x: 50, y: 70, width: 300, height: 200))
        superview.bounds = NSRect(x: 10, y: 20, width: 300, height: 200)
        let view = iTermUnobtrusiveMessage(message: "Hello")
        superview.addSubview(view)
        let size = view.frame.size
        view.animateFromTopRight {}
        XCTAssertEqual(view.frame.origin, NSPoint(x: 310, y: 220 - size.height - 8))
        XCTAssertEqual(view.animator().frame.origin, NSPoint(x: 310 - size.width - 8, y: 220 - size.height - 8))
    }

    // With no superview the bounds are the zero rectangle, so the view's left
    // edge is placed at x = 0 and its top 8 points below y = 0.
    func testAnimationWithoutASuperviewUsesAnEmptyRectangle() throws {
        let view = iTermUnobtrusiveMessage(message: "Hello")
        let size = view.frame.size
        view.animateFromTopRight {}
        XCTAssertEqual(view.frame, NSRect(x: 0, y: -size.height - 8, width: size.width, height: size.height))
        XCTAssertEqual(view.alphaValue, 1)
        XCTAssertEqual(view.animator().frame.origin, NSPoint(x: -size.width - 8, y: -size.height - 8))
    }

    // While an animation is in progress, another request changes nothing.
    func testSecondRequestWhileAnimatingIsIgnored() throws {
        let superview = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let view = iTermUnobtrusiveMessage(message: "Hello")
        superview.addSubview(view)
        view.animateFromTopRight {}
        let moved = NSRect(x: 5, y: 6, width: 7, height: 8)
        view.frame = moved
        view.alphaValue = 0.25
        var secondCompletions = 0
        view.animateFromTopRight {
            secondCompletions += 1
        }
        XCTAssertEqual(view.frame, moved)
        XCTAssertEqual(view.alphaValue, 0.25)
        XCTAssertEqual(secondCompletions, 0)
    }

    // MARK: - Animation, with the animation helpers replaced

    // Runs body while NSView's two animation helpers are replaced by
    // recorders that run the animations block at once and keep the
    // completion block for the test to call, and puts the originals back.
    private func recordingAnimations(_ recorder: UnobtrusiveAnimationRecorder,
                                     _ body: () throws -> Void) throws {
        let slideInSelector = NSSelectorFromString("it_animateWithDuration:animations:completion:")
        let slideOutSelector = NSSelectorFromString("animateWithDuration:delay:animations:completion:")
        let slideInMethod = try XCTUnwrap(class_getClassMethod(NSView.self, slideInSelector))
        let slideOutMethod = try XCTUnwrap(class_getClassMethod(NSView.self, slideOutSelector))
        let slideIn: @convention(block) (AnyObject,
                                         Double,
                                         @convention(block) () -> Void,
                                         (@convention(block) (Bool) -> Void)?) -> Void = { _, duration, animations, completion in
            recorder.slideIns.append(duration)
            animations()
            recorder.pending.append(completion)
        }
        let slideOut: @convention(block) (AnyObject,
                                          Double,
                                          Double,
                                          @convention(block) () -> Void,
                                          (@convention(block) (Bool) -> Void)?) -> AnyObject? = { _, duration, delay, animations, completion in
            recorder.slideOuts.append(UnobtrusiveSlideOut(duration: duration, delay: delay))
            animations()
            recorder.pending.append(completion)
            return nil
        }
        let slideInIMP = imp_implementationWithBlock(slideIn)
        let slideOutIMP = imp_implementationWithBlock(slideOut)
        let originalSlideIn = method_setImplementation(slideInMethod, slideInIMP)
        let originalSlideOut = method_setImplementation(slideOutMethod, slideOutIMP)
        defer {
            method_setImplementation(slideInMethod, originalSlideIn)
            method_setImplementation(slideOutMethod, originalSlideOut)
            imp_removeBlock(slideInIMP)
            imp_removeBlock(slideOutIMP)
        }
        try body()
    }

    // Calls the oldest completion block a replaced helper kept, as the helper
    // would when its animation ended.
    private func finishNextAnimation(_ recorder: UnobtrusiveAnimationRecorder,
                                     file: StaticString = #filePath,
                                     line: UInt = #line) {
        guard !recorder.pending.isEmpty else {
            XCTFail("no animation is in progress", file: file, line: line)
            return
        }
        let completion = recorder.pending.removeFirst()
        XCTAssertNotNil(completion, file: file, line: line)
        completion?(true)
    }

    // The slide in takes 0.2 seconds. Only when it ends does the slide out
    // start: it takes 0.2 seconds, waits for the view's duration as read at
    // that moment, and heads back to the outside frame while fading to
    // transparent. The completion block is not called before the slide out
    // ends.
    func testSlideOutFollowsTheSlideInAfterTheViewsDuration() throws {
        let recorder = UnobtrusiveAnimationRecorder()
        try recordingAnimations(recorder) {
            let superview = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            let view = iTermUnobtrusiveMessage(message: "Hello")
            superview.addSubview(view)
            let size = view.frame.size
            let outside = NSRect(x: 400, y: 300 - size.height - 8, width: size.width, height: size.height)
            view.duration = 2.5
            var completions = 0
            view.animateFromTopRight {
                completions += 1
            }
            XCTAssertEqual(recorder.slideIns, [0.2])
            XCTAssertEqual(recorder.slideOuts, [])
            XCTAssertEqual(view.animator().frame.origin.x, 400 - size.width - 8)

            view.duration = 4
            finishNextAnimation(recorder)
            XCTAssertEqual(recorder.slideIns, [0.2])
            XCTAssertEqual(recorder.slideOuts, [UnobtrusiveSlideOut(duration: 0.2, delay: 4)])
            XCTAssertEqual(view.animator().frame, outside)
            XCTAssertEqual(view.animator().alphaValue, 0)
            XCTAssertEqual(completions, 0)
        }
    }

    // The completion block is called once, when the slide out ends.
    func testCompletionIsCalledOnceWhenTheSlideOutEnds() throws {
        let recorder = UnobtrusiveAnimationRecorder()
        try recordingAnimations(recorder) {
            let superview = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            let view = iTermUnobtrusiveMessage(message: "Hello")
            superview.addSubview(view)
            var completions = 0
            view.animateFromTopRight {
                completions += 1
            }
            finishNextAnimation(recorder)
            XCTAssertEqual(completions, 0)
            finishNextAnimation(recorder)
            XCTAssertEqual(completions, 1)
            XCTAssertTrue(recorder.pending.isEmpty)
        }
    }

    // Once the completion block has been called, the view accepts another
    // request and animates again.
    func testAnotherRequestIsAcceptedAfterTheCompletion() throws {
        let recorder = UnobtrusiveAnimationRecorder()
        try recordingAnimations(recorder) {
            let superview = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            let view = iTermUnobtrusiveMessage(message: "Hello")
            superview.addSubview(view)
            view.animateFromTopRight {}
            finishNextAnimation(recorder)
            finishNextAnimation(recorder)
            var secondCompletions = 0
            view.animateFromTopRight {
                secondCompletions += 1
            }
            XCTAssertEqual(recorder.slideIns, [0.2, 0.2])
            finishNextAnimation(recorder)
            finishNextAnimation(recorder)
            XCTAssertEqual(secondCompletions, 1)
        }
    }
}

// What the replaced slide out helper was asked to do.
private struct UnobtrusiveSlideOut: Equatable {
    var duration: Double
    var delay: Double
}

// What the replaced animation helpers recorded, and the completion blocks
// they kept, oldest first.
private final class UnobtrusiveAnimationRecorder {
    var slideIns = [Double]()
    var slideOuts = [UnobtrusiveSlideOut]()
    var pending = [((Bool) -> Void)?]()
}
