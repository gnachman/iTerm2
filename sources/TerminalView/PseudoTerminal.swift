//
//  PseudoTerminal.swift
//  iTerm2
//
//  Created by George Nachman on 7/28/25.
//

import ColorPicker

@objc
extension PseudoTerminal {
    // A floating hotkey window may cover the Dock, but AppKit's usual constraint keeps windows out
    // of it: a floating Left or Right of Screen window ended above a bottom Dock, and moved down when
    // a drag recomputed its height percentage from the trimmed height. A floating window of any type
    // is kept in the screen's visibleFrame plus the Dock instead, the area
    // -screenFrameForEdgeSpanningWindows: lays edge windows out in. The top edge stays where AppKit
    // puts it, which reaches the top of the screen when the menu bar hides automatically. This runs
    // often, as during a live resize, so it doesn't call -screenFrameForEdgeSpanningWindows:, which
    // asks the window server whether the menu bar is showing and logs. Every other window gets
    // AppKit's constraint.
    //
    // AppKit passes no screen when it orders a window in. Given none, it still trims the window to
    // its own screen's visibleFrame (seen on macOS 27), so this does the same.
    @objc(constrainFrame:toScreen:appKitConstraint:)
    func constrainFrame(_ frame: NSRect,
                        toScreen screen: NSScreen?,
                        appKitConstraint: () -> NSRect) -> NSRect {
        guard isFloatingHotKeyWindow(),
              !anyFullScreen(),
              let screen = screen ?? window?.screen,
              let constrained = WindowSizeLimit.constrainedFrame(
                frame,
                toArea: screen.visibleFrame.union(screen.frameExceptMenuBar())) else {
            return appKitConstraint()
        }
        return constrained
    }

    // The largest size this window may be fitted to: all displays together, widened to cover
    // whatever the window's own screen lets this window use. See WindowSizeLimit.
    @objc var maxWindowSize: NSSize {
        let ownScreenUsableFrames: [NSRect] = if let screen = self.screen {
            [visibleFrame(forScreen: screen), screenFrameForEdgeSpanningWindows(screen)]
        } else {
            []
        }
        return WindowSizeLimit.maximumSize(windowType: windowType(),
                                           allScreensVisibleFrame: maxFrame(),
                                           ownScreenUsableFrames: ownScreenUsableFrames)
    }

    // Set the session's profile dictionary and initialize its screen and name. Sets the
    // window title to the session's name. If size is not nil then the session is initialized to fit
    // a view of that size; otherwise the size is derived from the existing window if there is already
    // an open tab, or its bookmark's preference if it's the first session in the window.
    @objc(setupSessionImpl:screenSize:withSize:)
    func setup(session: PTYSession,
               screenSize: NSSize,
               size: UnsafePointer<NSSize>?) {
        let existingViewSize = currentSession()?.view?.scrollview.documentVisibleRect.size
        let sessionSize = windowSizeHelper.sessionSize(
            profile: session.justProfile,
            existingViewSize: existingViewSize,
            desiredPointSize: size?.pointee,
            hasScrollbar: scrollbarShouldBeVisible(),
            scrollerStyle: scrollerStyle(),
            rightExtra: currentSession()?.desiredRightExtra() ?? 0.0,
            screenSize: screenSize)
        // Only seed the window’s desired size from a session’s profile when this is the
        // first session of a brand-new window (no existing tab to measure). Adding a tab
        // to an existing window must not re-seed desiredColumns/desiredRows from the new
        // tab’s profile: a later canonicalizeWindowFrame (e.g. triggered by a screen or
        // display-configuration change) reads those values and would resize the window to
        // the tab’s profile width instead of preserving the window’s own width. Issue 12917.
        if existingViewSize == nil {
            windowSizeHelper.updateDesiredSize(sessionSize.desiredSize)
        }
        if session.setScreenSize(sessionSize.pointSize,
                                 parent: self) {
            DLog("setupSession - call safelySetSessionSize")
            safelySetSessionSize(session,
                                 rows: sessionSize.gridSize.height,
                                 columns: sessionSize.gridSize.width)

            DLog("setupSession - call setPreferencesFromAddressBookEntry")
            session.setPreferencesFromAddressBookEntry(session.justProfile)
            session.loadInitialColorTableAndResetCursorGuide()
            session.screen.resetTimestamps()
        }
    }

    /// Whether -addTabAtAutomaticallyDeterminedLocation: puts a new tab at the
    /// end rather than after the current tab.
    @objc
    var newTabsOpenAtEnd: Bool {
        return iTermPreferences.bool(forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar) || currentTab() == nil
    }

    /// Where -addTabAtAutomaticallyDeterminedLocation: would put a new tab: at
    /// the end, or after the current tab, depending on settings.
    @objc
    var indexForNewTabAtAutomaticallyDeterminedLocation: Int32 {
        if newTabsOpenAtEnd {
            return numberOfTabs()
        }
        return Int32(index(of: currentTab())) + 1
    }

    /// The window index of the tab to select in place of the one at `index`
    /// when it leaves: the nearest one that `eligible` (one flag per tab, in
    /// window order) allows, going by the order the bar shows. It looks in the
    /// preferred direction first, then the other way, without wrapping, as the
    /// tab view does. NSNotFound if no tab is eligible. `shownOrder` overrides
    /// the bar's current order, for a caller that saved it before the bar
    /// re-sorted.
    @objc(replacementIndexForTabAtIndex:eligible:preferLeft:shownOrder:)
    func replacementIndex(forTabAt index: Int,
                          eligible: [Bool],
                          preferLeft: Bool,
                          shownOrder: [PTYTab]? = nil) -> Int {
        guard tabBarIsSorted() else {
            return TabBarSearch.replacementIndex(visible: eligible,
                                                 closingIndex: index,
                                                 preferLeft: preferLeft)
        }
        let tabs = self.tabs() ?? []
        let shown = shownOrder.map { Self.tabs(tabs, inDisplayOrder: $0) } ?? tabsInShortcutOrder()
        let order = shown.compactMap { tab in tabs.firstIndex { $0 === tab } }
        guard let position = order.firstIndex(of: index),
              order.allSatisfy({ eligible.indices.contains($0) }) else {
            return NSNotFound
        }
        let other = TabBarSearch.replacementIndex(visible: order.map { eligible[$0] },
                                                  closingIndex: position,
                                                  preferLeft: preferLeft)
        return other == NSNotFound ? NSNotFound : order[other]
    }
}

// MARK: - Tab Color Picker (ColorsMenuItemViewDelegate)

/// Holds mutable state for the tab color picker.
/// Stored as a property on PseudoTerminal (declared in PseudoTerminal.h).
@objc class TabColorPickerState: NSObject {
    var popover: CPKPopover?
    var debounceTimer: Timer?
    var pendingRecentColor: NSColor?
    /// The selected tabs the picker colors, held weakly so a picker left open
    /// doesn't keep closed tabs alive. Empty unless it was opened from the
    /// context menu of one of several selected tabs.
    private var tabViewItemBoxes: [WeakBox<NSTabViewItem>] = []

    /// Whether the picker was opened for several selected tabs, even if they
    /// have all closed since.
    var isForSelectedTabs: Bool {
        return !tabViewItemBoxes.isEmpty
    }

    /// Those of the selected tabs the picker colors that still exist.
    var tabViewItems: [NSTabViewItem] {
        get {
            return tabViewItemBoxes.compactMap { $0.value }
        }
        set {
            tabViewItemBoxes = newValue.map { WeakBox($0) }
        }
    }

    func invalidate() {
        debounceTimer?.invalidate()
        debounceTimer = nil
        pendingRecentColor = nil
        tabViewItemBoxes = []
        if NSColorPanel.sharedColorPanelExists {
            let panel = NSColorPanel.shared
            if panel.accessoryView?.identifier == kTabColorAccessoryViewID {
                panel.accessoryView = nil
                panel.setTarget(nil)
                panel.setAction(nil)
            }
        }
    }
}

/// Identifier used to recognize our accessory view in NSColorPanel.
private let kTabColorAccessoryViewID = NSUserInterfaceItemIdentifier("iTermTabColorAccessory")

/// Mirrors the kCPKUseSystemColorPicker constant from CPKControlsView.h (not public).
/// Must use UserDefaults.standard rather than iTermUserDefaults: ColorPicker
/// reads and writes this key against standardUserDefaults and has no awareness
/// of -suite, so a custom suite would desynchronize the two sides.
private let kUseSystemColorPickerKey = "kCPKUseSystemColorPicker"

extension PseudoTerminal: ColorsMenuItemViewDelegate {

    private var pickerState: TabColorPickerState {
        if let state = tabColorPickerState {
            return state
        }
        let state = TabColorPickerState()
        tabColorPickerState = state
        return state
    }

    // MARK: - ColorsMenuItemViewDelegate

    // What a color picker opened from a menu's swatch row should recolor: the
    // menu item's representedObject is a group id (group context menu) or an
    // NSTabViewItem (tab context menu). Pure so it can be unit tested.
    // An array of NSTabViewItems is the selected tabs, when the tab context
    // menu was opened on one of several.
    enum TabColorPickerTarget: Equatable {
        case group(String)
        case tab(NSTabViewItem)
        case tabs([NSTabViewItem])
    }

    static func colorPickerTarget(for item: NSMenuItem?) -> TabColorPickerTarget? {
        if let groupID = item?.representedObject as? String {
            return .group(groupID)
        }
        if let tabViewItem = item?.representedObject as? NSTabViewItem {
            return .tab(tabViewItem)
        }
        if let tabViewItems = item?.representedObject as? [NSTabViewItem], !tabViewItems.isEmpty {
            return .tabs(tabViewItems)
        }
        return nil
    }

    public func colorsMenuItemViewDidRequestColorPicker(_ view: ColorsMenuItemView!) {
        // Capture the picker's target from the menu item the swatch view lives
        // in, at the moment the picker opens. The pickers (popover and shared
        // NSColorPanel) outlive the menu, so binding the target when a menu was
        // merely built would leave a stale target behind: a panel opened for a
        // single tab would silently start recoloring whichever group's context
        // menu was opened (and dismissed untouched) last.
        setColorPickerTarget(PseudoTerminal.colorPickerTarget(for: view.enclosingMenuItem))
        if UserDefaults.standard.bool(forKey: kUseSystemColorPickerKey) {
            showSystemTabColorPicker()
        } else {
            showCustomTabColorPicker()
        }
    }

    /// Makes the color picker recolor `target`. nil leaves the target as it was.
    func setColorPickerTarget(_ target: TabColorPickerTarget?) {
        switch target {
        case .group(let groupID):
            tabGroupIDForColorPicker = groupID
            tabViewItemForColorPicker = tabs(inGroup: groupID).first?.tabViewItem
            pickerState.tabViewItems = []
        case .tab(let tabViewItem):
            tabGroupIDForColorPicker = nil
            tabViewItemForColorPicker = tabViewItem
            pickerState.tabViewItems = []
        case .tabs(let tabViewItems):
            // The picker shows, and opens next to, the first selected tab.
            tabGroupIDForColorPicker = nil
            tabViewItemForColorPicker = tabViewItems.first
            pickerState.tabViewItems = tabViewItems
        case nil:
            break
        }
    }

    // MARK: - Cleanup

    /// Called from ObjC dealloc to clean up color picker state.
    @objc func cleanUpTabColorPicker() {
        pickerState.invalidate()
    }

    // MARK: - Custom Picker (CPKPopover)

    private func showCustomTabColorPicker() {
        let tab = targetTab()
        let currentColor = tab?.activeSession?.tabColor ?? NSColor.gray
        guard let tabBar = tabBarControl() else { return }
        let anchorRect = rectOfTab(in: tabBar)

        let state = pickerState
        state.popover = CPKPopover.presentRelative(
            to: anchorRect,
            of: tabBar,
            preferredEdge: .maxY,
            initialColor: currentColor,
            colorSpace: NSColorSpace.it_default(),
            options: [],
            selectionDidChange: { [weak self] (color: NSColor?) in
                guard let self, let color else { return }
                self.applyTabColor(color)
                self.debounceRecentColorSave(color)
            },
            useSystemColorPicker: { [weak self] in
                guard let self else { return }
                self.pickerState.popover?.close()
                self.pickerState.popover = nil
                UserDefaults.standard.set(true, forKey: kUseSystemColorPickerKey)
                self.showSystemTabColorPicker()
            }
        )
    }

    // MARK: - System Picker (NSColorPanel)

    private func showSystemTabColorPicker() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false

        let tab = targetTab()
        if let currentColor = tab?.activeSession?.tabColor {
            panel.color = currentColor
        }

        panel.accessoryView = buildSystemPickerAccessoryView(panelWidth: panel.contentView?.bounds.width ?? 300)
        panel.setTarget(self)
        panel.setAction(#selector(tabColorPanelDidSelectColor(_:)))
        panel.orderFront(nil)
    }

    /// Builds the accessory view for NSColorPanel with a “Default Picker” button and recent color swatches.
    private func buildSystemPickerAccessoryView(panelWidth: CGFloat) -> NSView {
        let kBottomMargin: CGFloat = 8
        let kSectionSpacing: CGFloat = 12

        let container = NSView(frame: .zero)
        container.identifier = kTabColorAccessoryViewID

        var totalHeight: CGFloat = kBottomMargin

        // Recent tab colors row (placed at the bottom of the accessory view)
        let recentColors = iTermRecentTabColors.shared.recentColors
        if !recentColors.isEmpty {
            let swatchSize: CGFloat = 14
            let spacing: CGFloat = 2
            let hPadding: CGFloat = 12
            let vPadding: CGFloat = 6
            let labelHeight: CGFloat = 14

            // Swatches
            for (i, color) in recentColors.enumerated() {
                let x = hPadding + CGFloat(i) * (swatchSize + spacing)
                let swatch = NSButton(frame: NSMakeRect(x, totalHeight + vPadding, swatchSize, swatchSize))
                swatch.isBordered = false
                swatch.title = ""
                swatch.wantsLayer = true
                swatch.layer?.backgroundColor = color.cgColor
                swatch.layer?.cornerRadius = 3
                swatch.layer?.borderWidth = 1
                swatch.layer?.borderColor = NSColor.tertiaryLabelColor.cgColor
                swatch.tag = i
                swatch.target = self
                swatch.action = #selector(recentColorSwatchClicked(_:))
                container.addSubview(swatch)
            }

            // Label above swatches
            let label = NSTextField(labelWithString: String(localized: "PseudoTerminal.RecentTabColors", defaultValue: "Recent Tab Colors", comment: "Label above the recently used tab colors"))
            label.font = NSFont.systemFont(ofSize: 10, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.sizeToFit()
            let labelY = totalHeight + vPadding + swatchSize + 4
            label.frame = NSMakeRect(hPadding, labelY, label.frame.width, labelHeight)
            container.addSubview(label)

            totalHeight = labelY + labelHeight + vPadding
        }

        // “Default Picker” button above the recent colors
        let cpkBundle = Bundle(for: CPKPopover.self)
        let image = cpkBundle.image(forResource: "ActiveEscapeHatch")
        let buttonY = totalHeight + kSectionSpacing
        let button = NSButton(frame: NSMakeRect(0, buttonY, 0, 0))
        button.isBordered = false
        button.image = image
        button.title = String(localized: "PseudoTerminal.DefaultPicker", defaultValue: "Default Picker", comment: "Button to switch to the custom color picker")
        button.imagePosition = .imageAbove
        button.target = self
        button.action = #selector(switchToCustomPicker(_:))
        button.sizeToFit()
        container.addSubview(button)

        totalHeight = NSMaxY(button.frame) + kBottomMargin

        container.frame = NSMakeRect(0, 0, max(panelWidth, 300), totalHeight)
        container.autoresizingMask = .width
        return container
    }

    @objc private func switchToCustomPicker(_ sender: Any?) {
        UserDefaults.standard.set(false, forKey: kUseSystemColorPickerKey)
        NSColorPanel.shared.close()
        NSColorPanel.shared.accessoryView = nil
        showCustomTabColorPicker()
    }

    @objc private func recentColorSwatchClicked(_ sender: NSButton) {
        let recentColors = iTermRecentTabColors.shared.recentColors
        guard sender.tag < recentColors.count else { return }

        let color = recentColors[sender.tag]
        applyTabColor(color)
        iTermRecentTabColors.shared.addColor(color)
        NSColorPanel.shared.orderOut(nil)
    }

    @objc private func tabColorPanelDidSelectColor(_ panel: NSColorPanel) {
        let color = panel.color
        applyTabColor(color)
        debounceRecentColorSave(color)
    }

    // MARK: - Shared Helpers

    private func targetTab() -> PTYTab? {
        return (tabViewItemForColorPicker?.identifier as? PTYTab) ?? currentTab()
    }

    func applyTabColor(_ color: NSColor) {
        // When the picker was opened for a group (its members share one color),
        // apply to the whole group instead of a single tab.
        if let groupID = tabGroupIDForColorPicker, !groupID.isEmpty {
            setTabGroupColor(color, forGroupID: groupID)
            return
        }
        let targets: [PTYTab]
        if pickerState.isForSelectedTabs {
            let windowTabs = tabs() ?? []
            // Only the selected tabs still in this window. If none is left,
            // color nothing rather than a tab that wasn't selected.
            targets = pickerState.tabViewItems.compactMap { $0.identifier as? PTYTab }.filter { tab in
                windowTabs.contains { $0 === tab }
            }
        } else if let tab = targetTab() {
            targets = [tab]
        } else {
            return
        }
        for tab in targets {
            for session in tab.sessions() {
                session.tabColor = color
            }
        }
        updateTabColors()
    }

    private func debounceRecentColorSave(_ color: NSColor) {
        let state = pickerState
        state.debounceTimer?.invalidate()
        state.pendingRecentColor = color
        state.debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            guard let self else { return }
            let st = self.pickerState
            if let pending = st.pendingRecentColor {
                iTermRecentTabColors.shared.addColor(pending)
                st.pendingRecentColor = nil
                // Refresh the accessory view if the system picker is open.
                if NSColorPanel.sharedColorPanelExists,
                   NSColorPanel.shared.accessoryView?.identifier == kTabColorAccessoryViewID {
                    NSColorPanel.shared.accessoryView = self.buildSystemPickerAccessoryView(
                        panelWidth: NSColorPanel.shared.contentView?.bounds.width ?? 300)
                }
            }
            st.debounceTimer = nil
        }
    }

    /// Finds the frame of the target tab’s cell in the tab bar for popover anchoring.
    private func rectOfTab(in tabBar: PSMTabBarControl) -> NSRect {
        let targetItem = tabViewItemForColorPicker ?? currentTab()?.tabViewItem
        guard targetItem != nil else { return tabBar.bounds }

        // Scan across the tab bar to find the cell whose representedObject matches.
        let midY = tabBar.bounds.midY
        var probeX: CGFloat = 1
        while probeX < tabBar.bounds.width {
            var frame = NSRect.zero
            if let cell = tabBar.cell(for: NSMakePoint(probeX, midY),
                                      cellFrame: &frame) as? PSMTabBarCell {
                if cell.representedObject as AnyObject === targetItem {
                    return frame
                }
                // Skip past this cell to the next one.
                probeX = NSMaxX(frame) + 1
            } else {
                probeX += 20
            }
        }
        return tabBar.bounds
    }

    // MARK: - Pinned Tabs

    @objc func togglePinTab(_ sender: Any?) {
        if isSearchingTabBar() || tabBarHidesTabGroups() {
            // It would pin hidden group members, and a tab that matched by
            // its rich content could vanish. A bar with sections doesn't
            // show groups, so their tabs would jump to the top for no
            // visible reason. The menu item is disabled.
            return
        }
        var tab: PTYTab?
        if let menuItem = sender as? NSMenuItem,
           let tabViewItem = menuItem.representedObject as? NSTabViewItem {
            tab = tabViewItem.identifier as? PTYTab
        }
        if tab == nil {
            tab = currentTab()
        }
        guard let tab else {
            return
        }
        setPinned(!tab.isPinned, forTabAndItsGroup: tab)
    }

    /// Pins or unpins `tab`, and with it every tab of its top-level group, as
    /// Pin Tab does. Does nothing for a tmux tab.
    @objc(setPinned:forTabAndItsGroup:)
    func setPinned(_ newPinned: Bool, forTabAndItsGroup tab: PTYTab) {
        if tab.tmuxController() != nil {
            return
        }
        DLog("togglePinTab: tab=\(tab) newPinned=\(newPinned) group=\(tab.tabGroupID ?? "(none)")")
        // The block is the whole top-level group, sub-groups included.
        if let gid = tab.tabGroupTopLevelID, !gid.isEmpty {
            let members = tabs(inGroup: gid) ?? []
            DLog("togglePinTab: toggling group members \(members)")
            // Pin/unpin the whole group as a block so it stays entirely pinned or
            // entirely unpinned. Pinning only one member would strand it across
            // the pinned/unpinned boundary and split the group (non-contiguous).
            // Pinning is unavailable for tmux tabs, so if any member is a tmux tab
            // we cannot pin the block: refuse the whole toggle, mirroring the
            // per-tab guard above and the context menu (disabled for tmux tabs).
            if members.contains(where: { $0.tmuxController() != nil }) {
                return
            }
            // Each member moves to the boundary as it toggles. Pinning left to
            // right and unpinning right to left lands every member next to the
            // previous one, so the group keeps its order.
            let ordered = newPinned ? members : members.reversed()
            for member in ordered where member.isPinned != newPinned {
                member.isPinned = newPinned
            }
            // Each isPinned change reorders that tab to the pinned/unpinned boundary
            // and runs the contiguity pass as a side effect -- but only when the tab
            // actually moves. The last member toggled can already sit at the
            // boundary (no move -> no reorder -> no contiguity pass), which strands
            // the group split across the boundary until some later reorder. Enforce
            // contiguity once here, after the whole group's pin state is settled, so
            // the members always end up contiguous.
            tabsDidReorder()
        } else {
            tab.isPinned = newPinned
        }
    }

    // Delegate method call forwarded from main class.
    @objc(_tab:didChangePinnedState:) func tab(_ tab: PTYTab, didChangePinnedState pinned: Bool) {
        guard let tabViewItem = tab.tabViewItem else { return }
        tabBarControl()?.setIsPinned(pinned, for: tabViewItem)

        // Reorder the tab to maintain pinned-left / unpinned-right invariant.
        guard let allTabs = tabs() else { return }
        guard let currentIndex = allTabs.firstIndex(where: { $0 === tab }) else { return }

        // Find the boundary: last pinned tab (excluding the tab being toggled).
        var lastPinnedIndex = -1
        for (i, t) in allTabs.enumerated() where t.isPinned && t !== tab {
            lastPinnedIndex = i
        }
        // The target is an index after the tab is removed from its current slot.
        // If the tab sits left of the boundary (e.g. unpinning a tab that is not
        // the last pinned one), removing it shifts the boundary left by one, so
        // lastPinnedIndex + 1 would be one past the end of the list.
        let targetIndex = currentIndex < lastPinnedIndex ? lastPinnedIndex : lastPinnedIndex + 1
        DLog("didChangePinnedState: tab=\(tab) pinned=\(pinned) currentIndex=\(currentIndex) lastPinnedIndex=\(lastPinnedIndex) targetIndex=\(targetIndex) count=\(allTabs.count)")
        if currentIndex != targetIndex {
            moveTab(at: currentIndex, to: targetIndex)
        }
    }
}

// MARK: - Window Title

extension PseudoTerminal {
    /// Posted, with the terminal as its object, after the window's title is set.
    /// -setWindowTitle:subtitle: can set it a moment after it is asked to, so
    /// observers that show the window's title (the Cockpit) need this to see it.
    @objc nonisolated static let windowTitleDidChangeNotification = Notification.Name("iTermWindowTitleDidChange")

    /// Sets the window's title, updates the Window menu, and tells observers.
    @objc(applyWindowTitle:)
    func applyWindowTitle(_ title: String) {
        window?.title = title
        updateWindowMenu()
        NotificationCenter.default.post(name: Self.windowTitleDidChangeNotification, object: self)
    }
}

// MARK: - Hide title bar setting

extension PseudoTerminal {
    // Settings > Appearance > Windows > “Hide title bar and window buttons” turns ordinary windows
    // into No Title Bar windows. Other window types, and hotkey windows, are left alone.
    @objc(windowTypeHidingTitleBarIfNeeded:hotkeyWindowType:)
    static func windowTypeHidingTitleBarIfNeeded(_ windowType: iTermWindowType,
                                                 hotkeyWindowType: iTermHotkeyWindowType) -> iTermWindowType {
        guard iTermPreferences.bool(forKey: kPreferenceKeyHideTitleBar),
              hotkeyWindowType == .none,
              windowType == .WINDOW_TYPE_NORMAL || windowType == .WINDOW_TYPE_COMPACT else {
            return windowType
        }
        return .WINDOW_TYPE_NO_TITLE_BAR
    }

    // The window type without the setting applied. Arrangements and buried sessions save this, so
    // a restored window gets its title bar back, in its original style, once the setting is off.
    @objc(windowTypeIgnoringHideTitleBarSetting:)
    func windowTypeIgnoringHideTitleBarSetting(_ windowType: iTermWindowType) -> iTermWindowType {
        if titleBarHiddenBySetting && windowType == .WINDOW_TYPE_NO_TITLE_BAR {
            return iTermThemedWindowType(windowTypeBeforeHidingTitleBar)
        }
        return windowType
    }

    // Applies a change to the setting to every open window. Replacing a window orders the new one
    // front, so put the terminal windows back in the order they were in, behind the window that was
    // key (Settings, normally).
    @objc static func hideTitleBarSettingDidChangeInAllWindows() {
        let keyWindow = NSApp.keyWindow
        let stacking = NSApp.orderedWindows.compactMap { $0.windowController as? PseudoTerminal }
        for term in iTermController.sharedInstance().terminals() {
            term.hideTitleBarSettingDidChange()
        }
        for term in stacking.reversed() where term.window?.isVisible == true {
            term.window?.orderFront(nil)
        }
        if let keyWindow, !(keyWindow.windowController is PseudoTerminal) {
            keyWindow.makeKeyAndOrderFront(nil)
        }
    }

    // Applies a change to the setting to this open window. A full screen or minimized window keeps
    // its state: replacing its window now would pull it out of full screen or un-minimize it. The
    // change is applied when it leaves that state.
    @objc func hideTitleBarSettingDidChange() {
        guard hotkeyWindowType == .none else {
            return
        }
        guard !anyFullScreen(), window?.isMiniaturized != true else {
            hideTitleBarSettingChangePending = true
            return
        }
        hideTitleBarSettingChangePending = false
        let withoutSetting = windowTypeIgnoringHideTitleBarSetting(windowType())
        let new = Self.windowTypeHidingTitleBarIfNeeded(withoutSetting, hotkeyWindowType: hotkeyWindowType)
        titleBarHiddenBySetting = (new != withoutSetting)
        if titleBarHiddenBySetting {
            windowTypeBeforeHidingTitleBar = withoutSetting
        }
        _ = change(to: new)
    }

    @objc func applyPendingHideTitleBarSetting() {
        guard hideTitleBarSettingChangePending else {
            return
        }
        // Let the transition out of full screen or the dock finish first.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.hideTitleBarSettingChangePending else {
                return
            }
            self.hideTitleBarSettingDidChange()
        }
    }
}
