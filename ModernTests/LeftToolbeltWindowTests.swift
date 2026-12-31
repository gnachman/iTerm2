//
//  LeftToolbeltWindowTests.swift
//  ModernTests
//
//  How a window responds to tools below a left tab bar: the tools stay on the
//  side the user chose, and only the user’s own changes resize the window.
//

import XCTest
@testable import iTerm2SharedARC

final class LeftToolbeltWindowTests: XCTestCase {
    private let toolsKey = "ToolbeltTools"
    private var fixtures = [TerminalWindowTestFixture]()
    private var savedTools: Any?
    private var savedLeftTools: Any?
    private var savedTabPosition: Int32?
    private var savedHideTabBar: Bool?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try OnscreenTestGate.skipUnlessEnabled()
        let defaults = iTermUserDefaults.userDefaults()
        savedTools = defaults.object(forKey: toolsKey)
        savedLeftTools = defaults.object(forKey: iTermToolbelts.leftToolsUserDefaultsKey)
        savedTabPosition = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        savedHideTabBar = iTermPreferences.bool(forKey: kPreferenceKeyHideTabBar)
        defaults.set([kNotesToolName, kActionsToolName], forKey: toolsKey)
        defaults.removeObject(forKey: iTermToolbelts.leftToolsUserDefaultsKey)
        iTermPreferences.setInt(PSMTabPosition.leftTab.rawValue, forKey: kPreferenceKeyTabPosition)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyHideTabBar)
    }

    override func tearDown() {
        for fixture in fixtures {
            fixture.close()
        }
        fixtures = []
        if let savedTabPosition, let savedHideTabBar {
            let defaults = iTermUserDefaults.userDefaults()
            defaults.set(savedTools, forKey: toolsKey)
            defaults.set(savedLeftTools, forKey: iTermToolbelts.leftToolsUserDefaultsKey)
            iTermPreferences.setInt(savedTabPosition, forKey: kPreferenceKeyTabPosition)
            iTermPreferences.setBool(savedHideTabBar, forKey: kPreferenceKeyHideTabBar)
        }
        super.tearDown()
    }

    /// A one-tab window at the left of the screen, narrow enough to grow.
    private func makeFixture(showToolbelt: Bool = true) throws -> TerminalWindowTestFixture {
        let fixture = TerminalWindowTestFixture()
        fixtures.append(fixture)
        let visibleFrame = try XCTUnwrap(fixture.window.screen).visibleFrame
        fixture.window.setFrame(NSRect(x: visibleFrame.minX, y: visibleFrame.minY, width: 600, height: 500),
                                display: true)
        if showToolbelt && !fixture.terminal.shouldShowToolbelt {
            fixture.terminal.toggleToolbeltVisibility(nil)
        }
        return fixture
    }

    private func root(_ fixture: TerminalWindowTestFixture) throws -> iTermRootTerminalView {
        return try XCTUnwrap(fixture.terminal.contentView)
    }

    private func toolbelts(_ fixture: TerminalWindowTestFixture) throws -> iTermToolbelts {
        return try XCTUnwrap(try root(fixture).toolbelts)
    }

    func testLeftToolsKeepTabBarVisibleWithOneTab() throws {
        let fixture = try makeFixture()
        let root = try self.root(fixture)
        XCTAssertFalse(root.tabBarShouldBeVisible, "precondition")

        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        XCTAssertTrue(root.tabBarShouldBeVisible)
        XCTAssertFalse(try toolbelts(fixture).leftView.isHidden)

        fixture.terminal.toggleToolbeltVisibility(nil)
        XCTAssertFalse(root.tabBarShouldBeVisible, "Without the toolbelt the column would be empty")
        XCTAssertTrue(try toolbelts(fixture).leftView.isHidden)
    }

    func testAddingATabKeepsToolsAndWindowSize() throws {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kActionsToolName)
        let fixture = try makeFixture()
        let toolbelts = try self.toolbelts(fixture)
        let width = fixture.window.frame.width

        fixture.addTab()
        XCTAssertEqual(fixture.window.frame.width, width)
        XCTAssertEqual(toolbelts.leftView.numberOfTools, 2)
        XCTAssertTrue(toolbelts.rightView.isHidden)
        XCTAssertFalse(toolbelts.leftView.isHidden)
    }

    func testLeftToolsAreHiddenWithoutALeftTabBar() throws {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let fixture = try makeFixture()
        let toolbelts = try self.toolbelts(fixture)

        iTermPreferences.setInt(PSMTabPosition.topTab.rawValue, forKey: kPreferenceKeyTabPosition)
        try root(fixture).layoutSubviews()

        XCTAssertTrue(toolbelts.leftView.isHidden)
        XCTAssertFalse(toolbelts.rightView.isHidden)
        XCTAssertEqual(toolbelts.leftView.toolNames ?? [], [kNotesToolName])
        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kActionsToolName])
        XCTAssertFalse(toolbelts.canMoveTools)
    }

    func testMovingTheLastRightToolResizesTheWindow() throws {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let fixture = try makeFixture()
        let root = try self.root(fixture)
        let width = fixture.window.frame.width
        let toolbeltWidth = root.toolbeltWidth
        XCTAssertTrue(root.rightToolbeltIsVisible(), "precondition")

        iTermToolbelts.setAssignedSide(.left, forToolNamed: kActionsToolName)
        XCTAssertFalse(root.rightToolbeltIsVisible())
        XCTAssertEqual(fixture.window.frame.width, width - toolbeltWidth, accuracy: 1)

        // There is no right toolbelt to give width back for.
        fixture.terminal.toggleToolbeltVisibility(nil)
        XCTAssertEqual(fixture.window.frame.width, width - toolbeltWidth, accuracy: 1)
        fixture.terminal.toggleToolbeltVisibility(nil)
        XCTAssertEqual(fixture.window.frame.width, width - toolbeltWidth, accuracy: 1)

        iTermToolbelts.setAssignedSide(.right, forToolNamed: kActionsToolName)
        XCTAssertTrue(root.rightToolbeltIsVisible())
        XCTAssertEqual(fixture.window.frame.width, width, accuracy: 1)
    }

    func testLayoutNeverResizesTheWindow() throws {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kActionsToolName)
        let fixture = try makeFixture()
        let frame = fixture.window.frame

        try root(fixture).layoutSubviews()
        fixture.terminal.refreshTools()
        // Give anything deferred by layout a chance to run.
        let done = expectation(description: "Main queue drained")
        DispatchQueue.main.async {
            done.fulfill()
        }
        wait(for: [done], timeout: 10)

        XCTAssertEqual(fixture.window.frame, frame)
    }

    // The tab bar that left tools keep visible must not take columns from a new
    // window whose profile opens the toolbelt.
    func testNewWindowWithLeftToolsHasTheProfilesColumns() throws {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kActionsToolName)
        var profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        profile[KEY_COLUMNS] = 40
        profile[KEY_ROWS] = 10
        profile[KEY_OPEN_TOOLBELT] = true
        let fixture = TerminalWindowTestFixture(profile: profile)
        fixtures.append(fixture)

        XCTAssertTrue(fixture.terminal.shouldShowToolbelt)
        XCTAssertTrue(try root(fixture).tabBarShouldBeVisible)
        XCTAssertEqual(try XCTUnwrap(fixture.terminal.currentSession()).screen.width(), 40)
    }
}
