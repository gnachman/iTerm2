//
//  iTermStandardWindowButtonsViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermStandardWindowButtonsView, the view that
//  holds a compact window's close, minimize and zoom buttons. It redraws its
//  buttons when the app or a window gains or loses focus, passes its
//  window's edited state to the close button, lets clicks that miss every
//  button through, tracks the mouse entering and leaving it so the buttons
//  show their icons only while the mouse is over the group, and makes the
//  zoom button zoom with the option key held and toggle full screen without
//  it. The windows these tests make are never put on screen.
//

import XCTest
@testable import iTerm2SharedARC

// Declares the private AppKit selector that standard window buttons send to
// their superview to ask whether the mouse is over the group of buttons, so
// that a test can send it through Swift's dynamic lookup on AnyObject.
@objc private protocol StandardWindowButtonsGroupQuery {
    @objc(_mouseInGroup:) func standardWindowButtonsMouseInGroup(_ button: NSButton?) -> Bool
}

// A subview that records each request to redraw it. A view outside a window
// does not keep needsDisplay set, so the request itself is what is observed.
// AppKit makes requests of its own while a view is made and added to its
// superview, so tests forget those before acting.
private final class DisplayRecordingView: NSView {
    private(set) var needsDisplayRequests: [Bool] = []

    func forgetRequests() {
        needsDisplayRequests = []
    }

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

// A subview that answers the methods AppKit's own window buttons have on
// macOS 26 and later for following the mouse and the modifier keys, and
// records the order in which they are called.
private final class FakeThemeWidget: NSView {
    private(set) var calls: [String] = []

    @objc func mouseEnteredOrExited() {
        calls.append("mouseEnteredOrExited")
    }

    @objc func startMonitoringFlagsChanged() {
        calls.append("startMonitoringFlagsChanged")
    }

    @objc func stopMonitoringFlagsChanged() {
        calls.append("stopMonitoringFlagsChanged")
    }
}

// A button that answers -setDocumentEdited:, as AppKit's close button does,
// and records each value it is given.
private final class FakeCloseButton: NSButton {
    private(set) var documentEditedValues: [Bool] = []

    @objc(setDocumentEdited:) func setDocumentEdited(_ edited: Bool) {
        documentEditedValues.append(edited)
    }
}

// A window that records requests to zoom or toggle full screen, with their
// senders, instead of carrying them out.
private final class ZoomRecordingWindow: NSWindow {
    private(set) var requests: [(String, AnyObject?)] = []

    override func zoom(_ sender: Any?) {
        requests.append(("zoom", sender as AnyObject?))
    }

    override func toggleFullScreen(_ sender: Any?) {
        requests.append(("toggleFullScreen", sender as AnyObject?))
    }
}

// A view that records the mouse-entered and mouse-exited events that reach
// it. NSView passes these events on to its next responder, which for a
// subview is its superview, so a superclass call lands here.
private final class EnterExitRecordingView: NSView {
    private(set) var entered = 0
    private(set) var exited = 0

    override func mouseEntered(with event: NSEvent) {
        entered += 1
    }

    override func mouseExited(with event: NSEvent) {
        exited += 1
    }
}

final class iTermStandardWindowButtonsViewTests: XCTestCase {
    // MARK: - Helpers

    private func makeView(frame: NSRect = NSRect(x: 0, y: 0, width: 60, height: 20)) -> iTermStandardWindowButtonsView {
        return iTermStandardWindowButtonsView(frame: frame)
    }

    private let windowFrame = NSRect(x: 0, y: 0, width: 200, height: 100)
    private let windowStyle: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: windowFrame, styleMask: windowStyle, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private func makeZoomRecordingWindow() -> ZoomRecordingWindow {
        let window = ZoomRecordingWindow(contentRect: windowFrame, styleMask: windowStyle, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private func mouseInGroup(_ view: NSView) throws -> Bool {
        return try XCTUnwrap((view as AnyObject).standardWindowButtonsMouseInGroup?(nil))
    }

    private func enteredEvent() throws -> NSEvent {
        return try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered,
                                                    location: .zero,
                                                    modifierFlags: [],
                                                    timestamp: 0,
                                                    windowNumber: 0,
                                                    context: nil,
                                                    eventNumber: 0,
                                                    trackingNumber: 0,
                                                    userData: nil))
    }

    private func exitedEvent() throws -> NSEvent {
        return try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseExited,
                                                    location: .zero,
                                                    modifierFlags: [],
                                                    timestamp: 0,
                                                    windowNumber: 0,
                                                    context: nil,
                                                    eventNumber: 0,
                                                    trackingNumber: 0,
                                                    userData: nil))
    }

    // Makes a view with two subviews that record redraw requests.
    private func makeViewWithRecordingSubviews() -> (iTermStandardWindowButtonsView, [DisplayRecordingView]) {
        let view = makeView()
        let subviews = [DisplayRecordingView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)),
                        DisplayRecordingView(frame: NSRect(x: 20, y: 0, width: 10, height: 10))]
        for subview in subviews {
            view.addSubview(subview)
            subview.forgetRequests()
        }
        return (view, subviews)
    }

    private func assertEverySubviewWasAskedToRedraw(_ subviews: [DisplayRecordingView],
                                                    file: StaticString = #filePath,
                                                    line: UInt = #line) {
        for subview in subviews {
            XCTAssertEqual(subview.needsDisplayRequests, [true], file: file, line: line)
        }
    }

    // MARK: - Redrawing on focus changes

    func testAppBecomingActiveRedrawsEverySubview() {
        let (view, subviews) = makeViewWithRecordingSubviews()
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        assertEverySubviewWasAskedToRedraw(subviews)
        withExtendedLifetime(view) {}
    }

    func testAppResigningActiveRedrawsEverySubview() {
        let (view, subviews) = makeViewWithRecordingSubviews()
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        assertEverySubviewWasAskedToRedraw(subviews)
        withExtendedLifetime(view) {}
    }

    func testAnyWindowBecomingKeyRedrawsEverySubview() {
        let (view, subviews) = makeViewWithRecordingSubviews()
        let otherWindow = makeWindow()
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: otherWindow)
        assertEverySubviewWasAskedToRedraw(subviews)
        withExtendedLifetime(view) {}
    }

    func testAnyWindowResigningKeyRedrawsEverySubview() {
        let (view, subviews) = makeViewWithRecordingSubviews()
        let otherWindow = makeWindow()
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: otherWindow)
        assertEverySubviewWasAskedToRedraw(subviews)
        withExtendedLifetime(view) {}
    }

    // MARK: - The window's edited state

    func testEditedStateOfItsWindowGoesToTheFirstSubviewThatTakesIt() {
        let window = makeWindow()
        let view = makeView()
        window.contentView?.addSubview(view)
        let plain = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        let first = FakeCloseButton(frame: NSRect(x: 10, y: 0, width: 10, height: 10))
        let second = FakeCloseButton(frame: NSRect(x: 20, y: 0, width: 10, height: 10))
        view.addSubview(plain)
        view.addSubview(first)
        view.addSubview(second)

        window.isDocumentEdited = true
        NotificationCenter.default.post(name: NSNotification.Name(iTermWindowDocumentedEditedDidChange), object: window)
        window.isDocumentEdited = false
        NotificationCenter.default.post(name: NSNotification.Name(iTermWindowDocumentedEditedDidChange), object: window)

        XCTAssertEqual(first.documentEditedValues, [true, false])
        XCTAssertEqual(second.documentEditedValues, [])
    }

    func testEditedStateOfAnotherWindowIsIgnored() {
        let window = makeWindow()
        let otherWindow = makeWindow()
        let view = makeView()
        window.contentView?.addSubview(view)
        let closeButton = FakeCloseButton(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.addSubview(closeButton)

        otherWindow.isDocumentEdited = true
        NotificationCenter.default.post(name: NSNotification.Name(iTermWindowDocumentedEditedDidChange), object: otherWindow)

        XCTAssertEqual(closeButton.documentEditedValues, [])
    }

    // MARK: - Hit testing

    func testClickOnASubviewHitsTheSubview() {
        let view = makeView(frame: NSRect(x: 10, y: 20, width: 60, height: 20))
        let button = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.addSubview(button)
        // The point is in the superview's coordinates, where the view's
        // origin is (10, 20).
        XCTAssertTrue(view.hitTest(NSPoint(x: 15, y: 25)) === button)
    }

    func testClickBetweenSubviewsHitsNothing() {
        let view = makeView(frame: NSRect(x: 10, y: 20, width: 60, height: 20))
        view.addSubview(NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)))
        XCTAssertNil(view.hitTest(NSPoint(x: 50, y: 30)))
    }

    func testClickOnASubviewHitsNothingWhileTransparent() {
        let view = makeView(frame: NSRect(x: 10, y: 20, width: 60, height: 20))
        view.addSubview(NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)))
        view.alphaValue = 0
        XCTAssertNil(view.hitTest(NSPoint(x: 15, y: 25)))
    }

    // MARK: - Tracking area

    func testTrackingAreaIsReplacedToCoverTheBounds() throws {
        let view = makeView()
        view.updateTrackingAreas()
        view.setFrameSize(NSSize(width: 90, height: 30))
        view.updateTrackingAreas()

        XCTAssertEqual(view.trackingAreas.count, 1)
        let area = try XCTUnwrap(view.trackingAreas.first)
        XCTAssertEqual(area.rect, NSRect(x: 0, y: 0, width: 90, height: 30))
        XCTAssertEqual(area.options, [.mouseEnteredAndExited, .activeAlways])
        XCTAssertTrue(area.owner as AnyObject === view)
        XCTAssertNil(area.userInfo)
    }

    // MARK: - Mouse entering and leaving

    func testMouseIsNotInGroupInitially() throws {
        XCTAssertFalse(try mouseInGroup(makeView()))
    }

    func testMouseEnteredPutsTheMouseInTheGroupAndRedraws() throws {
        let (view, subviews) = makeViewWithRecordingSubviews()
        view.mouseEntered(with: try enteredEvent())
        XCTAssertTrue(try mouseInGroup(view))
        assertEverySubviewWasAskedToRedraw(subviews)
    }

    func testSecondMouseEnteredDoesNotRedrawAgain() throws {
        let (view, subviews) = makeViewWithRecordingSubviews()
        view.mouseEntered(with: try enteredEvent())
        view.mouseEntered(with: try enteredEvent())
        XCTAssertTrue(try mouseInGroup(view))
        assertEverySubviewWasAskedToRedraw(subviews)
    }

    func testMouseEnteredTellsThemeWidgetsAndStartsMonitoringModifiers() throws {
        let view = makeView()
        let widget = FakeThemeWidget(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.addSubview(widget)
        view.mouseEntered(with: try enteredEvent())
        if #available(macOS 26, *) {
            XCTAssertEqual(widget.calls, ["mouseEnteredOrExited", "startMonitoringFlagsChanged"])
        } else {
            XCTAssertEqual(widget.calls, [])
        }
    }

    func testMouseEnteredReachesTheSuperview() throws {
        let container = EnterExitRecordingView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let view = makeView()
        container.addSubview(view)
        view.mouseEntered(with: try enteredEvent())
        XCTAssertEqual(container.entered, 1)
        XCTAssertEqual(container.exited, 0)
    }

    func testMouseExitedTakesTheMouseOutOfTheGroupAndRedraws() throws {
        let (view, subviews) = makeViewWithRecordingSubviews()
        view.mouseEntered(with: try enteredEvent())
        view.mouseExited(with: try exitedEvent())
        XCTAssertFalse(try mouseInGroup(view))
        for subview in subviews {
            XCTAssertEqual(subview.needsDisplayRequests, [true, true])
        }
    }

    func testMouseExitedWithoutEnteringDoesNotRedraw() throws {
        let (view, subviews) = makeViewWithRecordingSubviews()
        view.mouseExited(with: try exitedEvent())
        XCTAssertFalse(try mouseInGroup(view))
        for subview in subviews {
            XCTAssertEqual(subview.needsDisplayRequests, [])
        }
    }

    func testMouseExitedTellsThemeWidgetsAndStopsMonitoringModifiers() throws {
        let view = makeView()
        let widget = FakeThemeWidget(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.addSubview(widget)
        view.mouseExited(with: try exitedEvent())
        if #available(macOS 26, *) {
            XCTAssertEqual(widget.calls, ["mouseEnteredOrExited", "stopMonitoringFlagsChanged"])
        } else {
            XCTAssertEqual(widget.calls, [])
        }
    }

    func testMouseExitedReachesTheSuperview() throws {
        let container = EnterExitRecordingView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let view = makeView()
        container.addSubview(view)
        view.mouseExited(with: try exitedEvent())
        XCTAssertEqual(container.entered, 0)
        XCTAssertEqual(container.exited, 1)
    }

    // MARK: - The option key

    func testOptionKeyChangeRedrawsWhileTheMouseIsInTheGroup() throws {
        let view = makeView()
        view.mouseEntered(with: try enteredEvent())
        let subview = DisplayRecordingView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.addSubview(subview)
        subview.forgetRequests()

        view.setOptionModifier(true)
        XCTAssertEqual(subview.needsDisplayRequests, [true])
        view.setOptionModifier(true)
        XCTAssertEqual(subview.needsDisplayRequests, [true])
        view.setOptionModifier(false)
        XCTAssertEqual(subview.needsDisplayRequests, [true, true])
    }

    func testOptionKeyChangeDoesNotRedrawWhileTheMouseIsOutside() {
        let (view, subviews) = makeViewWithRecordingSubviews()
        view.setOptionModifier(true)
        view.setOptionModifier(false)
        for subview in subviews {
            XCTAssertEqual(subview.needsDisplayRequests, [])
        }
    }

    // MARK: - The zoom button

    func testZoomButtonTogglesFullScreenWithoutTheOptionKey() {
        let window = makeZoomRecordingWindow()
        let view = makeView()
        window.contentView?.addSubview(view)
        view.zoomButtonEvent()
        XCTAssertEqual(window.requests.map { $0.0 }, ["toggleFullScreen"])
        XCTAssertTrue(window.requests.first?.1 === view)
    }

    func testZoomButtonZoomsWithTheOptionKey() {
        let window = makeZoomRecordingWindow()
        let view = makeView()
        window.contentView?.addSubview(view)
        view.setOptionModifier(true)
        view.zoomButtonEvent()
        XCTAssertEqual(window.requests.map { $0.0 }, ["zoom"])
        XCTAssertTrue(window.requests.first?.1 === view)
    }

    // iTermRootTerminalView makes the zoom button's target this view and its
    // action the selector zoomButtonEvent, so the button reaches the method
    // by name.
    func testZoomButtonActionSentBySelectorReachesTheView() {
        let window = makeZoomRecordingWindow()
        let view = makeView()
        window.contentView?.addSubview(view)
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        button.target = view
        button.action = NSSelectorFromString("zoomButtonEvent")
        XCTAssertTrue(button.sendAction(button.action, to: button.target))
        XCTAssertEqual(window.requests.map { $0.0 }, ["toggleFullScreen"])
    }

    func testZoomButtonFollowsTheLatestOptionKeyState() {
        let window = makeZoomRecordingWindow()
        let view = makeView()
        window.contentView?.addSubview(view)
        view.setOptionModifier(true)
        view.setOptionModifier(false)
        view.zoomButtonEvent()
        XCTAssertEqual(window.requests.map { $0.0 }, ["toggleFullScreen"])
    }
}
