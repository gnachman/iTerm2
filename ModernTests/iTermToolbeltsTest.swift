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

    private func makeToolbelts(leftToolbeltCanShow: Bool) -> iTermToolbelts {
        return iTermToolbelts(rightFrame: NSRect(x: 0, y: 0, width: 250, height: 600),
                              leftFrame: NSRect(x: 0, y: 0, width: 200, height: 300),
                              toolbeltDelegate: nil,
                              leftToolbeltCanShow: leftToolbeltCanShow)
    }

    private func toolView(_ toolbelts: iTermToolbelts, _ name: String) -> NSView? {
        return toolbelts.tool(withName: name) as? NSView
    }

    // MARK: - Placement

    func testDisplayedSide() {
        XCTAssertEqual(iTermToolbelts.displayedSide(assigned: .left, leftToolbeltCanShow: true), .left)
        XCTAssertEqual(iTermToolbelts.displayedSide(assigned: .right, leftToolbeltCanShow: true), .right)
        // With no room below the tabs, left-assigned tools go to the right toolbelt.
        XCTAssertEqual(iTermToolbelts.displayedSide(assigned: .left, leftToolbeltCanShow: false), .right)
        XCTAssertEqual(iTermToolbelts.displayedSide(assigned: .right, leftToolbeltCanShow: false), .right)
    }

    func testAssignmentIsKeptWhileLeftToolbeltCannotShow() {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts(leftToolbeltCanShow: false)

        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kNotesToolName, kActionsToolName])
        XCTAssertEqual(toolbelts.leftView.toolNames ?? [], [])
        XCTAssertEqual(iTermToolbelts.assignedSide(forToolNamed: kNotesToolName), .left)
    }

    // MARK: - Moving keeps the tool

    func testMovingToolReparentsTheSameInstance() throws {
        let toolbelts = makeToolbelts(leftToolbeltCanShow: true)
        let notes = try XCTUnwrap(toolView(toolbelts, kNotesToolName))

        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)

        XCTAssertEqual(toolbelts.leftView.toolNames ?? [], [kNotesToolName])
        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kActionsToolName])
        XCTAssertTrue(toolView(toolbelts, kNotesToolName) === notes)
        XCTAssertTrue(notes.isDescendant(of: toolbelts.leftView))
    }

    func testLeftToolbeltLosingRoomReparentsTheSameInstance() throws {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts(leftToolbeltCanShow: true)
        let notes = try XCTUnwrap(toolView(toolbelts, kNotesToolName))
        XCTAssertTrue(notes.isDescendant(of: toolbelts.leftView))

        toolbelts.updateLeftToolbeltCanShow(false)
        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kNotesToolName, kActionsToolName])
        XCTAssertTrue(notes.isDescendant(of: toolbelts.rightView))
        XCTAssertTrue(toolView(toolbelts, kNotesToolName) === notes)

        toolbelts.updateLeftToolbeltCanShow(true)
        XCTAssertEqual(toolbelts.leftView.toolNames ?? [], [kNotesToolName])
        XCTAssertTrue(notes.isDescendant(of: toolbelts.leftView))
    }

    // A tool returning to the right goes back to its configured position.
    func testMovedToolKeepsConfiguredOrder() {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts(leftToolbeltCanShow: true)
        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kActionsToolName])

        iTermToolbelts.setAssignedSide(.right, forToolNamed: kNotesToolName)
        XCTAssertEqual(toolbelts.rightView.toolNames ?? [], [kNotesToolName, kActionsToolName])
    }

    // MARK: - Questions across both toolbelts

    // Closing the only tool in one toolbelt must not hide the toolbelt while
    // the other one still has tools.
    func testHaveOnlyOneToolCountsBothToolbelts() {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts(leftToolbeltCanShow: true)

        XCTAssertEqual(toolbelts.numberOfTools, 2)
        XCTAssertFalse(toolbelts.leftView.haveOnlyOneTool)
        XCTAssertFalse(toolbelts.rightView.haveOnlyOneTool)
    }

    func testToolLookupSpansBothToolbelts() {
        iTermToolbelts.setAssignedSide(.left, forToolNamed: kNotesToolName)
        let toolbelts = makeToolbelts(leftToolbeltCanShow: true)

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
        let toolbelts = makeToolbelts(leftToolbeltCanShow: true)

        let proportions = toolbelts.proportions
        let right = try XCTUnwrap(proportions["proportions"] as? [[String: Any]])
        XCTAssertEqual(right.compactMap { $0["name"] as? String }, [kActionsToolName])
        let left = try XCTUnwrap(proportions["left"] as? [String: Any])
        let leftEntries = try XCTUnwrap(left["proportions"] as? [[String: Any]])
        XCTAssertEqual(leftEntries.compactMap { $0["name"] as? String }, [kNotesToolName, kPasteHistoryToolName])
    }
}
