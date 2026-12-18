//
//  TabBarOrderMatrixTests.swift
//  ModernTests
//
//  Every grouping, sort, and direction of a vertical tab bar, over many
//  generated sets of tabs, checked against rules that must always hold: the
//  order is a permutation, pinned tabs lead in manual order, each section is
//  one run, sections keep their order whatever the sort, tabs within a
//  section follow the sort the menu describes with ties in manual order, and
//  Move Tab shows as one step among the tabs it can trade with.
//

import XCTest
@testable import iTerm2SharedARC

final class TabBarOrderMatrixTests: XCTestCase {
    private let modes: [TabBarOrderMode] = [.manual, .status, .workingDirectory]
    private let sorts: [TabBarSortMode] = [.manual, .name, .created, .lastOutput,
                                           .recentlyUsed, .unread]
    private let now: TimeInterval = 1_000_000
    private let patterns = ["wait", "done", "error", "work", "idle"]

    // Deterministic, so a failure names a seed that reproduces it.
    private struct Generator {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
        mutating func pick<T>(_ values: [T]) -> T {
            return values[next(values.count)]
        }
    }

    // Small pools, so ties and shared sections are common.
    private func makeTabs(seed: UInt64, count: Int) -> [TabBarOrderTab] {
        var g = Generator(state: seed)
        let titles = ["a", "B", "b", "tab 2", "tab 10", "Ångström", "émile", "", "zsh", "Zsh", "file02", "file2"]
        let directories: [String?] = [nil, "/tmp/one", "/tmp/two", "/Users/x/src", "/tmp/one/deeper"]
        let outputAges: [TimeInterval] = [10, 30, 300, 3000, 30000, 300000]
        return (0..<count).map { _ in
            let groups: [String?] = [nil, nil, "G1", "G2"]
            return TabBarOrderTab(pinned: g.next(6) == 0,
                                  statusPriority: g.pick([0, 1, 2, Int.max]),
                                  snoozed: g.next(8) == 0,
                                  directory: g.pick(directories),
                                  group: g.pick(groups),
                                  title: g.pick(titles),
                                  created: TimeInterval(g.next(4)),
                                  lastOutput: now - g.pick(outputAges),
                                  lastUsed: g.next(4),
                                  unread: g.next(2) == 0)
        }
    }

    // How the menu describes each sort, written here from that description
    // rather than taken from the code under test.
    private func expected(_ lhs: TabBarOrderTab, _ rhs: TabBarOrderTab, _ sort: TabBarSortMode) -> ComparisonResult {
        func cmp<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
            return a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
        }
        switch sort {
        case .manual: return .orderedSame
        case .name: return lhs.title.localizedStandardCompare(rhs.title)  // A to Z
        case .created: return cmp(lhs.created, rhs.created)  // oldest first
        case .lastOutput: return cmp(rhs.lastOutput, lhs.lastOutput)  // most recent first
        case .recentlyUsed: return cmp(rhs.lastUsed, lhs.lastUsed)  // most recent first
        case .unread: return cmp(rhs.unread ? 1 : 0, lhs.unread ? 1 : 0)  // unread first
        }
    }

    private func apply(_ mode: TabBarOrderMode, _ tabs: [TabBarOrderTab],
                       _ sort: TabBarSortMode, _ reversed: Bool) -> TabBarOrderResult {
        return TabBarOrder.apply(mode: mode, tabs: tabs, sort: sort, reversed: reversed,
                                 statusPatterns: patterns)
    }

    private func sectionOf(_ result: TabBarOrderResult, _ i: Int) -> String? {
        return result.sectionIdentifiers[i] as? String
    }

    private let seeds: [UInt64] = Array(1...400)

    func testEveryCombinationKeepsTheRules() {
        var combinations = 0
        for seed in seeds {
            let tabs = makeTabs(seed: seed, count: Int(seed % 9) + 1)
            let pinned = tabs.indices.filter { tabs[$0].pinned }
            for mode in modes {
                let unsorted = apply(mode, tabs, .manual, false)
                for sort in sorts {
                    for reversed in [false, true] {
                        combinations += 1
                        let where_ = "seed \(seed), mode \(mode.rawValue), sort \(sort.rawValue), reversed \(reversed)"
                        let result = apply(mode, tabs, sort, reversed)

                        XCTAssertEqual(result.order.sorted(), Array(tabs.indices), "permutation: \(where_)")
                        XCTAssertEqual(result.sectionIdentifiers.count, tabs.count, where_)
                        XCTAssertEqual(result.moveKeys.count, tabs.count, where_)

                        if mode == .manual {
                            // Runs of tabs that share a group (pinned tabs
                            // apart) keep their places in window order; the
                            // sort works within each.
                            XCTAssertEqual(unsorted.order, Array(tabs.indices), "unsorted is the window's: \(where_)")
                            func runKey(_ i: Int) -> String {
                                return tabs[i].pinned ? "pinned" : "unpinned:\(tabs[i].group ?? "")"
                            }
                            for position in tabs.indices {
                                XCTAssertEqual(runKey(result.order[position]), runKey(position),
                                               "runs keep their places: \(where_)")
                            }
                            // Positions next to each other in one run.
                            for position in tabs.indices.dropLast() where runKey(position) == runKey(position + 1) {
                                let a = result.order[position]
                                let b = result.order[position + 1]
                                if tabs[a].pinned {
                                    XCTAssertLessThan(a, b, "pinned tabs aren't sorted: \(where_)")
                                    continue
                                }
                                switch expected(tabs[a], tabs[b], sort) {
                                case .orderedSame:
                                    XCTAssertLessThan(a, b, "tie keeps manual order: \(where_)")
                                case .orderedAscending:
                                    XCTAssertFalse(reversed, "\(a) before \(b) only if not reversed: \(where_)")
                                case .orderedDescending:
                                    XCTAssertTrue(reversed, "\(a) before \(b) only if reversed: \(where_)")
                                }
                            }
                            continue
                        }

                        XCTAssertEqual(Array(result.order.prefix(pinned.count)), pinned,
                                       "pinned first, in manual order: \(where_)")
                        let body = Array(result.order.dropFirst(pinned.count))

                        // Each section is one run, in the order of result.sections.
                        var runs = [String]()
                        for i in body {
                            let s = sectionOf(result, i) ?? "<none>"
                            if runs.last != s {
                                XCTAssertFalse(runs.contains(s), "section \(s) split: \(where_)")
                                runs.append(s)
                            }
                        }
                        XCTAssertEqual(runs, result.sections.map(\.identifier), "sections in order: \(where_)")
                        XCTAssertEqual(runs, unsorted.sections.map(\.identifier),
                                       "sorting doesn't reorder sections: \(where_)")
                        XCTAssertEqual(Set(result.sections.map(\.identifier)).count, result.sections.count,
                                       "no duplicate sections: \(where_)")

                        // Within a section, the sort as described, ties in manual order.
                        for (a, b) in zip(body, body.dropFirst()) where sectionOf(result, a) == sectionOf(result, b) {
                            // Unsorted, snoozed tabs keep the order of their status
                            // (testSnoozedTabsKeepTheirStatusOrderUnsorted).
                            if mode == .status && sort == .manual && tabs[a].snoozed && tabs[b].snoozed {
                                continue
                            }
                            switch expected(tabs[a], tabs[b], sort) {
                            case .orderedSame:
                                XCTAssertLessThan(a, b, "tie keeps manual order: \(where_)")
                            case .orderedAscending:
                                XCTAssertFalse(reversed, "\(a) before \(b) only if not reversed: \(where_)")
                            case .orderedDescending:
                                XCTAssertTrue(reversed, "\(a) before \(b) only if reversed: \(where_)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinations, seeds.count * modes.count * sorts.count * 2)
    }

    // The bar shows a move as one step: the tabs the moved one can trade with
    // change places among themselves and nothing else moves.
    func testEveryMoveShowsAsOneStep() {
        for seed in seeds {
            let tabs = makeTabs(seed: seed, count: Int(seed % 7) + 2)
            for mode in modes {
                for sort in sorts {
                    for reversed in [false, true] {
                        let result = apply(mode, tabs, sort, reversed)
                        for selected in tabs.indices {
                            for offset in [-1, 1] {
                                let where_ = "seed \(seed), mode \(mode.rawValue), sort \(sort.rawValue), reversed \(reversed), tab \(selected), offset \(offset)"
                                let visible = Array(repeating: true, count: tabs.count)
                                guard let newOrder = TabBarOrder.moveOrder(result: result,
                                                                           visible: visible,
                                                                           selectedIndex: selected,
                                                                           offset: offset) else {
                                    continue
                                }
                                XCTAssertEqual(newOrder.sorted(), Array(tabs.indices), "permutation: \(where_)")
                                let moved = newOrder.map { tabs[$0] }
                                let after = apply(mode, moved, sort, reversed).order.map { newOrder[$0] }
                                let before = result.order
                                let key = result.moveKeys[selected]
                                // Tabs it can't trade with stay where they were shown.
                                for (position, tab) in before.enumerated() where result.moveKeys[tab] != key {
                                    XCTAssertEqual(after[position], tab, "\(tab) stays put: \(where_)")
                                }
                                // Among its peers, it took one step, or wrapped.
                                let peersBefore = before.filter { result.moveKeys[$0] == key }
                                let peersAfter = after.filter { result.moveKeys[$0] == key }
                                let from = peersBefore.firstIndex(of: selected)!
                                let to = peersAfter.firstIndex(of: selected)!
                                let n = peersBefore.count
                                if offset > 0 {
                                    XCTAssertEqual(to, from + 1 < n ? from + 1 : 0, "one step down: \(where_)")
                                } else {
                                    XCTAssertEqual(to, from > 0 ? from - 1 : n - 1, "one step up: \(where_)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Snoozed tabs share one section, so a sort should order all of them,
    // whatever status each had before it was snoozed.
    func testTheSortOrdersTheWholeSnoozedSection() {
        func snoozed(_ title: String, priority: Int) -> TabBarOrderTab {
            return TabBarOrderTab(pinned: false, statusPriority: priority, snoozed: true, directory: nil,
                                  group: nil, title: title, created: 0, lastOutput: 0,
                                  lastUsed: 0, unread: false)
        }
        let tabs = [snoozed("b", priority: 0), snoozed("a", priority: 1)]
        let result = apply(.status, tabs, .name, false)
        XCTAssertEqual(result.sections.count, 1, "precondition: one Snoozed section")
        XCTAssertEqual(result.order, [1, 0], "a before b")
    }

    // With the Manual sort, snoozed tabs keep the order of their status, and
    // only tabs with the same status trade places.
    func testSnoozedTabsKeepTheirStatusOrderUnsorted() {
        func snoozed(_ title: String, priority: Int) -> TabBarOrderTab {
            return TabBarOrderTab(pinned: false, statusPriority: priority, snoozed: true, directory: nil,
                                  group: nil, title: title, created: 0, lastOutput: 0,
                                  lastUsed: 0, unread: false)
        }
        let tabs = [snoozed("a", priority: 1), snoozed("b", priority: 0), snoozed("c", priority: 1)]
        let unsorted = apply(.status, tabs, .manual, false)
        XCTAssertEqual(unsorted.order, [1, 0, 2])
        XCTAssertNotEqual(unsorted.moveKeys[0], unsorted.moveKeys[1])
        XCTAssertEqual(unsorted.moveKeys[0], unsorted.moveKeys[2])
        let byName = apply(.status, tabs, .name, false)
        XCTAssertEqual(byName.order, [0, 1, 2])
    }
}
