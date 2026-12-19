//
//  iTermStatusBarKnobActionViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarKnobActionViewController, the
//  status bar setup's control for an action knob: a “Configure Action…”
//  button that opens iTermEditKeyActionWindowController as a sheet and keeps
//  the edited action's dictionary as the knob's value. The tests use the
//  class through its initializer and the iTermStatusBarKnobViewController
//  protocol, as the setup knobs controller does, and press the button
//  through its target and action.
//

import XCTest
@testable import iTerm2SharedARC

// A window that records the sheets begun on it instead of showing them, so
// that a test can end a sheet by calling its completion handler.
private final class KnobActionSheetRecordingWindow: NSWindow {
    var recordedSheets: [NSWindow] = []
    var recordedHandlers: [((NSApplication.ModalResponse) -> Void)?] = []

    override func beginSheet(_ sheetWindow: NSWindow,
                             completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        recordedSheets.append(sheetWindow)
        recordedHandlers.append(handler)
    }
}

final class iTermStatusBarKnobActionViewControllerTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var observers: [NSObjectProtocol] = []

    override func tearDown() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        windows = []
        super.tearDown()
    }

    // A saved action of version 2 whose every field differs from the zero
    // value a missing field would give.
    private let savedAction: NSDictionary = [
        "title": "Greet",
        "action": NSNumber(value: KEY_ACTION.ACTION_TEXT.rawValue),
        "parameter": "echo hi",
        "version": NSNumber(value: 2),
        "escaping": NSNumber(value: iTermSendTextEscaping.vim.rawValue),
        "applyMode": NSNumber(value: iTermActionApplyMode.allInTab.rawValue)
    ]

    private func makeController(_ profileType: ProfileType = .terminal) -> iTermStatusBarKnobActionViewController {
        return iTermStatusBarKnobActionViewController(profileType: profileType)
    }

    private func knob(_ controller: iTermStatusBarKnobActionViewController) -> iTermStatusBarKnobViewController {
        return controller
    }

    private func button(_ controller: iTermStatusBarKnobActionViewController) throws -> NSButton {
        return try XCTUnwrap(controller.view.subviews.first as? NSButton)
    }

    // Puts the controller's view in a window that records sheets.
    private func install(_ controller: iTermStatusBarKnobActionViewController) -> KnobActionSheetRecordingWindow {
        let window = KnobActionSheetRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
                                                    styleMask: [.titled],
                                                    backing: .buffered,
                                                    defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(controller.view)
        windows.append(window)
        return window
    }

    // Presses the button the way AppKit does, by sending its action to its
    // target.
    private func press(_ controller: iTermStatusBarKnobActionViewController) throws {
        let button = try button(controller)
        let action = try XCTUnwrap(button.action)
        let application = try XCTUnwrap(NSApp)
        XCTAssertTrue(application.sendAction(action, to: button.target, from: button))
    }

    private func editController(_ window: KnobActionSheetRecordingWindow,
                                _ index: Int = 0) throws -> iTermEditKeyActionWindowController {
        let sheet = try XCTUnwrap(window.recordedSheets.dropFirst(index).first, "no sheet was begun")
        return try XCTUnwrap(sheet.windowController as? iTermEditKeyActionWindowController)
    }

    // Counts the times a window is closed.
    private func closeCounter(_ window: NSWindow) -> () -> Int {
        var count = 0
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                object: window,
                                                                queue: nil) { _ in
            count += 1
        })
        return { count }
    }

    // MARK: - Initialization and the view

    func testInitStoresProfileTypeAndDoesNotLoadTheView() {
        let controller = makeController(.browser)
        XCTAssertEqual(controller.profileType, .browser)
        XCTAssertFalse(controller.isViewLoaded)
        XCTAssertNil(knob(controller).value())
    }

    func testViewIsAPlainViewHoldingOnlyTheButton() throws {
        let controller = makeController()
        XCTAssertTrue(type(of: controller.view) == NSView.self)
        XCTAssertEqual(controller.view.subviews.count, 1)
        XCTAssertTrue(controller.view.subviews.first is NSButton)
    }

    func testViewDidLoadConfiguresTheButton() throws {
        let controller = makeController()
        let button = try button(controller)
        let expectedTitle = Bundle.main.localizedString(forKey: "StatusBarKnobAction.ConfigureAction",
                                                        value: "Configure Action…",
                                                        table: nil)
        XCTAssertEqual(button.title, expectedTitle)
        XCTAssertTrue(button.target === controller)
        XCTAssertEqual(button.action, NSSelectorFromString("buttonPressed:"))
        XCTAssertEqual(button.bezelStyle, .texturedRounded)

        let reference = NSButton()
        reference.setButtonType(.momentaryPushIn)
        let cell = try XCTUnwrap(button.cell as? NSButtonCell)
        let referenceCell = try XCTUnwrap(reference.cell as? NSButtonCell)
        XCTAssertEqual(cell.highlightsBy, referenceCell.highlightsBy)
        XCTAssertEqual(cell.showsStateBy, referenceCell.showsStateBy)
    }

    func testViewIsTheSizeOfTheFittedButton() throws {
        let controller = makeController()
        let button = try button(controller)
        XCTAssertGreaterThan(button.bounds.width, 0)
        XCTAssertEqual(controller.view.frame.size, button.bounds.size)
        XCTAssertEqual(controller.view.frame.origin, .zero)
    }

    // MARK: - sizeToFit and controlOffset

    func testSizeToFitRefitsTheButtonAndKeepsTheOrigin() throws {
        let controller = makeController()
        let button = try button(controller)
        controller.view.setFrameOrigin(NSPoint(x: 7, y: 9))
        let shortWidth = button.bounds.width
        button.title = "A much longer title than the button had before"
        knob(controller).sizeToFit()
        XCTAssertGreaterThan(button.bounds.width, shortWidth)
        XCTAssertEqual(controller.view.frame.size, button.bounds.size)
        XCTAssertEqual(controller.view.frame.origin, NSPoint(x: 7, y: 9))
    }

    func testSizeToFitBeforeTheViewLoadsLoadsItAndSizesIt() throws {
        let controller = makeController()
        knob(controller).sizeToFit()
        XCTAssertTrue(controller.isViewLoaded)
        let button = try button(controller)
        XCTAssertEqual(controller.view.frame.size, button.bounds.size)
    }

    func testControlOffsetIsTheButtonWidthLess32() throws {
        let controller = makeController()
        let button = try button(controller)
        XCTAssertEqual(knob(controller).controlOffset(), button.bounds.size.width - 32)
    }

    func testControlOffsetBeforeTheViewLoadsIsMinus32AndDoesNotLoadIt() {
        let controller = makeController()
        XCTAssertEqual(knob(controller).controlOffset(), -32)
        XCTAssertFalse(controller.isViewLoaded)
    }

    // MARK: - The value

    func testValueReturnsTheObjectThatWasSet() {
        let controller = makeController()
        knob(controller).setValue(savedAction)
        XCTAssertTrue((knob(controller).value() as AnyObject?) === savedAction)
        knob(controller).setValue(nil)
        XCTAssertNil(knob(controller).value())
    }

    // The value is kept as it is given, even when it is not a dictionary, so
    // that the setup controller saves it back unchanged.
    func testValueKeepsAnObjectThatIsNotADictionary() {
        let controller = makeController()
        let text: NSString = "not an action"
        knob(controller).setValue(text)
        XCTAssertTrue((knob(controller).value() as AnyObject?) === text)
    }

    // MARK: - setDescription:placeholder:

    func testSetDescriptionChangesNothing() throws {
        let controller = makeController()
        let button = try button(controller)
        let title = button.title
        let frame = controller.view.frame
        knob(controller).setDescription("Action", placeholder: "placeholder")
        XCTAssertEqual(button.title, title)
        XCTAssertEqual(controller.view.frame, frame)
        XCTAssertEqual(controller.view.subviews.count, 1)
        XCTAssertNil(knob(controller).value())
    }

    // The setup knobs controller passes the knob's placeholder, which is nil
    // for an action knob, and its label, which may be nil.
    func testSetDescriptionAcceptsNilArguments() {
        let controller = makeController()
        _ = controller.perform(NSSelectorFromString("setDescription:placeholder:"), with: nil, with: nil)
        XCTAssertFalse(controller.isViewLoaded)
    }

    // MARK: - Pressing the button

    func testPressingTheButtonOpensTheEditorForTheSavedAction() throws {
        let controller = makeController(.browser)
        let window = install(controller)
        knob(controller).setValue(savedAction)
        try press(controller)

        XCTAssertEqual(window.recordedSheets.count, 1)
        let editor = try editController(window)
        XCTAssertEqual(editor.profileType, controller.profileType)
        XCTAssertEqual(editor.mode, .unbound)
        XCTAssertEqual(editor.suggestContext, .session)
        XCTAssertTrue(editor.titleIsInterpolated)
        XCTAssertEqual(editor.escaping, .vim)
        XCTAssertEqual(editor.label, "Greet")
        XCTAssertFalse(editor.isNewMapping)
        XCTAssertEqual(editor.action, KEY_ACTION.ACTION_TEXT.rawValue)
        XCTAssertEqual(editor.parameterValue, "echo hi")
        XCTAssertEqual(editor.applyMode, .allInTab)
        XCTAssertTrue((knob(controller).value() as AnyObject?) === savedAction)
    }

    // With no value the action is made from an empty dictionary: version 0,
    // whose escaping is the compatibility mode, with an empty title and
    // parameter.
    func testPressingTheButtonWithNoValueEditsAnEmptyAction() throws {
        let controller = makeController()
        let window = install(controller)
        try press(controller)

        let editor = try editController(window)
        XCTAssertEqual(editor.escaping, .compatibility)
        XCTAssertEqual(editor.label, "")
        XCTAssertFalse(editor.isNewMapping)
        XCTAssertEqual(editor.action, KEY_ACTION.ACTION_NEXT_SESSION.rawValue)
        XCTAssertEqual(editor.parameterValue, "")
        XCTAssertEqual(editor.applyMode, .currentSession)
        XCTAssertNil(knob(controller).value())
    }

    // A saved action whose title is not a string makes no action, so the
    // editor opens as for a new mapping with every field zero.
    func testPressingTheButtonWithAMalformedValueEditsANewMapping() throws {
        let controller = makeController()
        let window = install(controller)
        let malformed: NSDictionary = ["title": NSNumber(value: 3), "action": NSNumber(value: KEY_ACTION.ACTION_TEXT.rawValue)]
        knob(controller).setValue(malformed)
        try press(controller)

        let editor = try editController(window)
        XCTAssertTrue(editor.isNewMapping)
        XCTAssertEqual(editor.escaping, iTermSendTextEscaping.none)
        XCTAssertNil(editor.label)
        XCTAssertEqual(editor.action, KEY_ACTION.ACTION_NEXT_SESSION.rawValue)
        XCTAssertNil(editor.parameterValue)
        XCTAssertEqual(editor.applyMode, .currentSession)
        XCTAssertTrue((knob(controller).value() as AnyObject?) === malformed)
    }

    func testPressingTheButtonAgainClosesTheFirstEditor() throws {
        let controller = makeController()
        let window = install(controller)
        try press(controller)
        let firstSheet = try XCTUnwrap(window.recordedSheets.first)
        let closes = closeCounter(firstSheet)
        try press(controller)
        XCTAssertEqual(window.recordedSheets.count, 2)
        XCTAssertFalse(window.recordedSheets.last === firstSheet)
        XCTAssertEqual(closes(), 1)
    }

    // MARK: - Ending the sheet

    func testEndingTheSheetWithOKKeepsTheEditedActionAndClosesTheEditor() throws {
        let controller = makeController()
        let window = install(controller)
        knob(controller).setValue(savedAction)
        try press(controller)
        let editor = try editController(window)
        let sheet = try XCTUnwrap(window.recordedSheets.first)
        let closes = closeCounter(sheet)

        editor.label = "Edited"
        editor.setAction(.ACTION_TEXT, parameter: "echo edited", applyMode: .allSessions)
        editor.setValue(true, forKey: "ok")
        let expected = try XCTUnwrap(editor.unboundAction).dictionaryValue as NSDictionary
        let handler = try XCTUnwrap(window.recordedHandlers.first ?? nil)
        handler(.OK)

        let value = try XCTUnwrap(knob(controller).value() as? NSDictionary)
        XCTAssertEqual(value, expected)
        XCTAssertEqual(value["title"] as? String, "Edited")
        XCTAssertEqual(value["parameter"] as? String, "echo edited")
        XCTAssertEqual(closes(), 1)
    }

    func testEndingTheSheetWithoutOKKeepsTheValueAndClosesTheEditor() throws {
        let controller = makeController()
        let window = install(controller)
        knob(controller).setValue(savedAction)
        try press(controller)
        let editor = try editController(window)
        let sheet = try XCTUnwrap(window.recordedSheets.first)
        let closes = closeCounter(sheet)

        editor.label = "Edited"
        XCTAssertFalse(editor.ok)
        let handler = try XCTUnwrap(window.recordedHandlers.first ?? nil)
        handler(.cancel)

        XCTAssertTrue((knob(controller).value() as AnyObject?) === savedAction)
        XCTAssertEqual(closes(), 1)
    }

    // The value after OK comes from the editor's own fields; the return code
    // the sheet ends with is not read.
    func testEndingTheSheetReadsOKFromTheEditorNotTheReturnCode() throws {
        let controller = makeController()
        let window = install(controller)
        try press(controller)
        let editor = try editController(window)
        editor.label = "Edited"
        editor.setValue(true, forKey: "ok")
        let handler = try XCTUnwrap(window.recordedHandlers.first ?? nil)
        handler(.cancel)

        let value = try XCTUnwrap(knob(controller).value() as? NSDictionary)
        XCTAssertEqual(value["title"] as? String, "Edited")
    }
}
