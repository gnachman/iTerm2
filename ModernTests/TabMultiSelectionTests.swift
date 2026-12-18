//
//  TabMultiSelectionTests.swift
//  iTerm2XCTests
//
//  The tab bar's multiple selection holds its tabs, applies a Cmd-click, keeps
//  selected tabs that are out of view, and can undo the last Cmd-click when it
//  turns out to be the first click of a double-click.
//

import XCTest
@testable import iTerm2SharedARC

final class TabMultiSelectionTests: XCTestCase {
    private let tabs: [NSObject] = (0..<5).map { _ in NSObject() }
    private var selection: TabMultiSelection!

    override func setUp() {
        super.setUp()
        selection = TabMultiSelection()
    }

    private func members() -> [Int] {
        return tabs.indices.filter { selection.contains(tabs[$0]) }
    }

    private func items(_ indexes: [Int]) -> [NSObject] {
        return indexes.map { tabs[$0] }
    }

    @discardableResult
    private func toggle(_ clicked: Int, barOrder: [Int], shown: [Int], active: Int?) -> Bool {
        return selection.toggle(tabs[clicked],
                                barOrder: items(barOrder),
                                shown: items(shown),
                                active: active.map { tabs[$0] })
    }

    func testToggleStartsASelectionFromTheActiveTab() {
        XCTAssertTrue(toggle(3, barOrder: [0, 1, 2, 3, 4], shown: [], active: 1))
        XCTAssertEqual(members(), [1, 3])
    }

    func testToggleThatChangesNothingReturnsFalse() {
        XCTAssertFalse(toggle(1, barOrder: [0, 1, 2, 3, 4], shown: [], active: 1))
        XCTAssertEqual(members(), [])
    }

    func testToggleKeepsSelectedTabsThatAreOutOfView() {
        // Tab 4 is selected but in the overflow menu, so it isn't in bar order.
        selection.replace(with: items([0, 2, 4]))
        XCTAssertTrue(toggle(1, barOrder: [0, 1, 2, 3], shown: [0, 2], active: 0))
        XCTAssertEqual(members(), [0, 1, 2, 4])
    }

    func testToggleThatEndsTheSelectionDropsTabsOutOfView() {
        selection.replace(with: items([0, 2, 4]))
        XCTAssertTrue(toggle(2, barOrder: [0, 1, 2, 3], shown: [0, 2], active: 0))
        XCTAssertEqual(members(), [])
    }

    func testUndoPutsBackTheSelectionFromBeforeTheToggle() {
        selection.replace(with: items([0, 2, 4]))
        toggle(1, barOrder: [0, 1, 2, 3, 4], shown: [0, 2, 4], active: 0)
        XCTAssertTrue(selection.undoToggle(of: tabs[1]))
        XCTAssertEqual(members(), [0, 2, 4])
    }

    func testUndoOfAnotherTabDoesNothing() {
        toggle(3, barOrder: [0, 1, 2, 3, 4], shown: [], active: 1)
        XCTAssertFalse(selection.undoToggle(of: tabs[2]))
        XCTAssertEqual(members(), [1, 3])
    }

    func testUndoAfterForgettingDoesNothing() {
        toggle(3, barOrder: [0, 1, 2, 3, 4], shown: [], active: 1)
        selection.forgetToggle()
        XCTAssertFalse(selection.undoToggle(of: tabs[3]))
        XCTAssertEqual(members(), [1, 3])
    }

    func testUndoWorksOnlyOnce() {
        toggle(3, barOrder: [0, 1, 2, 3, 4], shown: [], active: 1)
        XCTAssertTrue(selection.undoToggle(of: tabs[3]))
        XCTAssertFalse(selection.undoToggle(of: tabs[3]))
        XCTAssertEqual(members(), [])
    }

    func testRemoveAndRemoveAll() {
        selection.replace(with: items([0, 1, 2]))
        selection.remove(tabs[1])
        XCTAssertEqual(members(), [0, 2])
        XCTAssertEqual(selection.count, 2)
        selection.removeAll()
        XCTAssertEqual(selection.count, 0)
    }
}
