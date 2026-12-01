//
//  TabMultiSelectionToggleTests.swift
//  iTerm2XCTests
//
//  Cmd-clicking a tab adds it to the multiple selection or takes it out, as in
//  Chrome. The clicked tab becomes active when it is added. When the active tab
//  is taken out, the nearest selected tab becomes active. A selection that
//  drops below two tabs ends. These tests exercise the decision alone, without
//  a tab bar.
//

import XCTest
@testable import iTerm2SharedARC

final class TabMultiSelectionToggleTests: XCTestCase {
    private let tabs: [NSString] = (0..<5).map { "tab \($0)" as NSString }

    private func toggle(_ clicked: Int,
                        selection: [Int],
                        active: Int?) -> TabMultiSelectionToggle? {
        return TabMultiSelectionToggle(toggling: tabs[clicked],
                                       barOrder: tabs,
                                       selection: selection.map { tabs[$0] },
                                       active: active.map { tabs[$0] })
    }

    private func indexes(_ items: [NSObject]) -> [Int] {
        return items.compactMap { item in tabs.firstIndex { $0 === item } }
    }

    private func index(_ item: NSObject) -> Int? {
        return tabs.firstIndex { $0 === item }
    }

    // MARK: - Starting and growing a selection

    func testCmdClickWithNoSelectionSelectsActiveAndClickedAndActivatesClicked() throws {
        let result = try XCTUnwrap(toggle(3, selection: [], active: 1))
        XCTAssertEqual(indexes(result.selection), [1, 3])
        XCTAssertEqual(index(result.activeItem), 3)
        XCTAssertEqual(index(result.anchor), 3)
    }

    func testCmdClickAddsToAnExistingSelectionInBarOrder() throws {
        let result = try XCTUnwrap(toggle(0, selection: [2, 4], active: 4))
        XCTAssertEqual(indexes(result.selection), [0, 2, 4])
        XCTAssertEqual(index(result.activeItem), 0)
    }

    func testSelectionIsReturnedInBarOrderEvenIfGivenOutOfOrder() throws {
        let result = try XCTUnwrap(toggle(1, selection: [4, 2], active: 2))
        XCTAssertEqual(indexes(result.selection), [1, 2, 4])
    }

    func testAOneTabSelectionCountsAsNoSelection() throws {
        // A leftover single entry is not a selection; the active tab is.
        let result = try XCTUnwrap(toggle(3, selection: [0], active: 1))
        XCTAssertEqual(indexes(result.selection), [1, 3])
    }

    // MARK: - Taking tabs out

    func testCmdClickOnASelectedBackgroundTabDeselectsItAndKeepsTheActiveTab() throws {
        let result = try XCTUnwrap(toggle(2, selection: [1, 2, 3], active: 3))
        XCTAssertEqual(indexes(result.selection), [1, 3])
        XCTAssertEqual(index(result.activeItem), 3)
    }

    func testCmdClickOnTheActiveTabActivatesTheNextSelectedTab() throws {
        let result = try XCTUnwrap(toggle(1, selection: [0, 1, 3], active: 1))
        XCTAssertEqual(indexes(result.selection), [0, 3])
        XCTAssertEqual(index(result.activeItem), 3)
        XCTAssertEqual(index(result.anchor), 3)
    }

    func testCmdClickOnTheLastActiveTabActivatesThePreviousSelectedTab() throws {
        let result = try XCTUnwrap(toggle(4, selection: [0, 2, 4], active: 4))
        XCTAssertEqual(indexes(result.selection), [0, 2])
        XCTAssertEqual(index(result.activeItem), 2)
    }

    func testDeselectingDownToOneTabEndsTheSelection() throws {
        let result = try XCTUnwrap(toggle(3, selection: [1, 3], active: 1))
        XCTAssertEqual(result.selection.count, 0)
        XCTAssertEqual(index(result.activeItem), 1)
    }

    func testDeselectingTheActiveTabOfAPairEndsTheSelectionOnTheOther() throws {
        let result = try XCTUnwrap(toggle(1, selection: [1, 3], active: 1))
        XCTAssertEqual(result.selection.count, 0)
        XCTAssertEqual(index(result.activeItem), 3)
    }

    // MARK: - Nothing to do

    func testCmdClickOnTheActiveTabWithNoSelectionDoesNothing() {
        XCTAssertNil(toggle(2, selection: [], active: 2))
    }

    func testCmdClickOnATabNotInTheBarDoesNothing() {
        let stranger = "not in the bar" as NSString
        XCTAssertNil(TabMultiSelectionToggle(toggling: stranger,
                                             barOrder: tabs,
                                             selection: [],
                                             active: tabs[0]))
    }

    func testWithNoActiveTabCmdClickJustActivatesTheClickedTab() throws {
        let result = try XCTUnwrap(toggle(2, selection: [], active: nil))
        XCTAssertEqual(result.selection.count, 0)
        XCTAssertEqual(index(result.activeItem), 2)
    }

    func testSelectedTabsThatLeftTheBarAreIgnored() throws {
        let gone = "closed" as NSString
        let result = try XCTUnwrap(TabMultiSelectionToggle(toggling: tabs[3],
                                                           barOrder: tabs,
                                                           selection: [tabs[0], gone, tabs[1]],
                                                           active: tabs[1]))
        XCTAssertEqual(indexes(result.selection), [0, 1, 3])
        XCTAssertFalse(result.selection.contains { $0 === gone })
    }
}
