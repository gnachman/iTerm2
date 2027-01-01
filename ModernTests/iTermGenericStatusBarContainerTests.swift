//
//  iTermGenericStatusBarContainerTests.swift
//  ModernTests
//
//  iTermGenericStatusBarContainer is the view that holds a status bar that is not in a session's
//  title bar: the one at the bottom of a session and the window's shared status bar. It lays the
//  status bar view controller's view out along its bottom edge at the status bar's height, fills
//  itself with its delegate's background color, puts a titlebar-material backing view behind the
//  status bar (hidden for the Minimal tab style), redraws when its window or the app becomes or
//  stops being key or active, and reports the pane its delegate names to focus follows mouse.
//  These tests drive it the way SessionView and iTermRootTerminalView do, through its
//  Objective-C interface and the AppKit methods that call it.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
private final class FakePane: NSObject, PaneFocusFollowsMousePane {
    var focusFollowsMouseMainResponder: NSView? { nil }
}

// Answers the container's questions and counts how often it is asked for the pane.
private final class FakeContainerDelegate: NSObject, iTermGenericStatusBarContainerProtocol {
    var color: NSColor
    var pane: PaneFocusFollowsMousePane?
    var paneRequests = 0

    init(color: NSColor) {
        self.color = color
    }

    @objc func genericStatusBarContainerBackgroundColor() -> NSColor {
        return color
    }

    @objc func genericStatusBarContainerFocusFollowsMousePane() -> PaneFocusFollowsMousePane? {
        paneRequests += 1
        return pane
    }
}

// Counts the requests for display. A layer-backed view keeps reporting that it needs display
// after needsDisplay is set to false, so the tests count the calls of the setter instead.
private final class DisplayCountingContainer: iTermGenericStatusBarContainer {
    var displayRequests = 0

    override var needsDisplay: Bool {
        willSet {
            if newValue {
                displayRequests += 1
            }
        }
    }
}

@MainActor
final class iTermGenericStatusBarContainerTests: XCTestCase {
    private var savedTabStyle: Int32 = 0
    private var windows = [NSWindow]()

    override func setUp() {
        super.setUp()
        savedTabStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
    }

    override func tearDown() {
        for window in windows {
            window.contentView?.subviews.forEach { $0.removeFromSuperview() }
            window.close()
        }
        windows.removeAll()
        iTermPreferences.setInt(savedTabStyle, forKey: kPreferenceKeyTabStyle)
        super.tearDown()
    }

    private func makeContainer(width: CGFloat = 300) -> iTermGenericStatusBarContainer {
        return iTermGenericStatusBarContainer(frame: NSRect(x: 0, y: 0, width: width, height: 40))
    }

    private func makeStatusBarViewController() -> iTermStatusBarViewController {
        let layout = iTermStatusBarLayout(components: [],
                                          advancedConfiguration: iTermStatusBarAdvancedConfiguration())
        return iTermStatusBarViewController(layout: layout, scope: iTermVariableScope())
    }

    // A window that is never shown. A view in a window remembers that it needs display, which a
    // view outside one does not.
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100),
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        return window
    }

    private func attach(_ container: NSView, to window: NSWindow) {
        guard let contentView = window.contentView else {
            it_fatalError("The window has no content view")
        }
        contentView.addSubview(container)
    }

    // The backing view is the only NSVisualEffectView the container makes.
    private func backing(of container: NSView) -> NSVisualEffectView? {
        return container.subviews.compactMap { $0 as? NSVisualEffectView }.first
    }

    private func statusBarRect(width: CGFloat) -> NSRect {
        return NSRect(x: 0, y: 0, width: width, height: iTermGetStatusBarHeight())
    }

    // MARK: - initWithFrame: and the focus follows mouse tracking area

    func testInitMakesALayerThatDoesNotClipAndAddsATrackingArea() {
        let container = makeContainer()

        XCTAssertTrue(container.wantsLayer)
        XCTAssertEqual(container.layer?.masksToBounds, false)
        XCTAssertEqual(container.trackingAreas.count, 1)
        let area = container.trackingAreas.first
        XCTAssertTrue(area?.owner === container)
        XCTAssertEqual(area?.rect, NSRect.zero)
        XCTAssertNil(area?.userInfo)
        XCTAssertEqual(area?.options, [.mouseEnteredAndExited,
                                       .mouseMoved,
                                       .activeAlways,
                                       .enabledDuringMouseDrag,
                                       .inVisibleRect])
    }

    // MARK: - statusBarViewController

    func testSettingTheStatusBarViewControllerAddsItsViewAlongTheBottom() {
        let container = makeContainer(width: 250)
        let statusBar = makeStatusBarViewController()

        container.statusBarViewController = statusBar

        XCTAssertTrue(container.statusBarViewController === statusBar)
        XCTAssertTrue(statusBar.view.superview === container)
        XCTAssertEqual(statusBar.view.frame, statusBarRect(width: 250))
    }

    func testReplacingTheStatusBarViewControllerRemovesTheOldView() {
        let container = makeContainer()
        let first = makeStatusBarViewController()
        let second = makeStatusBarViewController()

        container.statusBarViewController = first
        XCTAssertTrue(first.view.superview === container)
        container.statusBarViewController = second

        XCTAssertNil(first.view.superview)
        XCTAssertTrue(second.view.superview === container)
        XCTAssertTrue(container.statusBarViewController === second)
    }

    func testClearingTheStatusBarViewControllerRemovesItsView() {
        let container = makeContainer()
        let statusBar = makeStatusBarViewController()

        container.statusBarViewController = statusBar
        XCTAssertTrue(statusBar.view.superview === container)
        container.statusBarViewController = nil

        XCTAssertNil(statusBar.view.superview)
        XCTAssertNil(container.statusBarViewController)
        XCTAssertTrue(container.subviews.isEmpty)
    }

    // The old view is removed only while it is still inside the container. One that was moved to
    // another view (as SessionView moves the status bar between its title bar and the container)
    // stays where it is.
    func testReplacingTheStatusBarViewControllerLeavesAViewThatMovedElsewhere() {
        let container = makeContainer()
        let elsewhere = NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        let first = makeStatusBarViewController()

        container.statusBarViewController = first
        XCTAssertTrue(first.view.superview === container)
        elsewhere.addSubview(first.view)
        container.statusBarViewController = makeStatusBarViewController()

        XCTAssertTrue(first.view.superview === elsewhere)
    }

    // MARK: - setFrameSize: and resizeSubviewsWithOldSize:

    // With autoresizesSubviews on, NSView's setFrameSize: also calls resizeSubviewsWithOldSize:,
    // which lays out too. Turning it off shows that setFrameSize: lays out by itself.
    func testSetFrameSizeLaysOutTheStatusBar() {
        let container = makeContainer(width: 300)
        container.autoresizesSubviews = false
        let statusBar = makeStatusBarViewController()
        container.statusBarViewController = statusBar

        container.setFrameSize(NSSize(width: 123, height: 60))

        XCTAssertEqual(statusBar.view.frame, statusBarRect(width: 123))
    }

    func testResizeSubviewsLaysOutTheStatusBar() {
        let container = makeContainer(width: 300)
        container.autoresizesSubviews = false
        let statusBar = makeStatusBarViewController()
        container.statusBarViewController = statusBar
        statusBar.view.frame = NSRect(x: 7, y: 8, width: 9, height: 10)

        container.resizeSubviews(withOldSize: NSSize(width: 100, height: 40))

        XCTAssertEqual(statusBar.view.frame, statusBarRect(width: 300))
    }

    // MARK: - drawRect:

    // Draws the container into a 20x20 bitmap painted opaque red first. The container is 10x10 at
    // the bitmap's bottom left.
    private func drawIntoRedBitmap(_ container: NSView, dirtyRect: NSRect) -> NSBitmapImageRep {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: 20,
                                         pixelsHigh: 20,
                                         bitsPerSample: 8,
                                         samplesPerPixel: 4,
                                         hasAlpha: true,
                                         isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0,
                                         bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else {
            it_fatalError("Could not make a bitmap context")
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1).set()
        NSRect(x: 0, y: 0, width: 20, height: 20).fill(using: .copy)
        container.draw(dirtyRect)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // The delegate's color replaces the pixels instead of being blended over them, so a
    // translucent color stays translucent.
    func testDrawReplacesThePixelsWithTheDelegatesColor() {
        let container = iTermGenericStatusBarContainer(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        let delegate = FakeContainerDelegate(color: NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 0.5))
        container.delegate = delegate

        let rep = drawIntoRedBitmap(container, dirtyRect: NSRect(x: 0, y: 0, width: 10, height: 10))

        // Row 17 from the top is inside the container.
        guard let inside = rep.colorAt(x: 2, y: 17) else {
            it_fatalError("No pixel")
        }
        // Blending over the red would have given an opaque pixel with some red in it.
        XCTAssertEqual(inside.alphaComponent, 0.5, accuracy: 0.01)
        XCTAssertEqual(inside.redComponent, 0, accuracy: 0.01)
    }

    // A dirty rectangle larger than the container is clipped to its bounds before filling.
    func testDrawFillsOnlyInsideTheBounds() {
        let container = iTermGenericStatusBarContainer(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        let delegate = FakeContainerDelegate(color: NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1))
        container.delegate = delegate

        let rep = drawIntoRedBitmap(container, dirtyRect: NSRect(x: 0, y: 0, width: 20, height: 20))

        guard let inside = rep.colorAt(x: 2, y: 17), let outside = rep.colorAt(x: 15, y: 2) else {
            it_fatalError("No pixel")
        }
        XCTAssertEqual(inside.blueComponent, 1, accuracy: 0.01)
        XCTAssertEqual(inside.redComponent, 0, accuracy: 0.01)
        XCTAssertEqual(outside.redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(outside.blueComponent, 0, accuracy: 0.01)
        XCTAssertEqual(outside.alphaComponent, 1, accuracy: 0.01)
    }

    // MARK: - wantsDefaultClipping

    func testDoesNotWantDefaultClipping() {
        XCTAssertFalse(makeContainer().wantsDefaultClipping)
    }

    // MARK: - viewDidMoveToWindow and the backing view

    func testMovingToAWindowInsertsTheBackingBehindEverything() {
        iTermPreferences.setInt(iTermPreferencesTabStyle.TAB_STYLE_LIGHT.rawValue,
                                forKey: kPreferenceKeyTabStyle)
        let container = makeContainer(width: 200)
        let statusBar = makeStatusBarViewController()
        container.statusBarViewController = statusBar
        XCTAssertNil(backing(of: container))

        attach(container, to: makeWindow())

        guard let backing = backing(of: container) else {
            XCTFail("No backing view")
            return
        }
        XCTAssertTrue(container.subviews.first === backing)
        XCTAssertEqual(NSStringFromClass(type(of: backing)), "iTermStatusBarBacking")
        XCTAssertTrue(backing.wantsLayer)
        XCTAssertEqual(backing.layer?.masksToBounds, false)
        XCTAssertFalse(backing.autoresizesSubviews)
        XCTAssertEqual(backing.blendingMode, .withinWindow)
        XCTAssertEqual(backing.material, .titlebar)
        XCTAssertEqual(backing.state, .active)
        // The backing gets its frame at the next layout, not when it is made.
        XCTAssertEqual(backing.frame, NSRect.zero)
        XCTAssertTrue(statusBar.view.superview === container)
    }

    func testTheBackingIsLaidOutWithTheStatusBar() {
        let container = makeContainer(width: 200)
        container.autoresizesSubviews = false
        attach(container, to: makeWindow())
        guard let backing = backing(of: container) else {
            XCTFail("No backing view")
            return
        }

        container.setFrameSize(NSSize(width: 150, height: 40))

        XCTAssertEqual(backing.frame, statusBarRect(width: 150))
    }

    func testTheBackingIsMadeOnlyOnce() {
        let container = makeContainer()
        let window = makeWindow()
        attach(container, to: window)
        let first = backing(of: container)
        XCTAssertNotNil(first)

        container.removeFromSuperview()
        attach(container, to: window)

        XCTAssertEqual(container.subviews.filter { $0 is NSVisualEffectView }.count, 1)
        XCTAssertTrue(backing(of: container) === first)
    }

    // Each tab style's effect on the backing view, read when the container first moves to a
    // window.
    func testTheBackingIsHiddenOnlyForTheMinimalTabStyle() {
        let styles: [(iTermPreferencesTabStyle, Bool)] = [
            (.TAB_STYLE_LIGHT, false),
            (.TAB_STYLE_DARK, false),
            (.TAB_STYLE_LIGHT_HIGH_CONTRAST, false),
            (.TAB_STYLE_DARK_HIGH_CONTRAST, false),
            (.TAB_STYLE_AUTOMATIC, false),
            (.TAB_STYLE_MINIMAL, true),
            (.TAB_STYLE_COMPACT, false),
        ]
        for (style, hidden) in styles {
            iTermPreferences.setInt(style.rawValue, forKey: kPreferenceKeyTabStyle)
            let container = makeContainer()
            attach(container, to: makeWindow())
            XCTAssertEqual(backing(of: container)?.isHidden, hidden, "tab style \(style.rawValue)")
        }
    }

    // A change to the tab style setting after the backing was made shows or hides it.
    func testChangingTheTabStyleShowsOrHidesTheBacking() {
        iTermPreferences.setInt(iTermPreferencesTabStyle.TAB_STYLE_DARK.rawValue,
                                forKey: kPreferenceKeyTabStyle)
        let container = makeContainer()
        attach(container, to: makeWindow())
        XCTAssertEqual(backing(of: container)?.isHidden, false)

        iTermPreferences.setInt(iTermPreferencesTabStyle.TAB_STYLE_MINIMAL.rawValue,
                                forKey: kPreferenceKeyTabStyle)
        XCTAssertEqual(backing(of: container)?.isHidden, true)

        iTermPreferences.setInt(iTermPreferencesTabStyle.TAB_STYLE_COMPACT.rawValue,
                                forKey: kPreferenceKeyTabStyle)
        XCTAssertEqual(backing(of: container)?.isHidden, false)
    }

    // A tab style value the enumeration does not name leaves the backing as it was.
    func testAnUnknownTabStyleLeavesTheBackingAsItWas() {
        iTermPreferences.setInt(iTermPreferencesTabStyle.TAB_STYLE_MINIMAL.rawValue,
                                forKey: kPreferenceKeyTabStyle)
        let container = makeContainer()
        attach(container, to: makeWindow())
        XCTAssertEqual(backing(of: container)?.isHidden, true)

        iTermPreferences.setInt(99, forKey: kPreferenceKeyTabStyle)

        XCTAssertEqual(backing(of: container)?.isHidden, true)
    }

    // MARK: - Redrawing on key and active changes (the redraw selector)

    private func makeDisplayCountingContainer() -> DisplayCountingContainer {
        return DisplayCountingContainer(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
    }

    private func assertRedraws(_ container: DisplayCountingContainer,
                               on name: Notification.Name,
                               object: Any?,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        container.displayRequests = 0
        NotificationCenter.default.post(name: name, object: object)
        XCTAssertGreaterThan(container.displayRequests, 0, "\(name.rawValue)", file: file, line: line)
    }

    func testRedrawsWhenItsWindowBecomesOrResignsKey() {
        let container = makeDisplayCountingContainer()
        let window = makeWindow()
        attach(container, to: window)

        assertRedraws(container, on: NSWindow.didBecomeKeyNotification, object: window)
        assertRedraws(container, on: NSWindow.didResignKeyNotification, object: window)
    }

    func testDoesNotRedrawWhenAnotherWindowBecomesKey() {
        let container = makeDisplayCountingContainer()
        attach(container, to: makeWindow())
        let otherWindow = makeWindow()

        container.displayRequests = 0
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: otherWindow)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: otherWindow)

        XCTAssertEqual(container.displayRequests, 0)
    }

    func testRedrawsWhenTheAppBecomesOrResignsActive() {
        let container = makeDisplayCountingContainer()
        attach(container, to: makeWindow())

        assertRedraws(container, on: NSApplication.didBecomeActiveNotification, object: nil)
        assertRedraws(container, on: NSApplication.didResignActiveNotification, object: nil)
    }

    // Moving to another window follows the new window's key changes and not the old one's.
    func testMovingToAnotherWindowFollowsTheNewWindow() {
        let container = makeDisplayCountingContainer()
        let oldWindow = makeWindow()
        let newWindow = makeWindow()
        attach(container, to: oldWindow)
        container.removeFromSuperview()
        attach(container, to: newWindow)

        assertRedraws(container, on: NSWindow.didBecomeKeyNotification, object: newWindow)
        container.displayRequests = 0
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: oldWindow)
        XCTAssertEqual(container.displayRequests, 0)
    }

    // MARK: - Focus follows mouse

    func testTheOwningPaneIsTheDelegatesPane() {
        let container = makeContainer()
        let delegate = FakeContainerDelegate(color: .black)
        let pane = FakePane()
        delegate.pane = pane
        container.delegate = delegate

        XCTAssertTrue(container.it_focusFollowsMouseOwningPane === pane)
        XCTAssertEqual(delegate.paneRequests, 1)
    }

    // A pointer moving over the status bar asks which pane owns it, to decide whether focus
    // follows mouse wants the movement.
    func testMouseMovedAsksForTheOwningPane() {
        let container = makeContainer()
        let delegate = FakeContainerDelegate(color: .black)
        delegate.pane = FakePane()
        container.delegate = delegate
        guard let event = NSEvent.mouseEvent(with: .mouseMoved,
                                             location: NSPoint(x: 5, y: 5),
                                             modifierFlags: [],
                                             timestamp: 0,
                                             windowNumber: 0,
                                             context: nil,
                                             eventNumber: 0,
                                             clickCount: 0,
                                             pressure: 0) else {
            it_fatalError("Could not make a mouse event")
        }

        container.mouseMoved(with: event)

        XCTAssertEqual(delegate.paneRequests, 1)
    }

    // MARK: - Delegate

    func testTheDelegateIsWeak() {
        let container = makeContainer()
        autoreleasepool {
            let delegate = FakeContainerDelegate(color: .black)
            container.delegate = delegate
            XCTAssertTrue(container.delegate === delegate)
        }
        XCTAssertNil(container.delegate)
    }
}
