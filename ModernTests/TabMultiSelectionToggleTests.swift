//
//  TabMultiSelectionToggleTests.swift
//  iTerm2XCTests
//
//  Cmd-clicking a tab adds it to the multiple selection or takes it out. The
//  active tab never changes, but it can be taken out of the selection and put
//  back like any other tab. A new selection starts from the active tab, and a
//  selection that drops below two tabs ends. These tests exercise the decision
//  alone, without a tab bar.
//

import XCTest
@testable import iTerm2SharedARC

final class TabMultiSelectionToggleTests: XCTestCase {
    private let tabs: [NSString] = (0..<5).map { "tab \($0)" as NSString }

    private func toggle(_ clicked: Int,
                        selection: [Int],
                        active: Int?) -> [Int]? {
        let result = TabMultiSelectionToggle.selection(afterToggling: tabs[clicked],
                                                       barOrder: tabs,
                                                       selection: selection.map { tabs[$0] },
                                                       active: active.map { tabs[$0] })
        return result.map(indexes)
    }

    private func indexes(_ items: [NSObject]) -> [Int] {
        return items.compactMap { item in tabs.firstIndex { $0 === item } }
    }

    // MARK: - Starting and growing a selection

    func testCmdClickWithNoSelectionSelectsActiveAndClicked() {
        XCTAssertEqual(toggle(3, selection: [], active: 1), [1, 3])
    }

    func testCmdClickAddsToAnExistingSelectionInBarOrder() {
        XCTAssertEqual(toggle(0, selection: [2, 4], active: 4), [0, 2, 4])
    }

    func testSelectionIsReturnedInBarOrderEvenIfGivenOutOfOrder() {
        XCTAssertEqual(toggle(1, selection: [4, 2], active: 2), [1, 2, 4])
    }

    func testAOneTabSelectionCountsAsNoSelection() {
        // A leftover single entry is not a selection; the active tab is.
        XCTAssertEqual(toggle(3, selection: [0], active: 1), [1, 3])
    }

    func testASelectionWithoutTheActiveTabStaysWithoutIt() {
        XCTAssertEqual(toggle(4, selection: [0, 1], active: 2), [0, 1, 4])
    }

    func testCmdClickOnTheActiveTabPutsItBackInTheSelection() {
        XCTAssertEqual(toggle(1, selection: [0, 3], active: 1), [0, 1, 3])
    }

    func testWithNoActiveTabCmdClickStillChangesASelection() {
        XCTAssertEqual(toggle(2, selection: [0, 1], active: nil), [0, 1, 2])
    }

    // MARK: - Taking tabs out

    func testCmdClickOnASelectedBackgroundTabDeselectsIt() {
        XCTAssertEqual(toggle(2, selection: [1, 2, 3], active: 3), [1, 3])
    }

    func testDeselectingDownToOneTabEndsTheSelection() {
        XCTAssertEqual(toggle(3, selection: [1, 3], active: 1), [])
    }

    func testCmdClickOnTheActiveTabTakesItOut() {
        // It stays the active tab; only the selection changes.
        XCTAssertEqual(toggle(1, selection: [0, 1, 3], active: 1), [0, 3])
    }

    func testTakingTheActiveTabOutOfATwoTabSelectionEndsIt() {
        XCTAssertEqual(toggle(1, selection: [1, 3], active: 1), [])
    }

    func testDeselectingDownToOneTabWithoutTheActiveTabEndsTheSelection() {
        // The active tab is not brought back to keep the selection going.
        XCTAssertEqual(toggle(3, selection: [3, 4], active: 0), [])
    }

    // MARK: - Nothing to do

    func testCmdClickOnTheActiveTabWithNoSelectionDoesNothing() {
        XCTAssertNil(toggle(2, selection: [], active: 2))
    }

    func testCmdClickOnATabNotInTheBarDoesNothing() {
        let stranger = "not in the bar" as NSString
        XCTAssertNil(TabMultiSelectionToggle.selection(afterToggling: stranger,
                                                       barOrder: tabs,
                                                       selection: [],
                                                       active: tabs[0]))
    }

    func testWithNoActiveTabAndNoSelectionCmdClickDoesNothing() {
        XCTAssertNil(toggle(2, selection: [], active: nil))
    }

    func testSelectedTabsThatLeftTheBarAreIgnored() throws {
        let gone = "closed" as NSString
        let result = try XCTUnwrap(TabMultiSelectionToggle.selection(afterToggling: tabs[3],
                                                                     barOrder: tabs,
                                                                     selection: [tabs[0], gone, tabs[1]],
                                                                     active: tabs[1]))
        XCTAssertEqual(indexes(result), [0, 1, 3])
        XCTAssertFalse(result.contains { $0 === gone })
    }
}
