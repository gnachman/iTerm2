//
//  TabBarOrderController.swift
//  iTerm2SharedARC
//
//  A window's tab bar order (see TabBarOrder) and what it needs to keep it
//  current and steady:
//
//  - While the pointer holds the bar (it's over the bar and moved recently;
//    see PSMTabBarControl.pointerIsHoldingTabs), tabs keep the places they
//    were last shown in, so nothing moves under it. The window asks with
//    useSnapshot.
//  - Most of what orders depend on, such as directories, titles, and
//    output, changes without telling anyone, so while the order depends on
//    any of them a timer checks for changes.
//  - Selecting a tab can change its place, as under Recently Used or Unread
//    First, so after a selection tabs keep their places too, until
//    selections stop for a moment. Otherwise stepping through tabs would go
//    back and forth as each selected tab moved.
//  - The bar may not hear the pointer leave, so while changes wait for it a
//    timer checks whether it's gone or stopped moving.
//

import Foundation

/// What a tab is now, as the window sees it.
@objc(iTermTabBarOrderLiveTab)
final class TabBarOrderLiveTab: NSObject {
    let key: Int
    let tab: TabBarOrderTab

    @objc init(key: Int, tab: TabBarOrderTab) {
        self.key = key
        self.tab = tab
    }
}

@objc(iTermTabBarOrderController)
final class TabBarOrderController: NSObject {
    /// How often to check for changes while the order depends on something
    /// that changes without telling anyone.
    static let pollInterval: TimeInterval = 0.5

    @objc var mode = TabBarOrderMode.manual {
        didSet {
            guard mode != oldValue else {
                return
            }
            DLog("Tab bar order mode \(oldValue.rawValue) -> \(mode.rawValue)")
            snapshot.removeAll()
            heldBackByPointer = false
            updateTimer()
        }
    }

    /// How tabs are sorted within each section.
    @objc var sort = TabBarSortMode.manual {
        didSet {
            guard sort != oldValue else {
                return
            }
            DLog("Tab bar sort \(oldValue.rawValue) -> \(sort.rawValue)")
            snapshot.removeAll()
            heldBackByPointer = false
            updateTimer()
        }
    }

    /// Whether the sort is reversed.
    @objc var reversed = false {
        didSet {
            guard reversed != oldValue else {
                return
            }
            DLog("Tab bar sort reversed \(oldValue) -> \(reversed)")
            snapshot.removeAll()
            heldBackByPointer = false
        }
    }

    /// Whether the order can differ from the window's: it groups tabs, or
    /// sorts them.
    @objc var reordersTabs: Bool {
        return mode != .manual || sort != .manual
    }

    /// Whether sections take the place of the window's tab groups.
    @objc var hidesTabGroups: Bool {
        return mode != .manual
    }

    /// Called when what the bar shows may need to change. The window then
    /// asks for the order again.
    @objc var needsUpdate: (() -> Void)?
    /// Gives the window's tabs as they are now, in manual order.
    @objc var liveTabs: (() -> [TabBarOrderLiveTab])?
    /// Whether the pointer is over the bar and moved recently.
    @objc var pointerIsHolding: (() -> Bool)?
    /// Whether the bar shows the order now. Polling is skipped otherwise.
    @objc var isActive: (() -> Bool)?

    private var snapshot = [Int: TabBarOrderTab]()
    /// What was last applied, to tell whether a check found a change.
    private var lastApplied: (order: [Int], sections: [String], membership: [String])?
    private var heldBackByPointer = false {
        didSet {
            updatePointerTimer()
        }
    }
    private var timer: Timer?
    /// While changes wait for the pointer, checks whether it's gone, in case
    /// the bar doesn't hear it leave.
    private var pointerTimer: Timer?
    /// Ends the hold that follows a selection.
    private var selectionHoldTimer: Timer?

    /// How long after a selection tabs keep their places. Tests lengthen it
    /// and end the hold themselves.
    @objc static var selectionHoldDuration: TimeInterval = 1

    deinit {
        timer?.invalidate()
        pointerTimer?.invalidate()
        selectionHoldTimer?.invalidate()
    }

    /// Whether tabs should keep their places: the pointer holds the bar, or
    /// a tab was just selected.
    private var isHeld: Bool {
        return isHoldingForSelection || (pointerIsHolding?() ?? false)
    }

    /// The order for these tabs. With `useSnapshot`, tabs keep the inputs
    /// they were last applied with (pinned state is always current). With
    /// `store`, as when applying to the bar, the inputs used are remembered;
    /// with both, if what tabs are now would show differently, that change
    /// waits for the pointer to leave.
    @objc(resultForTabs:useSnapshot:store:)
    func result(for tabs: [TabBarOrderLiveTab], useSnapshot: Bool, store: Bool) -> TabBarOrderResult {
        var differsFromSnapshot = false
        var liveTabs = [TabBarOrderTab]()
        let orderTabs = tabs.map { live -> TabBarOrderTab in
            let tab = live.tab
            liveTabs.append(tab)
            if useSnapshot, let held = snapshot[live.key] {
                if held.placementDiffers(from: tab) {
                    differsFromSnapshot = true
                }
                return held.with(pinned: tab.pinned, group: tab.group)
            }
            if store {
                snapshot[live.key] = tab
            }
            return tab
        }
        if store {
            let keys = Set(tabs.map(\.key))
            snapshot = snapshot.filter { keys.contains($0.key) }
        }
        let result = TabBarOrder.apply(mode: mode, tabs: orderTabs, sort: sort, reversed: reversed)
        if store && differsFromSnapshot && !heldBackByPointer {
            let now = Self.summary(of: TabBarOrder.apply(mode: mode, tabs: liveTabs, sort: sort, reversed: reversed))
            let shown = Self.summary(of: result)
            if now.order != shown.order || now.sections != shown.sections || now.membership != shown.membership {
                // Shown as it was, so the change waits for the pointer to
                // leave rather than being lost.
                DLog("Applied the tab order under the pointer with a change waiting")
                heldBackByPointer = true
            }
        }
        if store {
            lastApplied = Self.summary(of: result)
            if !useSnapshot {
                heldBackByPointer = false
            }
        }
        return result
    }

    /// The bar stopped showing the order.
    @objc func forgetApplied() {
        lastApplied = nil
        // Nothing was frozen while it wasn't shown, so start from what tabs
        // are when it shows again.
        snapshot.removeAll()
        heldBackByPointer = false
    }

    /// Something a tab's place depends on changed, such as its status.
    @objc func inputsDidChange() {
        guard reordersTabs else {
            return
        }
        if isHeld {
            DLog("Tab order inputs changed with the bar held; wait for the hold to end")
            heldBackByPointer = true
            return
        }
        // The pointer may have gone without an exit; don't wait for one.
        heldBackByPointer = false
        needsUpdate?()
    }

    /// The status priority list changed. Held priorities are indices into
    /// the old list and would show under the wrong headings, so drop them
    /// and show tabs as they are now. The list is edited in Settings, so
    /// this doesn't wait for the pointer.
    @objc func statusPrioritiesDidChange() {
        guard mode == .status else {
            return
        }
        DLog("Status priorities changed; drop the snapshot and update")
        snapshot.removeAll()
        heldBackByPointer = false
        needsUpdate?()
    }

    /// The pointer left the bar or stopped moving over it, or may have
    /// without saying so, or a selection's hold ended.
    @objc func applyChangesHeldBackByPointer() {
        guard heldBackByPointer, !isHeld else {
            return
        }
        DLog("Apply tab order changes that waited for the hold to end")
        heldBackByPointer = false
        needsUpdate?()
    }

    /// Whether a recent selection holds tabs in their places. Readers should
    /// go by the snapshot.
    @objc var isHoldingForSelection: Bool {
        return selectionHoldTimer != nil
    }

    /// A tab was selected. Tabs keep their places until selections stop for
    /// selectionHoldDuration.
    @objc func holdForSelection() {
        selectionHoldTimer?.invalidate()
        let timer = Timer(timeInterval: Self.selectionHoldDuration, repeats: false) { [weak self] _ in
            self?.releaseSelectionHold()
        }
        RunLoop.main.add(timer, forMode: .common)
        selectionHoldTimer = timer
    }

    /// Ends a selection's hold and applies what changed during it.
    @objc func releaseSelectionHold() {
        guard selectionHoldTimer != nil else {
            return
        }
        DLog("The selection hold on the tab order ended")
        selectionHoldTimer?.invalidate()
        selectionHoldTimer = nil
        applyChangesHeldBackByPointer()
    }

    /// Whether changes are waiting for the pointer to leave, so readers
    /// should go by the snapshot.
    @objc var isHoldingBack: Bool {
        return heldBackByPointer
    }

    private func updatePointerTimer() {
        if heldBackByPointer {
            guard pointerTimer == nil else {
                return
            }
            let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
                self?.applyChangesHeldBackByPointer()
            }
            timer.tolerance = Self.pollInterval / 2
            RunLoop.main.add(timer, forMode: .common)
            pointerTimer = timer
        } else {
            pointerTimer?.invalidate()
            pointerTimer = nil
        }
    }

    /// Whether the order depends on something that changes without telling
    /// anyone. Status changes and creation times are the only inputs that
    /// don't need checking.
    private var needsPolling: Bool {
        switch mode {
        case .workingDirectory:
            return true
        case .manual, .status:
            return sort != .manual && sort != .created
        }
    }

    private func updateTimer() {
        if needsPolling {
            guard timer == nil else {
                return
            }
            let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
                self?.poll()
            }
            timer.tolerance = Self.pollInterval / 2
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Checks whether the order would change, and asks for an update if so.
    @objc func poll() {
        guard reordersTabs, isActive?() ?? true, let tabs = liveTabs?() else {
            return
        }
        let candidate = Self.summary(of: self.result(for: tabs, useSnapshot: false, store: false))
        if let lastApplied,
           lastApplied.order == candidate.order,
           lastApplied.sections == candidate.sections,
           lastApplied.membership == candidate.membership {
            return
        }
        inputsDidChange()
    }

    /// What tells whether the bar would show something different.
    private static func summary(of result: TabBarOrderResult) -> (order: [Int], sections: [String], membership: [String]) {
        return (result.order,
                result.sections.map(\.identifier),
                result.sectionIdentifiers.map { $0 as? String ?? "" })
    }
}
