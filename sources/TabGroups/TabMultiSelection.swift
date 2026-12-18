//
//  TabMultiSelection.swift
//  iTerm2SharedARC
//
//  The tab bar's multiple selection: the tabs selected by Shift- and
//  Cmd-clicking, plus what is needed to undo the last Cmd-click when it turns
//  out to be the first click of a double-click. PSMTabBarControl owns one and
//  decides which tabs are in view; this holds the members and applies the
//  rules in TabMultiSelectionToggle.
//

import Foundation

@objc(iTermTabMultiSelection)
final class TabMultiSelection: NSObject {
    /// The selected tabs, held weakly and in no order. Bar order comes from the
    /// bar.
    private var members = NSHashTable<NSObject>.weakObjects()

    /// The tab the last Cmd-click toggled, and the members before it did, so
    /// the second click of a Cmd-double-click can put them back.
    private weak var toggledItem: NSObject?
    private var membersBeforeToggle: NSHashTable<NSObject>?

    /// How many tabs are selected, in view or not.
    @objc var count: Int {
        return members.count
    }

    @objc(containsItem:)
    func contains(_ item: NSObject) -> Bool {
        return members.contains(item)
    }

    @objc(removeItem:)
    func remove(_ item: NSObject) {
        members.remove(item)
    }

    @objc
    func removeAll() {
        members.removeAllObjects()
    }

    /// Makes `items` the selection.
    @objc(replaceWithItems:)
    func replace(with items: [NSObject]) {
        members.removeAllObjects()
        for item in items {
            members.add(item)
        }
    }

    /// Applies a Cmd-click on `clicked` (see TabMultiSelectionToggle for the
    /// rules) and remembers the selection from before it for
    /// undoToggle(of:). Returns false if the click changes nothing.
    ///
    /// - Parameters:
    ///   - clicked: The Cmd-clicked tab.
    ///   - barOrder: The tabs that can be selected, in bar order.
    ///   - shown: The selected tabs in view, in bar order, or empty when fewer
    ///     than two are in view.
    ///   - active: The active tab, if any.
    @objc(toggleItem:barOrder:shown:active:)
    func toggle(_ clicked: NSObject,
                barOrder: [NSObject],
                shown: [NSObject],
                active: NSObject?) -> Bool {
        guard var selection = TabMultiSelectionToggle.selection(afterToggling: clicked,
                                                                barOrder: barOrder,
                                                                selection: shown,
                                                                active: active) else {
            return false
        }
        if !shown.isEmpty && !selection.isEmpty {
            // The selection lasts, so tabs in it that are out of view (in the
            // overflow menu) stay in it and are selected again when they are
            // back.
            for item in members.allObjects where !shown.contains(where: { $0 === item }) &&
                                                 !selection.contains(where: { $0 === item }) {
                selection.append(item)
            }
        }
        toggledItem = clicked
        let before = NSHashTable<NSObject>.weakObjects()
        for item in members.allObjects {
            before.add(item)
        }
        membersBeforeToggle = before
        replace(with: selection)
        return true
    }

    /// Forgets the last Cmd-click, so a later double-click doesn't undo it.
    @objc
    func forgetToggle() {
        toggledItem = nil
        membersBeforeToggle = nil
    }

    /// Puts the selection back as it was before the last Cmd-click toggled
    /// `item`. Does nothing and returns false if that click toggled another
    /// tab, or there was none.
    @objc(undoToggleOfItem:)
    func undoToggle(of item: NSObject) -> Bool {
        guard toggledItem === item, let before = membersBeforeToggle else {
            return false
        }
        forgetToggle()
        members = before
        return true
    }
}
