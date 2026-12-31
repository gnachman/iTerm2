//
//  iTermScriptTemplatePickerWindowControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermScriptTemplatePickerWindowController, the
//  modal panel that Scripts > New Python Script shows to choose a Python
//  environment (basic or full) and then a script template (simple or
//  long-running daemon), and for iTermSelectableBox, the clickable box that
//  stands for each choice. The controller is the File's Owner of
//  iTermScriptTemplatePickerWindowController.xib.
//
//  Nothing is put on screen and no modal session runs: the window is loaded
//  but never ordered in, -stopModal is counted instead of acting, and mouse
//  events are made by hand and sent straight to the boxes.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// Takes the place of the application's class while a test runs, so that
// -stopModal is counted instead of acting. It adds no instance variables.
private final class ScriptTemplatePickerStopModalCounter: iTermApplication {
    static var stopModalCount = 0

    override func stopModal() {
        Self.stopModalCount += 1
    }
}

// Takes the place of the window's content view's class, so that the cursor
// rectangles added to the content view are recorded. It adds no instance
// variables.
private final class ScriptTemplatePickerCursorRectRecordingView: NSView {
    static var cursorRects: [(rect: NSRect, cursor: NSCursor)] = []

    override func addCursorRect(_ rect: NSRect, cursor object: NSCursor) {
        Self.cursorRects.append((rect, object))
    }
}

// Takes the place of a plain view's class, so that a frame set through the
// view's animator is applied at once instead of animated, and records every
// frame set on each view. It adds no instance variables.
private final class ScriptTemplatePickerImmediateAnimationView: NSView {
    static var frames: [ObjectIdentifier: [NSRect]] = [:]

    override func animator() -> Self {
        return self
    }

    override var frame: NSRect {
        get {
            return super.frame
        }
        set {
            Self.frames[ObjectIdentifier(self), default: []].append(newValue)
            super.frame = newValue
        }
    }
}

// One tracking rectangle added to a selectable box.
private struct ScriptTemplatePickerTrackingRect {
    var receiver: NSView
    var rect: NSRect
    var owner: AnyObject?
    var assumeInside: Bool
}

// One cursor rectangle added to a selectable box.
private struct ScriptTemplatePickerBoxCursorRect {
    var receiver: NSView
    var rect: NSRect
    var cursor: NSCursor
}

// What the recording subclass of the selectable box class saw.
private enum ScriptTemplatePickerBoxRecorder {
    static var trackingRects: [ScriptTemplatePickerTrackingRect] = []
    static var cursorRects: [ScriptTemplatePickerBoxCursorRect] = []

    static func reset() {
        trackingRects = []
        cursorRects = []
    }

    // A subclass of the selectable box class, made at run time because the
    // class is found by its runtime name, that records each cursor and
    // tracking rectangle added to the box instead of adding it. It adds no
    // instance variables, so a box can be given it as its class.
    static let recordingClass: AnyClass? = {
        guard let base = NSClassFromString("iTermSelectableBox") else {
            return nil
        }
        let name = "iTermSelectableBoxRecorderForScriptTemplatePickerTests"
        // SWIFT-MIGRATION-UNSAFE(system): objc_allocateClassPair takes the new class's name as a C string.
        guard let cls = objc_allocateClassPair(base, name, 0) else {
            return nil
        }
        let cursorSelector = #selector(NSView.addCursorRect(_:cursor:))
        let addCursorRect: @convention(block) (NSView, NSRect, NSCursor) -> Void = { view, rect, cursor in
            cursorRects.append(ScriptTemplatePickerBoxCursorRect(receiver: view, rect: rect, cursor: cursor))
        }
        if let method = class_getInstanceMethod(base, cursorSelector) {
            class_addMethod(cls,
                            cursorSelector,
                            imp_implementationWithBlock(addCursorRect),
                            method_getTypeEncoding(method))
        }
        let trackingSelector = #selector(NSView.addTrackingRect(_:owner:userData:assumeInside:))
        // SWIFT-MIGRATION-UNSAFE(system): the block stands in for -addTrackingRect:owner:userData:assumeInside:, whose user data is a raw pointer.
        let addTrackingRect: @convention(block) (NSView, NSRect, AnyObject?, UnsafeMutableRawPointer?, Bool) -> Int = { view, rect, owner, _, assumeInside in
            trackingRects.append(ScriptTemplatePickerTrackingRect(receiver: view,
                                                                 rect: rect,
                                                                 owner: owner,
                                                                 assumeInside: assumeInside))
            return trackingRects.count
        }
        if let method = class_getInstanceMethod(base, trackingSelector) {
            class_addMethod(cls,
                            trackingSelector,
                            imp_implementationWithBlock(addTrackingRect),
                            method_getTypeEncoding(method))
        }
        objc_registerClassPair(cls)
        return cls
    }()
}

final class iTermScriptTemplatePickerWindowControllerTests: XCTestCase {
    private let controllerName = "iTermScriptTemplatePickerWindowController"
    private let boxName = "iTermSelectableBox"
    private let boxKeys = ["_basic", "_pyenv", "_simple", "_daemon"]
    private var controllers: [NSWindowController] = []

    override func tearDown() {
        for controller in controllers {
            controller.window?.close()
        }
        controllers.removeAll()
        super.tearDown()
    }

    // MARK: - Helpers

    // Makes the controller as the Scripts menu does and loads its nib, which
    // calls -windowDidLoad. The window is never shown.
    private func loadedController() throws -> iTermScriptTemplatePickerWindowController {
        let controller = iTermScriptTemplatePickerWindowController(windowNibName: controllerName)
        controllers.append(controller)
        _ = try XCTUnwrap(controller.window)
        return controller
    }

    private func outlet<T>(_ key: String, of object: NSObject, as type: T.Type) throws -> T {
        return try XCTUnwrap(object.value(forKey: key) as? T, key)
    }

    private func box(_ key: String, of controller: NSWindowController) throws -> NSBox {
        return try outlet(key, of: controller, as: NSBox.self)
    }

    private func selectionEffect(of box: NSBox) throws -> NSVisualEffectView {
        return try outlet("_selectionEffect", of: box, as: NSVisualEffectView.self)
    }

    private func environmentView(_ controller: NSWindowController) throws -> NSView {
        return try outlet("_environmentView", of: controller, as: NSView.self)
    }

    private func templateView(_ controller: NSWindowController) throws -> NSView {
        return try outlet("_templateView", of: controller, as: NSView.self)
    }

    private func send(_ action: String, to controller: NSWindowController, with argument: Any? = nil) {
        _ = controller.perform(NSSelectorFromString(action), with: argument)
    }

    private func mouseEvent(_ type: NSEvent.EventType, clickCount: Int) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.mouseEvent(with: type,
                                                location: NSPoint(x: 5, y: 5),
                                                modifierFlags: [],
                                                timestamp: 0,
                                                windowNumber: 0,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: clickCount,
                                                pressure: 1))
    }

    // Runs the block with the application's class replaced by the counter
    // and returns how many times -stopModal was sent.
    private func countingStopModal(_ block: () throws -> Void) rethrows -> Int {
        let app = NSApplication.shared
        guard let originalClass = object_getClass(app) else {
            XCTFail("The application has no class")
            return -1
        }
        ScriptTemplatePickerStopModalCounter.stopModalCount = 0
        object_setClass(app, ScriptTemplatePickerStopModalCounter.self)
        defer {
            object_setClass(app, originalClass)
        }
        try block()
        return ScriptTemplatePickerStopModalCounter.stopModalCount
    }

    // The view and every view below it, parents before their subviews, in
    // subview order.
    private func hierarchy(of view: NSView) -> [NSView] {
        return [view] + view.subviews.flatMap { hierarchy(of: $0) }
    }

    // MARK: - The nib

    func testTheNibMakesEveryObjectOfItsClassAndConnectsEveryOutletAndAction() throws {
        XCTAssertNotNil(NSClassFromString(controllerName))
        XCTAssertNotNil(NSClassFromString(boxName))
        let controller = try loadedController()
        XCTAssertEqual(NSStringFromClass(type(of: controller)), controllerName)
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window is NSPanel)
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(window.delegate === controller)
        let contentView = try XCTUnwrap(window.contentView)

        let environment = try environmentView(controller)
        let templates = try templateView(controller)
        XCTAssertTrue(environment.superview === contentView)
        XCTAssertNil(templates.superview)

        for key in boxKeys {
            let box = try box(key, of: controller)
            XCTAssertEqual(NSStringFromClass(type(of: box)), boxName, key)
            XCTAssertTrue(box.value(forKey: "delegate") as AnyObject? === controller, key)
            let effect = try selectionEffect(of: box)
            XCTAssertTrue(effect.isDescendant(of: box), key)
        }
        for key in ["_basic", "_pyenv"] {
            XCTAssertTrue(try box(key, of: controller).isDescendant(of: environment), key)
        }
        for key in ["_simple", "_daemon"] {
            XCTAssertTrue(try box(key, of: controller).isDescendant(of: templates), key)
        }

        let buttons = hierarchy(of: contentView).compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.map { $0.title }, ["Cancel"])
        let cancel = try XCTUnwrap(buttons.first)
        XCTAssertTrue(cancel.target === controller)
        XCTAssertEqual(cancel.action, NSSelectorFromString("cancel:"))
        XCTAssertTrue(controller.responds(to: NSSelectorFromString("cancel:")))
        XCTAssertTrue(controller.responds(to: NSSelectorFromString("didSelectSelectableBox:")))
    }

    // MARK: - iTermSelectableBox

    func testAwakeFromNibHidesEachSelectionEffectAndMakesItAnActiveSelectionWithinTheWindow() throws {
        let controller = try loadedController()
        for key in boxKeys {
            let effect = try selectionEffect(of: try box(key, of: controller))
            XCTAssertTrue(effect.isHidden, key)
            XCTAssertEqual(effect.material, .selection, key)
            XCTAssertEqual(effect.blendingMode, .withinWindow, key)
            XCTAssertEqual(effect.state, .active, key)
        }
    }

    func testMouseDownShowsTheSelectionEffectWithoutSelecting() throws {
        let controller = try loadedController()
        let basic = try box("_basic", of: controller)
        let event = try mouseEvent(.leftMouseDown, clickCount: 1)
        let stops = countingStopModal {
            basic.mouseDown(with: event)
        }
        XCTAssertFalse(try selectionEffect(of: basic).isHidden)
        XCTAssertTrue(try selectionEffect(of: try box("_pyenv", of: controller)).isHidden)
        XCTAssertEqual(controller.selectedEnvironment, iTermScriptEnvironment.none)
        XCTAssertNil(try templateView(controller).superview)
        XCTAssertEqual(stops, 0)
    }

    func testSingleClickMouseUpHidesTheSelectionEffectAndSelectsTheBox() throws {
        let controller = try loadedController()
        let pyenv = try box("_pyenv", of: controller)
        let down = try mouseEvent(.leftMouseDown, clickCount: 1)
        let up = try mouseEvent(.leftMouseUp, clickCount: 1)
        let stops = countingStopModal {
            pyenv.mouseDown(with: down)
            pyenv.mouseUp(with: up)
        }
        XCTAssertTrue(try selectionEffect(of: pyenv).isHidden)
        XCTAssertEqual(controller.selectedEnvironment, .privateEnvironment)
        XCTAssertEqual(controller.selectedTemplate, iTermScriptTemplate.none)
        XCTAssertTrue(try templateView(controller).superview === controller.window?.contentView)
        XCTAssertEqual(stops, 0)
    }

    func testSingleClickOnATemplateBoxSelectsItsTemplateAndStopsTheModalSession() throws {
        let controller = try loadedController()
        let daemon = try box("_daemon", of: controller)
        let up = try mouseEvent(.leftMouseUp, clickCount: 1)
        let stops = countingStopModal {
            daemon.mouseUp(with: up)
        }
        XCTAssertEqual(controller.selectedTemplate, .daemon)
        XCTAssertEqual(controller.selectedEnvironment, iTermScriptEnvironment.none)
        XCTAssertEqual(stops, 1)
    }

    func testDoubleClickMouseUpHidesTheSelectionEffectWithoutSelecting() throws {
        let controller = try loadedController()
        let basic = try box("_basic", of: controller)
        let down = try mouseEvent(.leftMouseDown, clickCount: 2)
        let up = try mouseEvent(.leftMouseUp, clickCount: 2)
        let stops = countingStopModal {
            basic.mouseDown(with: down)
            basic.mouseUp(with: up)
        }
        XCTAssertTrue(try selectionEffect(of: basic).isHidden)
        XCTAssertEqual(controller.selectedEnvironment, iTermScriptEnvironment.none)
        XCTAssertNil(try templateView(controller).superview)
        XCTAssertEqual(stops, 0)
    }

    func testResetCursorRectsAddsTheArrowCursorOverTheBoxsBounds() throws {
        let controller = try loadedController()
        let simple = try box("_simple", of: controller)
        let recordingClass: AnyClass = try XCTUnwrap(ScriptTemplatePickerBoxRecorder.recordingClass)
        let originalClass: AnyClass = try XCTUnwrap(object_getClass(simple))
        ScriptTemplatePickerBoxRecorder.reset()
        object_setClass(simple, recordingClass)
        defer {
            object_setClass(simple, originalClass)
            ScriptTemplatePickerBoxRecorder.reset()
        }
        simple.resetCursorRects()
        let rects = ScriptTemplatePickerBoxRecorder.cursorRects
        XCTAssertEqual(rects.count, 1)
        XCTAssertTrue(rects.first?.receiver === simple)
        XCTAssertEqual(rects.first?.rect, simple.bounds)
        XCTAssertTrue(rects.first?.cursor === NSCursor.arrow)
        XCTAssertTrue(ScriptTemplatePickerBoxRecorder.trackingRects.isEmpty)
    }

    // MARK: - -windowDidLoad

    // Loading the nib has already called -windowDidLoad once, before the
    // recorders could be put in place, so the test calls it again.
    func testWindowDidLoadAddsArrowCursorRectsAndTracksTheEnvironmentBoxes() throws {
        let controller = try loadedController()
        let contentView = try XCTUnwrap(controller.window?.contentView)
        let boxes = try boxKeys.map { try box($0, of: controller) }
        let recordingClass: AnyClass = try XCTUnwrap(ScriptTemplatePickerBoxRecorder.recordingClass)
        let originalContentViewClass: AnyClass = try XCTUnwrap(object_getClass(contentView))
        XCTAssertTrue(originalContentViewClass === NSView.self)
        let originalBoxClass: AnyClass = try XCTUnwrap(object_getClass(boxes[0]))

        ScriptTemplatePickerCursorRectRecordingView.cursorRects = []
        ScriptTemplatePickerBoxRecorder.reset()
        object_setClass(contentView, ScriptTemplatePickerCursorRectRecordingView.self)
        for box in boxes {
            object_setClass(box, recordingClass)
        }
        defer {
            object_setClass(contentView, originalContentViewClass)
            for box in boxes {
                object_setClass(box, originalBoxClass)
            }
            ScriptTemplatePickerCursorRectRecordingView.cursorRects = []
            ScriptTemplatePickerBoxRecorder.reset()
        }

        controller.windowDidLoad()

        // Every view in the content view's hierarchy, the content view first,
        // gives its bounds as a cursor rectangle of the content view.
        let views = hierarchy(of: contentView)
        let cursorRects = ScriptTemplatePickerCursorRectRecordingView.cursorRects
        XCTAssertGreaterThan(views.count, 10)
        XCTAssertEqual(cursorRects.map { $0.rect }, views.map { $0.bounds })
        XCTAssertTrue(cursorRects.allSatisfy { $0.cursor === NSCursor.arrow })
        XCTAssertTrue(ScriptTemplatePickerBoxRecorder.cursorRects.isEmpty)

        // Only the two environment boxes get a tracking rectangle, over their
        // own bounds and owned by themselves.
        let tracking = ScriptTemplatePickerBoxRecorder.trackingRects
        XCTAssertEqual(tracking.count, 2)
        for (record, box) in zip(tracking, [boxes[0], boxes[1]]) {
            XCTAssertTrue(record.receiver === box)
            XCTAssertEqual(record.rect, box.bounds)
            XCTAssertTrue(record.owner === box)
            XCTAssertFalse(record.assumeInside)
        }
    }

    // MARK: - Choosing an environment

    func testBasicEnvironmentSelectsTheBasicEnvironmentAndShowsTheTemplates() throws {
        let controller = try loadedController()
        let stops = countingStopModal {
            send("basicEnvironment:", to: controller)
        }
        XCTAssertEqual(controller.selectedEnvironment, .basic)
        XCTAssertEqual(controller.selectedTemplate, iTermScriptTemplate.none)
        XCTAssertTrue(try templateView(controller).superview === controller.window?.contentView)
        XCTAssertEqual(stops, 0)
    }

    func testFullEnvironmentSelectsThePrivateEnvironmentAndShowsTheTemplates() throws {
        let controller = try loadedController()
        let stops = countingStopModal {
            send("fullEnvironment:", to: controller)
        }
        XCTAssertEqual(controller.selectedEnvironment, .privateEnvironment)
        XCTAssertEqual(controller.selectedTemplate, iTermScriptTemplate.none)
        XCTAssertTrue(try templateView(controller).superview === controller.window?.contentView)
        XCTAssertEqual(stops, 0)
    }

    // The environment view moves left by its own width and the template view
    // takes its place. AppKit advances an animation of a window that is not
    // on screen only when the window is drawn, so both views get a class
    // whose animator is the view itself; each frame the controller sets is
    // then applied at once and recorded.
    func testShowingTheTemplatesSlidesTheEnvironmentViewOutAndTheTemplateViewIn() throws {
        let controller = try loadedController()
        let environment = try environmentView(controller)
        let templates = try templateView(controller)
        XCTAssertEqual(environment.frame, NSRect(x: 0, y: 47, width: 480, height: 285))
        XCTAssertEqual(templates.frame, NSRect(x: 0, y: 0, width: 480, height: 285))
        let originalClass: AnyClass = try XCTUnwrap(object_getClass(environment))
        XCTAssertTrue(originalClass === NSView.self)
        XCTAssertTrue(object_getClass(templates) === NSView.self)
        ScriptTemplatePickerImmediateAnimationView.frames = [:]
        object_setClass(environment, ScriptTemplatePickerImmediateAnimationView.self)
        object_setClass(templates, ScriptTemplatePickerImmediateAnimationView.self)
        defer {
            object_setClass(environment, originalClass)
            object_setClass(templates, originalClass)
            ScriptTemplatePickerImmediateAnimationView.frames = [:]
        }

        _ = countingStopModal {
            send("basicEnvironment:", to: controller)
        }

        // The template view is first put just right of the environment view,
        // at its height, and then both slide left by the environment view's
        // width.
        let frames = ScriptTemplatePickerImmediateAnimationView.frames
        XCTAssertEqual(frames[ObjectIdentifier(environment)],
                       [NSRect(x: -480, y: 47, width: 480, height: 285)])
        XCTAssertEqual(frames[ObjectIdentifier(templates)],
                       [NSRect(x: 480, y: 47, width: 480, height: 285),
                        NSRect(x: 0, y: 47, width: 480, height: 285)])
        XCTAssertEqual(environment.frame, NSRect(x: -480, y: 47, width: 480, height: 285))
        XCTAssertEqual(templates.frame, NSRect(x: 0, y: 47, width: 480, height: 285))
    }

    // MARK: - Choosing a template

    func testSimpleTemplateSelectsTheSimpleTemplateAndStopsTheModalSession() throws {
        let controller = try loadedController()
        let stops = countingStopModal {
            send("basicEnvironment:", to: controller)
            send("simpleTemplate:", to: controller)
        }
        XCTAssertEqual(controller.selectedTemplate, .simple)
        XCTAssertEqual(controller.selectedEnvironment, .basic)
        XCTAssertEqual(stops, 1)
    }

    func testDaemonTemplateSelectsTheDaemonTemplateAndStopsTheModalSession() throws {
        let controller = try loadedController()
        let stops = countingStopModal {
            send("fullEnvironment:", to: controller)
            send("daemonTemplate:", to: controller)
        }
        XCTAssertEqual(controller.selectedTemplate, .daemon)
        XCTAssertEqual(controller.selectedEnvironment, .privateEnvironment)
        XCTAssertEqual(stops, 1)
    }

    func testCancelClearsBothChoicesAndStopsTheModalSession() throws {
        let controller = try loadedController()
        let stops = countingStopModal {
            send("fullEnvironment:", to: controller)
            send("simpleTemplate:", to: controller)
            send("cancel:", to: controller)
        }
        XCTAssertEqual(controller.selectedTemplate, iTermScriptTemplate.none)
        XCTAssertEqual(controller.selectedEnvironment, iTermScriptEnvironment.none)
        XCTAssertEqual(stops, 2)
    }

    // MARK: - The box delegate

    func testDidSelectSelectableBoxSendsEachBoxsAction() throws {
        let expected: [(key: String, environment: iTermScriptEnvironment, template: iTermScriptTemplate, stops: Int, showsTemplates: Bool)] = [
            ("_basic", .basic, .none, 0, true),
            ("_pyenv", .privateEnvironment, .none, 0, true),
            ("_simple", .none, .simple, 1, false),
            ("_daemon", .none, .daemon, 1, false),
        ]
        for item in expected {
            let controller = try loadedController()
            let box = try box(item.key, of: controller)
            let stops = countingStopModal {
                send("didSelectSelectableBox:", to: controller, with: box)
            }
            XCTAssertEqual(controller.selectedEnvironment, item.environment, item.key)
            XCTAssertEqual(controller.selectedTemplate, item.template, item.key)
            XCTAssertEqual(stops, item.stops, item.key)
            XCTAssertEqual(try templateView(controller).superview != nil, item.showsTemplates, item.key)
        }
    }

    func testDidSelectSelectableBoxIgnoresABoxThatIsNotOneOfItsOwn() throws {
        let controller = try loadedController()
        let boxClass = try XCTUnwrap(NSClassFromString(boxName) as? NSBox.Type)
        let stranger = boxClass.init(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        let stops = countingStopModal {
            send("didSelectSelectableBox:", to: controller, with: stranger)
        }
        XCTAssertEqual(controller.selectedEnvironment, iTermScriptEnvironment.none)
        XCTAssertEqual(controller.selectedTemplate, iTermScriptTemplate.none)
        XCTAssertNil(try templateView(controller).superview)
        XCTAssertEqual(stops, 0)
    }
}
