//
//  LeftTabBarWidthTests.swift
//  ModernTests
//
//  Changing the left tab bar width setting, as a script does with
//  async_set_preference, resizes the tab bars of open windows.
//

import XCTest
@testable import iTerm2SharedARC

final class LeftTabBarWidthTests: XCTestCase {
    private var fixtures = [TerminalWindowTestFixture]()
    private var savedTabPosition: Int32?
    private var savedWidth: Double?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try OnscreenTestGate.skipUnlessEnabled()
        savedTabPosition = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        savedWidth = iTermPreferences.double(forKey: kPreferenceKeyLeftTabBarWidth)
        iTermPreferences.setInt(PSMTabPosition.leftTab.rawValue, forKey: kPreferenceKeyTabPosition)
        iTermPreferences.setDouble(150, forKey: kPreferenceKeyLeftTabBarWidth)
    }

    override func tearDown() {
        for fixture in fixtures {
            fixture.close()
        }
        fixtures = []
        if let savedTabPosition {
            iTermPreferences.setInt(savedTabPosition, forKey: kPreferenceKeyTabPosition)
            self.savedTabPosition = nil
        }
        if let savedWidth {
            iTermPreferences.setDouble(savedWidth, forKey: kPreferenceKeyLeftTabBarWidth)
            self.savedWidth = nil
        }
        super.tearDown()
    }

    // Two tabs, so the tab bar shows even when “hide tab bar when there is
    // only one tab” is on.
    private func makeTerminal() -> PseudoTerminal {
        let fixture = TerminalWindowTestFixture()
        fixture.addTab()
        fixtures.append(fixture)
        return fixture.terminal
    }

    // The session's grid, not just its view, should follow the tab view.
    private func columns(_ terminal: PseudoTerminal) throws -> Int32 {
        return try XCTUnwrap(terminal.currentSession()).screen.width()
    }

    func testChangingSettingResizesOpenWindows() throws {
        let terminals = [makeTerminal(), makeTerminal()]
        for terminal in terminals {
            let root = try XCTUnwrap(terminal.contentView)
            XCTAssertEqual(root.leftTabBarPreferredWidth, 150, "precondition")
        }
        let tabViewMinXBefore = try terminals.map { try XCTUnwrap($0.contentView).tabView.frame.minX }
        let columnsBefore = try terminals.map { try columns($0) }

        iTermPreferences.setDouble(300, forKey: kPreferenceKeyLeftTabBarWidth)

        for (i, terminal) in terminals.enumerated() {
            let root = try XCTUnwrap(terminal.contentView)
            XCTAssertEqual(root.leftTabBarPreferredWidth, 300)
            XCTAssertEqual(root.leftTabBarWidth, 300)
            XCTAssertEqual(try XCTUnwrap(root.tabBarControl).frame.width, 300, accuracy: 0.5)
            XCTAssertEqual(root.tabView.frame.minX - tabViewMinXBefore[i], 150, accuracy: 0.5,
                           "The tab view should move over by as much as the tab bar grew")
            XCTAssertLessThan(try columns(terminal), columnsBefore[i] - 10,
                              "The sessions should be fit to the narrower tab view")
        }
        XCTAssertEqual(try XCTUnwrap(makeTerminal().contentView).leftTabBarPreferredWidth, 300,
                       "A new window should start with the setting")
    }

    func testRightTabBar() throws {
        iTermPreferences.setInt(PSMTabPosition.rightTab.rawValue, forKey: kPreferenceKeyTabPosition)
        let terminal = makeTerminal()
        let root = try XCTUnwrap(terminal.contentView)
        let tabViewMaxXBefore = root.tabView.frame.maxX

        iTermPreferences.setDouble(300, forKey: kPreferenceKeyLeftTabBarWidth)

        XCTAssertEqual(root.leftTabBarWidth, 300)
        XCTAssertEqual(try XCTUnwrap(root.tabBarControl).frame.width, 300, accuracy: 0.5)
        XCTAssertEqual(tabViewMaxXBefore - root.tabView.frame.maxX, 150, accuracy: 0.5,
                       "The tab view should give up as much room as the tab bar grew")
    }

    // A window too narrow for the new width draws a narrower tab bar but
    // remembers the setting, as a new window does, and uses it once it is
    // wide enough.
    func testNarrowWindowUsesSettingOnceWidened() throws {
        let terminal = makeTerminal()
        let root = try XCTUnwrap(terminal.contentView)
        let window = try XCTUnwrap(terminal.window)
        var frame = window.frame
        frame.size.width = 400
        window.setFrame(frame, display: true)

        iTermPreferences.setDouble(600, forKey: kPreferenceKeyLeftTabBarWidth)
        XCTAssertLessThan(root.leftTabBarWidth, 400, "precondition")

        frame.size.width = 1000
        window.setFrame(frame, display: true)
        XCTAssertEqual(root.leftTabBarWidth, 600)
    }

    private func drag(_ root: iTermRootTerminalView, by delta: CGFloat) throws -> CGFloat {
        let delegate = try XCTUnwrap(root as AnyObject as? iTermDragHandleViewDelegate)
        return delegate.dragHandleView(iTermDragHandleView(), didMoveBy: delta)
    }

    // The drag starts from the width that is drawn, so the edge follows the
    // mouse even when the setting is wider than the window allows.
    func testDragInNarrowWindowFollowsMouse() throws {
        let terminal = makeTerminal()
        let root = try XCTUnwrap(terminal.contentView)
        let window = try XCTUnwrap(terminal.window)
        var frame = window.frame
        frame.size.width = 400
        window.setFrame(frame, display: true)
        iTermPreferences.setDouble(600, forKey: kPreferenceKeyLeftTabBarWidth)
        let drawnBefore = root.leftTabBarWidth
        XCTAssertLessThan(drawnBefore, 400, "precondition")

        let moved = try drag(root, by: -20)

        XCTAssertEqual(moved, -20)
        XCTAssertEqual(root.leftTabBarWidth, drawnBefore - 20)
    }

    func testDragChangesOnlyThatWindow() throws {
        let dragged = makeTerminal()
        let other = makeTerminal()
        let root = try XCTUnwrap(dragged.contentView)

        XCTAssertEqual(try drag(root, by: 20), 20)

        XCTAssertEqual(root.leftTabBarWidth, 170)
        XCTAssertEqual(try XCTUnwrap(other.contentView).leftTabBarPreferredWidth, 150)
    }

    // With tabs at the top the width is only stored, and used once the tabs
    // move to the side.
    func testSettingWithTopTabsIsUsedWhenTabsMoveToTheSide() throws {
        iTermPreferences.setInt(PSMTabPosition.topTab.rawValue, forKey: kPreferenceKeyTabPosition)
        let terminal = makeTerminal()
        let root = try XCTUnwrap(terminal.contentView)

        iTermPreferences.setDouble(300, forKey: kPreferenceKeyLeftTabBarWidth)
        iTermPreferences.setInt(PSMTabPosition.leftTab.rawValue, forKey: kPreferenceKeyTabPosition)
        root.layoutSubviews()

        XCTAssertEqual(root.leftTabBarWidth, 300)
    }

    func testWidthIsClampedToTheWindow() throws {
        let terminal = makeTerminal()
        let root = try XCTUnwrap(terminal.contentView)

        iTermPreferences.setDouble(100_000, forKey: kPreferenceKeyLeftTabBarWidth)
        XCTAssertEqual(root.leftTabBarWidth,
                       root.bounds.width - CGFloat(iTermPreferences.sideMargins()) * 2 - 10)
        XCTAssertEqual(try XCTUnwrap(root.tabBarControl).frame.width, root.leftTabBarWidth,
                       accuracy: 0.5)

        iTermPreferences.setDouble(0, forKey: kPreferenceKeyLeftTabBarWidth)
        XCTAssertGreaterThan(root.leftTabBarWidth, 0)
        XCTAssertEqual(try XCTUnwrap(root.tabBarControl).frame.width, root.leftTabBarWidth,
                       accuracy: 0.5)
    }
}
