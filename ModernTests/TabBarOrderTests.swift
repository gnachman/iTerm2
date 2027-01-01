//
//  TabBarOrderTests.swift
//  ModernTests
//
//  The order a vertical tab bar shows tabs in: ungrouped, by status, or by
//  working directory, sorted within each section or tab group.
//

import XCTest
@testable import iTerm2SharedARC

final class TabBarOrderTests: XCTestCase {
    private let none = Int.max

    private func tab(_ priority: Int = Int.max,
                     snoozed: Bool = false,
                     pinned: Bool = false,
                     directory: String? = nil,
                     group: String? = nil,
                     title: String = "",
                     created: TimeInterval = 0,
                     lastOutput: TimeInterval = 0,
                     lastUsed: Int = 0,
                     unread: Bool = false) -> TabBarOrderTab {
        return TabBarOrderTab(pinned: pinned,
                              statusPriority: priority,
                              snoozed: snoozed,
                              directory: directory,
                              group: group,
                              title: title,
                              created: created,
                              lastOutput: lastOutput,
                              lastUsed: lastUsed,
                              unread: unread)
    }

    // MARK: - Manual

    func testManualKeepsTheWindowsOrder() {
        let result = TabBarOrder.apply(mode: .manual, tabs: [tab(3), tab(0), tab()])
        XCTAssertEqual(result.order, [0, 1, 2])
        XCTAssertTrue(result.sections.isEmpty)
        XCTAssertTrue(result.sectionIdentifiers.allSatisfy { $0 is NSNull })
    }

    // MARK: - Status

    func testStatusSortsByPriorityThenManualOrder() {
        let result = TabBarOrder.apply(mode: .status, tabs: [tab(2), tab(0), tab(none), tab(0), tab(1)])
        XCTAssertEqual(result.order, [1, 3, 4, 0, 2])
    }

    // Like the Working Directory order, each run of tabs gets a heading,
    // in the order shown.
    func testEachStatusGetsASection() {
        let patterns = StatusPrioritySettings.defaultPatterns
        let result = TabBarOrder.apply(mode: .status,
                                       tabs: [tab(3), tab(0), tab(none), tab(0), tab(patterns.count)],
                                       statusPatterns: patterns)
        XCTAssertEqual(result.order, [1, 3, 0, 4, 2])
        XCTAssertEqual(result.sections.map(\.name), ["Waiting", "Working", "Other", "No Status"])
        let ids = result.sections.map(\.identifier)
        XCTAssertEqual(result.sectionIdentifiers as? [String], [ids[1], ids[0], ids[3], ids[0], ids[2]])
        XCTAssertTrue(ids.allSatisfy { TabBarOrder.isSectionIdentifier($0) })
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    // A pattern the user added is shown as they wrote it, capitalized.
    func testACustomPatternNamesItsSection() {
        let result = TabBarOrder.apply(mode: .status, tabs: [tab(0)], statusPatterns: ["needs review"])
        XCTAssertEqual(result.sections.map(\.name), ["Needs review"])
    }

    // Snoozed tabs are one section at the end, whatever their status.
    func testSnoozedTabsShareALastSection() {
        let result = TabBarOrder.apply(mode: .status,
                                       tabs: [tab(0, snoozed: true), tab(1), tab(none, snoozed: true)],
                                       statusPatterns: StatusPrioritySettings.defaultPatterns)
        XCTAssertEqual(result.order, [1, 0, 2])
        XCTAssertEqual(result.sections.map(\.name), ["Done", "Snoozed"])
        XCTAssertEqual(result.sectionIdentifiers[0] as? String, result.sectionIdentifiers[2] as? String)
    }

    // A pinned tab is shown first, above every heading.
    func testPinnedTabsHaveNoStatusSection() {
        let result = TabBarOrder.apply(mode: .status,
                                       tabs: [tab(0, pinned: true), tab(0)],
                                       statusPatterns: StatusPrioritySettings.defaultPatterns)
        XCTAssertTrue(result.sectionIdentifiers[0] is NSNull)
        XCTAssertEqual(result.sections.count, 1)
    }

    // Changing the patterns renames the headings, so the bar must see a
    // change even when the order is the same.
    func testChangingAPatternChangesItsSectionIdentifier() {
        let a = TabBarOrder.apply(mode: .status, tabs: [tab(0)], statusPatterns: ["wait"])
        let b = TabBarOrder.apply(mode: .status, tabs: [tab(0)], statusPatterns: ["idle"])
        XCTAssertNotEqual(a.sections[0].identifier, b.sections[0].identifier)
    }

    func testSnoozedTabsGoLast() {
        let result = TabBarOrder.apply(mode: .status, tabs: [tab(0, snoozed: true), tab(none), tab(3)])
        XCTAssertEqual(result.order, [2, 1, 0])
    }

    func testPinnedTabsStayFirstInManualOrder() {
        let result = TabBarOrder.apply(mode: .status, tabs: [tab(0), tab(5, pinned: true), tab(1), tab(0, pinned: true)])
        XCTAssertEqual(result.order, [1, 3, 0, 2])
    }

    // MARK: - Working Directory

    func testDirectoriesGetSectionsSortedByPath() {
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: "/c"),
                                              tab(directory: "/a/b"),
                                              tab(directory: "/c"),
                                              tab(directory: "/a/b/")])
        XCTAssertEqual(result.order, [1, 3, 0, 2])
        XCTAssertEqual(result.sections.map(\.name), ["b", "c"])
        XCTAssertEqual(result.sections.map(\.toolTip), ["/a/b", "/c"])
        XCTAssertEqual(result.sectionIdentifiers as? [String],
                       [result.sections[1].identifier, result.sections[0].identifier,
                        result.sections[1].identifier, result.sections[0].identifier])
    }

    // As Finder sorts: a component at a time, ignoring case, with numbers
    // by value, so subdirectories follow their parent.
    func testDirectoriesSortAsFinderDoes() {
        let paths = ["/Tmp", "/src/b", "/src-old", "/src/a10", "/src/a2", "/src"]
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: paths.map { tab(directory: $0) })
        XCTAssertEqual(result.sections.map(\.toolTip),
                       ["/src", "/src/a2", "/src/a10", "/src/b", "/src-old", "/Tmp"])
    }

    // Such as a web browser tab.
    func testTabsWithNoDirectoryGoInALastSection() {
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: nil),
                                              tab(directory: "/x"),
                                              tab(directory: "/y")])
        XCTAssertEqual(result.order, [1, 2, 0])
        XCTAssertEqual(result.sections.last?.identifier, TabBarOrder.otherSectionIdentifier)
        XCTAssertEqual(result.sections.last?.name, "Other")
        XCTAssertEqual(result.sectionIdentifiers[0] as? String, TabBarOrder.otherSectionIdentifier)
    }

    // The name alone can be ambiguous, so the heading says where it is.
    // The heading reads as the path, with the parent dimmer before the name.
    func testASectionsDetailIsItsParentDirectory() {
        let home = NSHomeDirectory()
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: home + "/git/iterm2"),
                                              tab(directory: "/usr/local"),
                                              tab(directory: home),
                                              tab(directory: "/")])
        XCTAssertEqual(result.sections.map(\.name), ["/", "Home", "iterm2", "local"])
        XCTAssertEqual(result.sections.map(\.detail), [nil, nil, "~/git/", "/usr/"])
        XCTAssertEqual(result.sections[2].toolTip, home + "/git/iterm2")
    }

    // A shell can report a directory that isn't absolute. It has no parent
    // to show, so the heading mustn't make one up.
    func testARelativeDirectoryHasNoDetail() {
        let result = TabBarOrder.apply(mode: .workingDirectory, tabs: [tab(directory: "foo")])
        XCTAssertEqual(result.sections.map(\.name), ["foo"])
        XCTAssertEqual(result.sections.map(\.detail), [nil])
    }

    func testADirectoryAtTheTopHasTheRootAsItsDetail() {
        let result = TabBarOrder.apply(mode: .workingDirectory, tabs: [tab(directory: "/tmp")])
        XCTAssertEqual(result.sections.map(\.name), ["tmp"])
        XCTAssertEqual(result.sections.map(\.detail), ["/"])
    }

    func testTheHomeDirectoryIsNamedHome() {
        let result = TabBarOrder.apply(mode: .workingDirectory, tabs: [tab(directory: NSHomeDirectory())])
        XCTAssertEqual(result.sections.map(\.name), ["Home"])
    }

    func testPinnedTabsHaveNoSection() {
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: "/x"), tab(pinned: true, directory: "/y")])
        XCTAssertEqual(result.order, [1, 0])
        XCTAssertTrue(result.sectionIdentifiers[1] is NSNull)
        XCTAssertEqual(result.sections.map(\.name), ["x"])
    }

    func testSectionIdentifiersAreRecognizable() {
        let result = TabBarOrder.apply(mode: .workingDirectory, tabs: [tab(directory: "/x"), tab()])
        for section in result.sections {
            XCTAssertTrue(TabBarOrder.isSectionIdentifier(section.identifier))
        }
        XCTAssertFalse(TabBarOrder.isSectionIdentifier(UUID().uuidString))
        XCTAssertFalse(TabBarOrder.isSectionIdentifier(nil))
    }

    // MARK: - Moving

    private func move(_ result: TabBarOrderResult, _ index: Int, by offset: Int, visible: [Bool]? = nil) -> [Int]? {
        let count = result.order.count
        return TabBarOrder.moveOrder(result: result,
                                     visible: visible ?? Array(repeating: true, count: count),
                                     selectedIndex: index,
                                     offset: offset)
    }

    func testAMoveTradesPlacesWithinASection() {
        // Shown: [0 2] [1 3]
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: "/a"), tab(directory: "/b"),
                                              tab(directory: "/a"), tab(directory: "/b")])
        XCTAssertEqual(move(result, 0, by: 1), [2, 1, 0, 3])
        XCTAssertEqual(move(result, 3, by: -1), [0, 3, 2, 1])
    }

    func testAMoveWrapsAroundWithinASection() {
        // Sections [0 2 4] [1]. Moving 4 right wraps it to the front of its
        // section, so the others shift along.
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: "/a"), tab(directory: "/b"), tab(directory: "/a"),
                                              tab(directory: "/c"), tab(directory: "/a")])
        XCTAssertEqual(move(result, 4, by: 1), [4, 1, 0, 3, 2])
        XCTAssertEqual(move(result, 0, by: -1), [2, 1, 4, 3, 0])
    }

    func testATabAloneInItsSectionCantMove() {
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: "/a"), tab(directory: "/b")])
        XCTAssertNil(move(result, 0, by: 1))
    }

    func testAMoveSkipsHiddenTabs() {
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: "/a"), tab(directory: "/a"), tab(directory: "/a")])
        XCTAssertEqual(move(result, 0, by: 1, visible: [true, false, true]), [2, 1, 0])
        XCTAssertNil(move(result, 1, by: 1, visible: [true, false, true]), "a hidden tab can't move")
    }

    func testInStatusOrderAMoveStaysAmongTabsWithTheSameStatus() {
        // Shown: 1 3 (priority 0), 0 2 (priority 1).
        let result = TabBarOrder.apply(mode: .status, tabs: [tab(1), tab(0), tab(1), tab(0)])
        XCTAssertEqual(result.order, [1, 3, 0, 2])
        XCTAssertEqual(move(result, 3, by: 1), [0, 3, 2, 1], "wraps among the priority 0 tabs")
        XCTAssertEqual(move(result, 0, by: 1), [2, 1, 0, 3])
    }

    // The window keeps a group's tabs together, so a move that took a tab
    // out of its group would be undone. Moves stay among the group's tabs.
    func testAMoveStaysInTheTabsGroup() {
        // Manual order [g:0, g:1, 2], all the same status.
        let result = TabBarOrder.apply(mode: .status, tabs: [tab(1, group: "g"), tab(1, group: "g"), tab(1)])
        XCTAssertEqual(move(result, 1, by: 1), [1, 0, 2], "wraps within the group instead of passing 2")
        XCTAssertNil(move(result, 2, by: -1), "nothing outside the group to trade with")
    }

    func testPinnedTabsMoveAmongThemselves() {
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(pinned: true), tab(directory: "/a"), tab(pinned: true)])
        XCTAssertEqual(move(result, 0, by: 1), [2, 1, 0])
    }

    // MARK: - Sorting within sections

    // Like Finder: case doesn't matter and numbers compare by value. Sections
    // stay in their order; only the tabs within each are sorted.
    func testSortingByNameSortsWithinEachStatusSection() {
        let result = TabBarOrder.apply(mode: .status,
                                       tabs: [tab(0, title: "PR6074"), tab(1, title: "zed"), tab(0, title: "build"),
                                              tab(0, title: "PR612"), tab(1, title: "Alpha")],
                                       sort: .name,
                                       statusPatterns: StatusPrioritySettings.defaultPatterns)
        XCTAssertEqual(result.order, [2, 3, 0, 4, 1])
        XCTAssertEqual(result.sections.map(\.name), ["Waiting", "Done"])
    }

    func testReversedSortsWithinSectionsButKeepsTheSectionsOrder() {
        let result = TabBarOrder.apply(mode: .status,
                                       tabs: [tab(0, title: "a"), tab(1, title: "c"), tab(0, title: "b"), tab(1, title: "d")],
                                       sort: .name,
                                       reversed: true,
                                       statusPatterns: StatusPrioritySettings.defaultPatterns)
        XCTAssertEqual(result.order, [2, 0, 3, 1])
        XCTAssertEqual(result.sections.map(\.name), ["Waiting", "Done"])
    }

    // Tabs the sort can't tell apart keep manual order, either way round.
    func testSortTiesKeepManualOrderEitherWay() {
        let tabs = [tab(title: "x"), tab(title: "a"), tab(title: "x")]
        let patterns = StatusPrioritySettings.defaultPatterns
        XCTAssertEqual(TabBarOrder.apply(mode: .status, tabs: tabs, sort: .name, statusPatterns: patterns).order,
                       [1, 0, 2])
        XCTAssertEqual(TabBarOrder.apply(mode: .status, tabs: tabs, sort: .name, reversed: true,
                                         statusPatterns: patterns).order,
                       [0, 2, 1])
    }

    func testSortingByCreationTimeSortsWithinEachDirectory() {
        let result = TabBarOrder.apply(mode: .workingDirectory,
                                       tabs: [tab(directory: "/b", created: 30), tab(directory: "/a", created: 20),
                                              tab(directory: "/b", created: 10), tab(directory: "/a", created: 5)],
                                       sort: .created)
        XCTAssertEqual(result.order, [3, 1, 2, 0])
        let newestFirst = TabBarOrder.apply(mode: .workingDirectory,
                                            tabs: [tab(directory: "/a", created: 5), tab(directory: "/a", created: 20)],
                                            sort: .created,
                                            reversed: true)
        XCTAssertEqual(newestFirst.order, [1, 0])
    }

    // Last output puts the most recent first, so the tab that just answered
    // is at the top of its section.
    func testSortingByLastOutputPutsTheMostRecentFirst() {
        let tabs = [tab(directory: "/a", lastOutput: 10), tab(directory: "/a", lastOutput: 30),
                    tab(directory: "/a", lastOutput: 20)]
        XCTAssertEqual(TabBarOrder.apply(mode: .workingDirectory, tabs: tabs, sort: .lastOutput).order, [1, 2, 0])
        XCTAssertEqual(TabBarOrder.apply(mode: .workingDirectory, tabs: tabs, sort: .lastOutput, reversed: true).order,
                       [0, 2, 1])
    }

    // With no grouping, the bar shows the window's tab groups, so a sort
    // works within each run of tabs that share a group, and every run keeps
    // its place.
    func testWithNoGroupingTheSortWorksWithinEachRunOfTheWindowsGroups() {
        // Runs: [0 1] in G, [2 3] ungrouped, [4 5] in H, [6] ungrouped.
        let result = TabBarOrder.apply(mode: .manual,
                                       tabs: [tab(group: "G", title: "d"), tab(group: "G", title: "b"),
                                              tab(title: "c"), tab(title: "a"),
                                              tab(group: "H", title: "f"), tab(group: "H", title: "e"),
                                              tab(title: "0")],
                                       sort: .name)
        XCTAssertEqual(result.order, [1, 0, 3, 2, 5, 4, 6])
        XCTAssertTrue(result.sections.isEmpty, "the bar shows the groups, not sections")
        XCTAssertTrue(result.sectionIdentifiers.allSatisfy { $0 is NSNull })
    }

    func testWithNoGroupingPinnedTabsStayFirstAndUnsorted() {
        let result = TabBarOrder.apply(mode: .manual,
                                       tabs: [tab(pinned: true, title: "z"), tab(pinned: true, title: "y"),
                                              tab(title: "b"), tab(title: "a")],
                                       sort: .name)
        XCTAssertEqual(result.order, [0, 1, 3, 2])
    }

    func testWithNoGroupingAndNoSortTheOrderIsTheWindows() {
        let result = TabBarOrder.apply(mode: .manual,
                                       tabs: [tab(title: "b"), tab(title: "a")])
        XCTAssertEqual(result.order, [0, 1])
    }

    // A move across a group would put the tab in another run, where the sort
    // would show it somewhere else.
    func testWithNoGroupingASortedMoveStaysInItsRun() {
        // Runs: [0] ungrouped, [1] in G, [2 3] ungrouped. All tie.
        let result = TabBarOrder.apply(mode: .manual,
                                       tabs: [tab(title: "a"), tab(group: "G", title: "a"),
                                              tab(title: "a"), tab(title: "a")],
                                       sort: .name)
        XCTAssertNil(move(result, 0, by: 1), "alone in its run")
        XCTAssertEqual(move(result, 2, by: 1), [0, 1, 3, 2])
    }

    func testPinnedTabsStayFirstAndUnsorted() {
        let result = TabBarOrder.apply(mode: .status,
                                       tabs: [tab(title: "c"), tab(pinned: true, title: "z"),
                                              tab(pinned: true, title: "y"), tab(title: "a")],
                                       sort: .name,
                                       statusPatterns: StatusPrioritySettings.defaultPatterns)
        XCTAssertEqual(result.order, [1, 2, 3, 0])
    }

    // Pinned tabs aren't sorted, so the sort can't undo a move among them.
    func testPinnedTabsMoveAmongThemselvesWhenSorted() {
        let result = TabBarOrder.apply(mode: .status,
                                       tabs: [tab(pinned: true, title: "alpha"), tab(title: "c"),
                                              tab(pinned: true, title: "beta")],
                                       sort: .name,
                                       statusPatterns: StatusPrioritySettings.defaultPatterns)
        XCTAssertEqual(move(result, 2, by: -1), [2, 1, 0])
    }

    // A move past a tab the sort puts elsewhere would be undone at once.
    func testASortedMoveTradesOnlyWithTabsTheSortCantTellApart() {
        let patterns = StatusPrioritySettings.defaultPatterns
        let distinct = TabBarOrder.apply(mode: .status, tabs: [tab(0, title: "a"), tab(0, title: "b")],
                                         sort: .name, statusPatterns: patterns)
        XCTAssertNil(move(distinct, 0, by: 1))
        let same = TabBarOrder.apply(mode: .status, tabs: [tab(0, title: "a"), tab(0, title: "a")],
                                     sort: .name, statusPatterns: patterns)
        XCTAssertEqual(move(same, 0, by: 1), [1, 0])
    }

    // MARK: - More sorts

    func testRecentlyUsedPutsTheMostRecentFirst() {
        let tabs = [tab(lastUsed: 2), tab(lastUsed: 0), tab(lastUsed: 9)]
        XCTAssertEqual(TabBarOrder.apply(mode: .workingDirectory, tabs: tabs, sort: .recentlyUsed).order, [2, 0, 1])
        XCTAssertEqual(TabBarOrder.apply(mode: .workingDirectory, tabs: tabs, sort: .recentlyUsed, reversed: true).order,
                       [1, 0, 2])
    }

    func testUnreadFirstKeepsManualOrderAmongEach() {
        let tabs = [tab(), tab(unread: true), tab(), tab(unread: true)]
        XCTAssertEqual(TabBarOrder.apply(mode: .workingDirectory, tabs: tabs, sort: .unread).order, [1, 3, 0, 2])
    }

    // MARK: - Next and previous

    func testNextAndPreviousGoByWhatTheBarShows() {
        let order = [2, 0, 3, 1]
        let visible = [false, true, true, true]
        XCTAssertEqual(TabBarOrder.adjacentVisibleIndex(order: order, visible: visible, selectedIndex: 2, offset: 1), 3,
                       "0 is hidden")
        XCTAssertEqual(TabBarOrder.adjacentVisibleIndex(order: order, visible: visible, selectedIndex: 1, offset: 1), 2,
                       "wraps around")
        XCTAssertEqual(TabBarOrder.adjacentVisibleIndex(order: order, visible: visible, selectedIndex: 2, offset: -1), 1)
    }

    // MARK: - The order button

    // Squeezing the bar and widening it again must not leave the field
    // under the button.
    func testTheFieldStaysBesideTheButtonsAfterTheBarIsSqueezed() {
        let controller = TabBarSearchController()
        let view = controller.accessoryView
        view.setFrameSize(NSSize(width: 10, height: view.frame.height))
        view.setFrameSize(NSSize(width: 200, height: view.frame.height))
        XCTAssertLessThanOrEqual(controller.searchField.frame.maxX, controller.newTabButton.frame.minX)
        XCTAssertLessThanOrEqual(controller.newTabButton.frame.maxX, controller.orderButton.frame.minX)
        XCTAssertLessThanOrEqual(controller.orderButton.frame.maxX, controller.sortButton.frame.minX)
        XCTAssertEqual(controller.sortButton.frame.maxX, 200)
        XCTAssertGreaterThan(controller.searchField.frame.width, 120)
    }

    // The ink of a 10pt-wide image that is painted only in its left 6pt
    // ends 4pt from its right edge.
    func testTrailingInkInsetFindsWhereTheInkEnds() {
        let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { _ in
            NSColor.black.setFill()
            NSRect(x: 0, y: 2, width: 6, height: 6).fill()
            return true
        }
        XCTAssertEqual(TabBarSearchController.trailingInkInset(of: image), 4, accuracy: 0.25)
    }

    // A tab bar lines up the field's bezel and the sort glyph, which lie
    // inside the buttons' frames, rather than the view's frame.
    func testTheViewsAlignmentRectIsItsContent() {
        let view = TabBarSearchController().accessoryView
        XCTAssertEqual(view.alignmentRectInsets.left, -1)
        XCTAssertGreaterThan(view.alignmentRectInsets.right, 0)
        XCTAssertLessThan(view.alignmentRectInsets.right, 11, "inside the 22pt button")
    }

    func testTheNewTabButtonReportsAClick() {
        let controller = TabBarSearchController()
        var clicks = 0
        controller.newTab = { clicks += 1 }
        controller.newTabButton.performClick(nil)
        XCTAssertEqual(clicks, 1)
    }

    private func pick(_ sort: TabBarSortMode, in controller: TabBarSearchController) {
        let menu = controller.sortMenu
        menu.performActionForItem(at: menu.indexOfItem(withTag: sort.rawValue))
    }

    // Picking the sort that's shown again reverses it, and again restores it.
    func testPickingTheSortAgainReversesIt() {
        let controller = TabBarSearchController()
        var reports = [String]()
        controller.sortDidChange = { reports.append("\($0.rawValue)\($1 ? "r" : "")") }
        pick(.name, in: controller)
        pick(.name, in: controller)
        XCTAssertTrue(controller.reversed)
        pick(.name, in: controller)
        XCTAssertFalse(controller.reversed)
        XCTAssertEqual(reports, ["1", "1r", "1"])
    }

    // A newly picked sort starts in its usual direction.
    func testPickingAnotherSortStartsUnreversed() {
        let controller = TabBarSearchController()
        pick(.name, in: controller)
        pick(.name, in: controller)
        pick(.created, in: controller)
        XCTAssertEqual(controller.sort, .created)
        XCTAssertFalse(controller.reversed)
    }

    func testPickingManualAfterASortGoesBackToManual() {
        let controller = TabBarSearchController()
        var reports = [TabBarSortMode]()
        controller.sortDidChange = { sort, _ in reports.append(sort) }
        pick(.name, in: controller)
        pick(.manual, in: controller)
        XCTAssertEqual(controller.sort, .manual)
        XCTAssertEqual(reports, [.name, .manual])
    }

    func testPickingManualAgainChangesNothing() {
        let controller = TabBarSearchController()
        var reports = 0
        controller.sortDidChange = { _, _ in reports += 1 }
        pick(.manual, in: controller)
        XCTAssertEqual(reports, 0)
        XCTAssertFalse(controller.reversed)
    }

    // With no grouping, the sort works within each tab group.
    func testTheSortButtonIsOnInEveryGrouping() {
        let controller = TabBarSearchController()
        XCTAssertTrue(controller.sortButton.isEnabled)
        controller.order = .status
        XCTAssertTrue(controller.sortButton.isEnabled)
    }
}
