//
//  PopupWindowTests.swift
//  ModernTests
//
//  Characterization tests for PopupWindow, the borderless panel that holds
//  the autocomplete, command history, pasteboard history and recent
//  directories popups. Each of those popups' nibs names PopupWindow as its
//  window's custom class, so the class is reached here by its runtime name,
//  as nib loading reaches it, and its members by selector.
//
//  The panel ignores the style mask it is given and is always borderless,
//  moves to the active space, and is not opaque. It can become key and
//  main, sends key-down events to its window controller and nowhere else,
//  and answers NO when the hotkey window code asks whether it hides the
//  hotkey window. It keeps a strong reference to the window that owns it.
//  Once shut down it closes at once; otherwise closing is put off until the
//  run loop next runs, and the owning window is then made key and ordered
//  front. Nothing is put on screen: no window here is ever ordered in.
//

import XCTest
@testable import iTerm2SharedARC

// The popup's selector that returns a value, sent by name through AnyObject.
@objc private protocol PopupWindowSelectors {
    @objc func autoHidesHotKeyWindow() -> Bool
}

// A window that records -makeKeyAndOrderFront: instead of showing itself.
private final class OwningWindowRecorder: NSWindow {
    var makeKeyAndOrderFrontSenders = [AnyObject?]()

    override func makeKeyAndOrderFront(_ sender: Any?) {
        makeKeyAndOrderFrontSenders.append(sender as AnyObject?)
    }
}

// A window controller that records the key-down events it is sent.
private final class KeyDownRecordingWindowController: NSWindowController {
    var keyDownEvents = [NSEvent]()

    override func keyDown(with event: NSEvent) {
        keyDownEvents.append(event)
    }
}

// A responder that records the key-down events it is sent.
private final class KeyDownRecordingResponder: NSResponder {
    var keyDownEvents = [NSEvent]()

    override func keyDown(with event: NSEvent) {
        keyDownEvents.append(event)
    }
}

final class PopupWindowTests: XCTestCase {
    private let unitClassName = "PopupWindow"
    private var windows = [NSWindow]()
    private var controllers = [iTermPopupWindowController]()
    private var observers = [NSObjectProtocol]()

    override func tearDownWithError() throws {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        for window in windows {
            // A popup closed without being shut down has a close waiting
            // on the run loop; it must not run after the test.
            NSObject.cancelPreviousPerformRequests(withTarget: window)
        }
        windows.removeAll()
        for controller in controllers {
            controller.shutdown()
        }
        controllers.removeAll()
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private var windowClass: NSPanel.Type? {
        return NSClassFromString(unitClassName) as? NSPanel.Type
    }

    private func makePopup(styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable],
                           file: StaticString = #filePath,
                           line: UInt = #line) throws -> NSPanel {
        let cls = try XCTUnwrap(windowClass, file: file, line: line)
        let popup = cls.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                             styleMask: styleMask,
                             backing: .buffered,
                             defer: true)
        popup.isReleasedWhenClosed = false
        windows.append(popup)
        return popup
    }

    private func makeOwner() -> OwningWindowRecorder {
        let owner = OwningWindowRecorder(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                         styleMask: [.titled],
                                         backing: .buffered,
                                         defer: true)
        owner.isReleasedWhenClosed = false
        windows.append(owner)
        return owner
    }

    private func keyDownEvent(_ characters: String) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: [],
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: characters,
                                              charactersIgnoringModifiers: characters,
                                              isARepeat: false,
                                              keyCode: 0))
    }

    // Counts the will-close notifications the window posts from now on.
    private func countWillClose(_ window: NSWindow) -> () -> Int {
        var count = 0
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                object: window,
                                                                queue: nil) { _ in
            count += 1
        })
        return { count }
    }

    // Runs the main run loop until the condition holds. The deadline is far
    // beyond what a work item scheduled with no delay needs, so that a slow
    // machine does not fail the test.
    private func runRunLoop(until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 30)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private func owningWindow(of popup: NSWindow) -> NSWindow? {
        return popup.value(forKey: "owningWindow") as? NSWindow
    }

    // MARK: - Runtime name

    func testClassIsFoundByItsRuntimeNameAndIsAPanel() throws {
        let cls = try XCTUnwrap(windowClass)
        XCTAssertTrue(class_getSuperclass(cls) === NSPanel.self)
    }

    // MARK: - Nib loading

    // Each popup controller loads its nib, which makes its window a
    // PopupWindow through the panel's initializer and connects the window's
    // delegate and the controller's outlets.
    private func checkNibLoadedPopup(_ controller: iTermPopupWindowController,
                                     tableOutlet: String,
                                     file: StaticString = #filePath,
                                     line: UInt = #line) throws {
        controllers.append(controller)
        let window = try XCTUnwrap(controller.window, file: file, line: line)
        XCTAssertEqual(NSStringFromClass(type(of: window)), unitClassName, file: file, line: line)
        XCTAssertTrue(window.windowController === controller, file: file, line: line)
        XCTAssertTrue(window.delegate === controller, file: file, line: line)
        XCTAssertEqual(window.styleMask, .borderless, file: file, line: line)
        XCTAssertEqual(window.collectionBehavior, .moveToActiveSpace, file: file, line: line)
        XCTAssertFalse(window.isOpaque, file: file, line: line)
        XCTAssertTrue(window.canBecomeKey, file: file, line: line)
        let table = try XCTUnwrap(controller.value(forKey: tableOutlet) as? NSTableView,
                                  file: file, line: line)
        XCTAssertTrue(table.window === window, file: file, line: line)
        XCTAssertTrue(table.delegate === controller, file: file, line: line)
        XCTAssertTrue(table.dataSource === controller, file: file, line: line)
    }

    // Makes a controller whose class is not visible to Swift by sending its
    // class -init through the runtime.
    private func controller(named name: String) throws -> iTermPopupWindowController {
        let cls = try XCTUnwrap(NSClassFromString(name) as? NSObject.Type)
        return try XCTUnwrap(cls.init() as? iTermPopupWindowController)
    }

    func testAutocompleteNibMakesAPopupWindow() throws {
        try checkNibLoadedPopup(try controller(named: "AutocompleteView"), tableOutlet: "table_")
    }

    func testPasteboardHistoryNibMakesAPopupWindow() throws {
        try checkNibLoadedPopup(try controller(named: "PasteboardHistoryWindowController"),
                                tableOutlet: "table_")
    }

    func testDirectoriesPopupNibMakesAPopupWindow() throws {
        try checkNibLoadedPopup(DirectoriesPopupWindowController(), tableOutlet: "_tableView")
    }

    func testCommandHistoryPopupNibMakesAPopupWindow() throws {
        try checkNibLoadedPopup(CommandHistoryPopupWindowController(forAutoComplete: false),
                                tableOutlet: "_tableView")
    }

    // MARK: - Initializer

    func testInitializerIgnoresTheStyleMaskAndMakesATransparentBorderlessPanel() throws {
        let popup = try makePopup(styleMask: [.titled, .closable, .resizable, .miniaturizable])
        XCTAssertEqual(popup.styleMask, .borderless)
        XCTAssertEqual(popup.collectionBehavior, .moveToActiveSpace)
        XCTAssertFalse(popup.isOpaque)
        XCTAssertEqual(popup.backingType, .buffered)
    }

    // MARK: - Key and main

    func testCanBecomeKey() throws {
        XCTAssertTrue(try makePopup().canBecomeKey)
    }

    func testCanBecomeMain() throws {
        XCTAssertTrue(try makePopup().canBecomeMain)
    }

    // MARK: - keyDown

    func testKeyDownGoesToTheWindowController() throws {
        let popup = try makePopup()
        let controller = KeyDownRecordingWindowController(window: popup)
        XCTAssertTrue(popup.windowController === controller)
        let event = try keyDownEvent("a")
        popup.keyDown(with: event)
        XCTAssertEqual(controller.keyDownEvents.count, 1)
        XCTAssertTrue(controller.keyDownEvents.first === event)
    }

    func testKeyDownWithNoWindowControllerGoesNowhere() throws {
        let popup = try makePopup()
        XCTAssertNil(popup.windowController)
        let responder = KeyDownRecordingResponder()
        popup.nextResponder = responder
        popup.keyDown(with: try keyDownEvent("a"))
        XCTAssertEqual(responder.keyDownEvents.count, 0)
        popup.nextResponder = nil
    }

    // MARK: - autoHidesHotKeyWindow

    func testDoesNotAutoHideTheHotKeyWindow() throws {
        let popup = try makePopup()
        // The hotkey window code asks by selector whether the key window
        // responds before it asks for the answer.
        XCTAssertTrue(popup.responds(to: NSSelectorFromString("autoHidesHotKeyWindow")))
        XCTAssertEqual((popup as AnyObject).autoHidesHotKeyWindow?(), false)
    }

    // MARK: - owningWindow

    func testOwningWindowStartsNilAndKeepsTheWindowItIsGiven() throws {
        let popup = try makePopup()
        XCTAssertNil(owningWindow(of: popup))
        let owner = makeOwner()
        popup.setValue(owner, forKey: "owningWindow")
        XCTAssertTrue(owningWindow(of: popup) === owner)
        popup.setValue(nil, forKey: "owningWindow")
        XCTAssertNil(owningWindow(of: popup))
    }

    // The popup holds its owning window strongly until the owning window is
    // replaced or the popup is freed.
    func testOwningWindowIsRetainedUntilReplacedOrUntilThePopupIsFreed() throws {
        let popup = try makePopup()
        weak var weakFirst: NSWindow?
        autoreleasepool {
            let first = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                 styleMask: [.titled], backing: .buffered, defer: true)
            first.isReleasedWhenClosed = false
            weakFirst = first
            popup.setValue(first, forKey: "owningWindow")
        }
        XCTAssertNotNil(weakFirst)

        weak var weakSecond: NSWindow?
        autoreleasepool {
            let second = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                  styleMask: [.titled], backing: .buffered, defer: true)
            second.isReleasedWhenClosed = false
            weakSecond = second
            popup.setValue(second, forKey: "owningWindow")
        }
        XCTAssertNil(weakFirst)
        XCTAssertNotNil(weakSecond)

        weak var weakPopup: NSWindow?
        autoreleasepool {
            let cls = windowClass
            let other = cls?.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                  styleMask: [], backing: .buffered, defer: true)
            other?.isReleasedWhenClosed = false
            weakPopup = other
            other?.setValue(weakSecond, forKey: "owningWindow")
            popup.setValue(nil, forKey: "owningWindow")
        }
        XCTAssertNil(weakPopup)
        XCTAssertNil(weakSecond)
    }

    // MARK: - close

    func testCloseWithoutShutdownWaitsForTheRunLoopThenMakesTheOwnerKey() throws {
        let popup = try makePopup()
        let owner = makeOwner()
        popup.setValue(owner, forKey: "owningWindow")
        let willCloseCount = countWillClose(popup)

        popup.close()
        XCTAssertEqual(willCloseCount(), 0)
        XCTAssertTrue(owner.makeKeyAndOrderFrontSenders.isEmpty)

        runRunLoop { willCloseCount() > 0 && !owner.makeKeyAndOrderFrontSenders.isEmpty }
        XCTAssertEqual(willCloseCount(), 1)
        XCTAssertEqual(owner.makeKeyAndOrderFrontSenders.count, 1)
        XCTAssertTrue(owner.makeKeyAndOrderFrontSenders.first ?? nil === popup)
    }

    func testCloseAfterShutdownClosesAtOnceAndLeavesTheOwnerAlone() throws {
        let popup = try makePopup()
        let owner = makeOwner()
        popup.setValue(owner, forKey: "owningWindow")
        let willCloseCount = countWillClose(popup)

        popup.perform(NSSelectorFromString("shutdown"))
        XCTAssertEqual(willCloseCount(), 0)
        popup.close()
        XCTAssertEqual(willCloseCount(), 1)
        XCTAssertTrue(owner.makeKeyAndOrderFrontSenders.isEmpty)
    }

    func testCloseWithoutAdjustingWindowOrderClosesAtOnceAndLeavesTheOwnerAlone() throws {
        let popup = try makePopup()
        let owner = makeOwner()
        popup.setValue(owner, forKey: "owningWindow")
        let willCloseCount = countWillClose(popup)

        popup.perform(NSSelectorFromString("closeWithoutAdjustingWindowOrder"))
        XCTAssertEqual(willCloseCount(), 1)
        XCTAssertTrue(owner.makeKeyAndOrderFrontSenders.isEmpty)
    }
}
