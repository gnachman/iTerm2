//
//  iTermToolbeltsTest.swift
//  iTerm2
//
//  Tests for the owner of a window's left and right toolbelts.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermToolbeltsTest: XCTestCase {
    private let toolsKey = "ToolbeltTools"
    private var savedTools: Any?
    private var savedLeftTools: Any?

    override func setUp() {
        super.setUp()
        let defaults = iTermUserDefaults.userDefaults()
        savedTools = defaults.object(forKey: toolsKey)
        savedLeftTools = defaults.object(forKey: iTermToolbelts.leftToolsUserDefaultsKey)
        defaults.set([kNotesToolName, kActionsToolName], forKey: toolsKey)
        defaults.removeObject(forKey: iTermToolbelts.leftToolsUserDefaultsKey)
    }

    override func tearDown() {
        let defaults = iTermUserDefaults.userDefaults()
        defaults.set(savedTools, forKey: toolsKey)
        defaults.set(savedLeftTools, forKey: iTermToolbelts.leftToolsUserDefaultsKey)
        super.tearDown()
    }

    private func makeToolbelts() -> iTermToolbelts {
        return iTermToolbelts(rightFrame: NSRect(x: 0, y: 0, width: 250, height: 600),
                              leftFrame: NSRect(x: 0, y: 0, width: 200, height: 300),
                              toolbeltDelegate: nil)
    }

    private func toolView(_ toolbelts: iTermToolbelts, _ name: String) -> NSView? {
        return toolbelts.tool(withName: name) as? NSView
    }

    // MARK: - Placement

    // Placement comes only from the user’s assignment. Whether the window has a
    // left column doesn’t matter.
    func testToolsStayOnTheirAssignedSide() {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts()

        for canMove in [false, true, false] {
            toolbelts.canMoveTools = canMove
            toolbelts.refreshTools()
            XCTAssertEqual(toolbelts.leftView.toolNames ?? [], [kNotesToolName])
            XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kActionsToolName])
        }
    }

    func testContentFollowsAssignments() {
        let toolbelts = makeToolbelts()
        XCTAssertFalse(toolbelts.hasLeftTools)
        XCTAssertTrue(toolbelts.rightToolbeltHasContent)

        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        XCTAssertTrue(toolbelts.hasLeftTools)
        XCTAssertTrue(toolbelts.rightToolbeltHasContent)

        iTermToolbelts.setAssignedSide(.left, forToolNamed: kActionsToolName)
        XCTAssertTrue(toolbelts.hasLeftTools)
        XCTAssertFalse(toolbelts.rightToolbeltHasContent)
    }

    // With every tool turned off, the right toolbelt shows the “no tools” message.
    func testRightToolbeltHasContentWithNoTools() {
        iTermUserDefaults.userDefaults().set([String](), forKey: toolsKey)
        let toolbelts = makeToolbelts()
        XCTAssertFalse(toolbelts.hasLeftTools)
        XCTAssertTrue(toolbelts.rightToolbeltHasContent)
    }

    // MARK: - Telling the window

    private final class Delegate: NSObject, iTermToolbeltsDelegate {
        struct Change: Equatable {
            var byUser: Bool
            var rightToolbeltChanged: Bool
        }
        var changes = [Change]()

        func toolbeltsDidChangeTools(_ toolbelts: iTermToolbelts, byUser: Bool, rightToolbeltChanged: Bool) {
            changes.append(Change(byUser: byUser, rightToolbeltChanged: rightToolbeltChanged))
        }
    }

    func testDelegateLearnsWhenMovingAToolChangesTheRightToolbelt() {
        let toolbelts = makeToolbelts()
        let delegate = Delegate()
        toolbelts.delegate = delegate

        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kActionsToolName)
        iTermToolbelts.setAssignedSide(.right, forToolNamed: kNotesToolName)

        XCTAssertEqual(delegate.changes, [.init(byUser: true, rightToolbeltChanged: false),
                                          .init(byUser: true, rightToolbeltChanged: true),
                                          .init(byUser: true, rightToolbeltChanged: true)])
    }

    // Refreshing happens on its own, as when the current session changes, so it
    // must not count as the user’s doing.
    func testRefreshIsNotAUserChange() {
        let toolbelts = makeToolbelts()
        let delegate = Delegate()
        toolbelts.delegate = delegate

        toolbelts.refreshTools()
        XCTAssertEqual(delegate.changes, [])

        iTermUserDefaults.userDefaults().set([kNotesToolName], forKey: toolsKey)
        toolbelts.refreshTools()
        XCTAssertEqual(delegate.changes, [.init(byUser: false, rightToolbeltChanged: false)])
    }

    // MARK: - Moving keeps the tool

    func testMovingToolReparentsTheSameInstance() throws {
        let toolbelts = makeToolbelts()
        let notes = try XCTUnwrap(toolView(toolbelts, kNotesToolName))

        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)

        XCTAssertEqual(toolbelts.leftView.toolNames ?? [], [kNotesToolName])
        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kActionsToolName])
        XCTAssertTrue(toolView(toolbelts, kNotesToolName) === notes)
        XCTAssertTrue(notes.isDescendant(of: toolbelts.leftView))
    }

    // A tool returning to the right goes back to its configured position.
    func testMovedToolKeepsConfiguredOrder() {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts()
        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kActionsToolName])

        iTermToolbelts.setAssignedSide(.right, forToolNamed: kNotesToolName)
        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kNotesToolName, kActionsToolName])
    }

    // MARK: - Questions across both toolbelts

    // Closing the only tool in one toolbelt must not hide the toolbelt while
    // the other one still has tools.
    func testHaveOnlyOneToolCountsBothToolbelts() {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts()

        XCTAssertEqual(toolbelts.numberOfTools, 2)
        XCTAssertFalse(toolbelts.leftView.haveOnlyOneTool)
        XCTAssertFalse(toolbelts.rightView.haveOnlyOneTool)
    }

    func testToolLookupSpansBothToolbelts() {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts()

        XCTAssertNotNil(toolbelts.tool(withName: kNotesToolName))
        XCTAssertNotNil(toolbelts.tool(withName: kActionsToolName))
        XCTAssertTrue(toolbelts.showingTool(withName: kNotesToolName))
    }

    // The right toolbelt's proportions stay at the top level so older
    // arrangements restore; the left toolbelt's are nested.
    func testProportionsIncludeLeftToolbelt() throws {
        let defaults = iTermUserDefaults.userDefaults()
        defaults.set([kNotesToolName, kActionsToolName, kPasteHistoryToolName], forKey: toolsKey)
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kPasteHistoryToolName)
        let toolbelts = makeToolbelts()

        let proportions = toolbelts.proportions
        let right = try XCTUnwrap(proportions["proportions"] as? [[String: Any]])
        XCTAssertEqual(right.compactMap { $0["name"] as? String }, [kActionsToolName])
        let left = try XCTUnwrap(proportions["left"] as? [String: Any])
        let leftEntries = try XCTUnwrap(left["proportions"] as? [[String: Any]])
        XCTAssertEqual(leftEntries.compactMap { $0["name"] as? String }, [kNotesToolName, kPasteHistoryToolName])
    }
}
