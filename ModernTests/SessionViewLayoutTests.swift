//
//  SessionViewLayoutTests.swift
//  ModernTests
//
//  Laying out a SessionView turns the GPU renderer off until the next frame, so it must not happen
//  when nothing changes size. A program that changed the cursor color 10 times a second made
//  iTerm2 alternate between renderers because updating the tab's pane titles sets the toolbar's
//  items, which always caused a layout. Issue 13281.
//

import XCTest
@testable import iTerm2SharedARC

final class SessionViewLayoutTests: XCTestCase {
    private final class LayoutCountingSessionView: SessionView {
        var layoutCount = 0

        override func updateLayout() {
            layoutCount += 1
            super.updateLayout()
        }
    }

    private func makeSession() throws -> (PTYSession, LayoutCountingSessionView) {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let view = LayoutCountingSessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        session.view = view
        return (session, view)
    }

    private func item(_ identifier: String) -> SessionToolbarGenericView {
        return SessionToolbarSpacer(identifier: identifier, priority: 1, minWidth: 20, maxWidth: 20)
    }

    func testChangingTheCursorColorDoesNotLayOutTheSessionView() throws {
        let (session, view) = try makeSession()
        session.profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        let tab = try XCTUnwrap(PTYTab(session: session, parentWindow: nil))
        // Let the titles settle so the color is the only thing that changes.
        tab.updatePaneTitles()

        view.layoutCount = 0
        let before = session.profile?[KEY_CURSOR_COLOR] as? NSDictionary
        _ = session.screenSetColor(NSColor(srgbRed: 0.1, green: 0.9, blue: 0.3, alpha: 1),
                                   profileKey: KEY_CURSOR_COLOR)
        XCTAssertNotEqual(session.profile?[KEY_CURSOR_COLOR] as? NSDictionary, before, "The color didn't change")
        XCTAssertEqual(view.layoutCount, 0)
        withExtendedLifetime(tab) {}
    }

    // Changing a setting that isn't a color reloads the whole profile.
    func testReloadingTheProfileDoesNotLayOutTheSessionView() throws {
        let (session, view) = try makeSession()
        let profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        session.profile = profile
        let tab = try XCTUnwrap(PTYTab(session: session, parentWindow: nil))
        session.setPreferencesFromAddressBookEntry(profile)
        tab.updatePaneTitles()

        view.layoutCount = 0
        session.setPreferencesFromAddressBookEntry(profile)
        XCTAssertEqual(view.layoutCount, 0)
        withExtendedLifetime(tab) {}
    }

    func testOnlyANewProgressBarHeightLaysOutTheSessionView() throws {
        let (session, view) = try makeSession()
        view.progressBarHeight = 3
        // This creates the progress bar.
        view.enableProgressBars = true

        view.layoutCount = 0
        view.progressBarHeight = 3
        XCTAssertEqual(view.layoutCount, 0)

        view.progressBarHeight = 7
        XCTAssertGreaterThan(view.layoutCount, 0)
        let bar = try XCTUnwrap(view.subviews.compactMap { $0 as? iTermProgressBarView }.first)
        XCTAssertEqual(bar.frame.height, 7)
        withExtendedLifetime(session) {}
    }

    func testOnlyAddingOrRemovingTheToolbarLaysOutTheSessionView() throws {
        let (session, view) = try makeSession()

        view.layoutCount = 0
        XCTAssertFalse(view.setToolbarItems(nil))
        XCTAssertEqual(view.layoutCount, 0, "There was no toolbar and there still isn't")

        XCTAssertTrue(view.setToolbarItems([item("a")]))
        XCTAssertGreaterThan(view.layoutCount, 0, "The toolbar takes space from the terminal")
        let toolbar = try XCTUnwrap(view.subviews.compactMap { $0 as? SessionToolbarView }.first)
        let frame = toolbar.frame
        XCTAssertEqual(frame.width, view.bounds.width)
        XCTAssertGreaterThan(frame.height, 0)

        view.layoutCount = 0
        let b = item("b")
        let c = item("c")
        XCTAssertFalse(view.setToolbarItems([b, c]))
        XCTAssertEqual(view.layoutCount, 0, "The toolbar is the same size with other items")
        XCTAssertEqual(toolbar.frame, frame)
        // The toolbar still shows and places the new items.
        XCTAssertTrue(b.view.superview === toolbar)
        XCTAssertTrue(c.view.superview === toolbar)
        XCTAssertGreaterThan(b.view.frame.height, 0)
        XCTAssertGreaterThanOrEqual(c.view.frame.minX, b.view.frame.maxX)

        XCTAssertTrue(view.setToolbarItems([]))
        XCTAssertGreaterThan(view.layoutCount, 0, "The terminal gets the space back")
        XCTAssertNil(toolbar.superview)
        withExtendedLifetime(session) {}
    }

    // The browser view and some overlays only get their frames from a full layout.
    func testOnlyTogglingTheBottomStatusBarLaysOutTheSessionView() throws {
        let (session, view) = try makeSession()
        XCTAssertFalse(view.showBottomStatusBar())

        view.layoutCount = 0
        XCTAssertFalse(view.setShowBottomStatusBar(false, adjustScrollView: true))
        XCTAssertEqual(view.layoutCount, 0, "There was no status bar and there still isn't")

        XCTAssertTrue(view.setShowBottomStatusBar(true, adjustScrollView: true))
        XCTAssertGreaterThan(view.layoutCount, 0, "The status bar takes space from the content")

        view.layoutCount = 0
        XCTAssertFalse(view.setShowBottomStatusBar(true, adjustScrollView: true))
        XCTAssertEqual(view.layoutCount, 0, "The status bar was already showing")

        XCTAssertTrue(view.setShowBottomStatusBar(false, adjustScrollView: true))
        XCTAssertGreaterThan(view.layoutCount, 0, "The content gets the space back")
        withExtendedLifetime(session) {}
    }

    // The border is part of the profile's colors, and changing colors doesn't cause a layout.
    func testTheActivePaneBorderFollowsTheProfileWithoutALayout() throws {
        let (session, view) = try makeSession()
        session.profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        let tab = try XCTUnwrap(PTYTab(session: session, parentWindow: nil))
        XCTAssertTrue(tab.activeSession === session)

        // The profile may have separate light and dark mode colors; set them all.
        func setBorder(_ on: Bool, _ color: NSColor) {
            var values = [String: Any]()
            for suffix in ["", COLORS_LIGHT_MODE_SUFFIX, COLORS_DARK_MODE_SUFFIX] {
                values[KEY_USE_ACTIVE_PANE_BORDER + suffix] = on
                values[KEY_ACTIVE_PANE_BORDER_COLOR + suffix] = color.dictionaryValue
            }
            session.setSessionSpecificProfileValues(values)
        }
        func border() -> iTermActivePaneBorderView? {
            return view.subviews.compactMap { $0 as? iTermActivePaneBorderView }.first
        }
        // Ignores alpha, which depends on whether the window is key.
        func assertBorderColor(_ expected: NSColor, line: UInt = #line) throws {
            let actual = try XCTUnwrap(border()?.borderColor.usingColorSpace(.sRGB), line: line)
            XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.01, line: line)
            XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.01, line: line)
            XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.01, line: line)
        }
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)

        setBorder(false, red)
        XCTAssertTrue(border()?.isHidden ?? true)
        view.layoutCount = 0

        setBorder(true, red)
        XCTAssertFalse(try XCTUnwrap(border()).isHidden)
        try assertBorderColor(red)

        setBorder(true, green)
        XCTAssertFalse(try XCTUnwrap(border()).isHidden)
        try assertBorderColor(green)

        setBorder(false, green)
        XCTAssertTrue(try XCTUnwrap(border()).isHidden)

        XCTAssertEqual(view.layoutCount, 0)
        withExtendedLifetime(tab) {}
    }
}
