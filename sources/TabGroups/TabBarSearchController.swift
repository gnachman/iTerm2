//
//  TabBarSearchController.swift
//  iTerm2SharedARC
//
//  The search field and the group and sort buttons at the top of a vertical
//  tab bar. It reports what's typed, the keys that end a search, and the
//  grouping and sort picked; the window does the filtering and ordering (see
//  TabBarSearch and TabBarOrder).
//

import AppKit

@objc(iTermTabBarSearchController)
final class TabBarSearchController: NSObject, NSSearchFieldDelegate {
    private static let spacing: CGFloat = 4
    private static let buttonWidth: CGFloat = 22

    /// Height of the band the field and buttons sit in. The window adds
    /// it to the tab bar's top inset.
    @objc static let bandHeight: CGFloat = accessoryHeight + 10

    // Measured once: the tab bar asks for the band on every layout.
    private static let accessoryHeight: CGFloat = {
        let field = NSSearchField()
        field.controlSize = .small
        field.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        field.sizeToFit()
        return field.frame.height
    }()

    /// Holds the field and the group and sort buttons. The tab bar shows this.
    @objc let accessoryView: NSView
    @objc let searchField: NSSearchField
    /// Opens orderMenu.
    @objc let orderButton: NSButton
    /// How to group tabs: Tab Groups, Status, Directory, or Recent Output.
    /// Each item's tag is a TabBarOrderMode raw value.
    @objc let orderMenu: NSMenu
    /// Opens sortMenu.
    @objc let sortButton: NSButton
    /// How to sort tabs within each group. Each item's tag is a
    /// TabBarSortMode raw value.
    @objc let sortMenu: NSMenu
    /// The user picked an order.
    @objc var orderDidChange: ((TabBarOrderMode) -> Void)?
    /// The user picked a sort, or picked the sort that's shown again to
    /// reverse it.
    @objc var sortDidChange: ((TabBarSortMode, Bool) -> Void)?

    @objc var order: TabBarOrderMode = .manual {
        didSet {
            updateOrderAppearance()
        }
    }
    @objc var sort: TabBarSortMode = .manual {
        didSet {
            updateOrderAppearance()
        }
    }
    @objc var reversed = false {
        didSet {
            updateOrderAppearance()
        }
    }
    /// The query changed.
    @objc var queryDidChange: ((String) -> Void)?
    /// Return: go to the first match.
    @objc var commit: (() -> Void)?
    /// Esc: stop searching.
    @objc var cancel: (() -> Void)?

    @objc var query: String {
        return searchField.stringValue
    }
    // Typing sends both the action and controlTextDidChange; the clear button
    // sends only the action. Report each value once.
    private var reported = ""

    override init() {
        searchField = NSSearchField(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        orderButton = NSButton(frame: NSRect(x: 0, y: 0, width: Self.buttonWidth, height: 22))
        orderMenu = NSMenu()
        sortButton = NSButton(frame: NSRect(x: 0, y: 0, width: Self.buttonWidth, height: 22))
        sortMenu = NSMenu()
        accessoryView = AccessoryView(frame: NSRect(x: 0, y: 0, width: 100, height: Self.accessoryHeight))
        super.init()
        searchField.controlSize = .small
        searchField.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        searchField.sizeToFit()
        searchField.placeholderString = String(localized: "TabBarSearch.Placeholder",
                                               defaultValue: "Search Tabs",
                                               comment: "Placeholder in the search field at the top of a vertical tab bar. Typing in it hides tabs that don't match.")
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldDidChange(_:))

        let orders: [(TabBarOrderMode, String, String)] = [
            (.manual,
             String(localized: "TabBarGroup.TabGroupsMenuItem",
                    defaultValue: "Tab Groups",
                    comment: "Menu item in the menu that groups a vertical tab bar. Shows tabs in the order the user arranged them, with their own tab groups."),
             String(localized: "TabBarOrder.ManualToolTip",
                    defaultValue: "Show tabs in the order you arranged them, with their groups",
                    comment: "Tooltip for the menu item that shows a vertical tab bar in the order the user arranged it")),
            (.status,
             String(localized: "TabBarGroup.StatusMenuItem",
                    defaultValue: "Status",
                    comment: "Menu item in the menu that groups a vertical tab bar. Shows tabs in a section for each status, most urgent first."),
             String(localized: "TabBarGroup.StatusToolTip",
                    defaultValue: "Show tabs in a section for each status, most urgent first. Snoozed tabs go last.",
                    comment: "Tooltip for the menu item that groups a vertical tab bar by status")),
            (.workingDirectory,
             String(localized: "TabBarGroup.DirectoryMenuItem",
                    defaultValue: "Directory",
                    comment: "Menu item in the menu that groups a vertical tab bar. Shows tabs in a section for each working directory."),
             String(localized: "TabBarOrder.DirectoryToolTip",
                    defaultValue: "Show tabs in a section for each working directory",
                    comment: "Tooltip for the menu item that groups a vertical tab bar by working directory"))
        ]
        orderMenu.addItem(Self.heading(String(localized: "TabBarGroup.GroupByHeading",
                                              defaultValue: "Group By",
                                              comment: "Heading of the menu that chooses how a vertical tab bar groups tabs")))
        for (mode, title, toolTip) in orders {
            let item = NSMenuItem(title: title, action: #selector(orderMenuItemPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = mode.rawValue
            item.toolTip = toolTip
            orderMenu.addItem(item)
        }

        let sorts: [(TabBarSortMode, String)] = [
            (.manual,
             String(localized: "TabBarSort.ManualMenuItem",
                    defaultValue: "Manual",
                    comment: "Menu item in the menu that sorts tabs within each group of a vertical tab bar. Keeps the order the user arranged them in.")),
            (.name,
             String(localized: "TabBarSort.NameMenuItem",
                    defaultValue: "Name",
                    comment: "Menu item in the menu that sorts tabs within each group of a vertical tab bar. Sorts by title, A to Z.")),
            (.created,
             String(localized: "TabBarSort.CreatedMenuItem",
                    defaultValue: "Creation Time",
                    comment: "Menu item in the menu that sorts tabs within each group of a vertical tab bar. Sorts by when each tab was created, oldest first.")),
            (.lastOutput,
             String(localized: "TabBarSort.LastOutputMenuItem",
                    defaultValue: "Last Output",
                    comment: "Menu item in the menu that sorts tabs within each group of a vertical tab bar. Sorts by when each tab last showed output, most recent first.")),
            (.recentlyUsed,
             String(localized: "TabBarSort.RecentlyUsedMenuItem",
                    defaultValue: "Recently Used",
                    comment: "Menu item in the menu that sorts tabs within each group of a vertical tab bar. Sorts by when the user last used each tab, most recent first.")),
            (.unread,
             String(localized: "TabBarSort.UnreadMenuItem",
                    defaultValue: "Unread First",
                    comment: "Menu item in the menu that sorts tabs within each group of a vertical tab bar. Puts tabs with output, a bell, or a finished command the user hasn't seen first.")),
            (.scrollback,
             String(localized: "TabBarSort.ScrollbackMenuItem",
                    defaultValue: "Scrollback Size",
                    comment: "Menu item in the menu that sorts tabs within each group of a vertical tab bar. Sorts by how many lines of history each tab holds, most first."))
        ]
        sortMenu.addItem(Self.heading(String(localized: "TabBarSort.SortByHeading",
                                             defaultValue: "Sort By",
                                             comment: "Heading of the menu that chooses how a vertical tab bar sorts tabs within each group")))
        for (sort, title) in sorts {
            let item = NSMenuItem(title: title, action: #selector(sortMenuItemPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = sort.rawValue
            sortMenu.addItem(item)
        }

        Self.configure(orderButton,
                       symbol: .squareGrid3x1BelowLineGrid1x2,
                       accessibilityDescription: String(localized: "TabBarGroup.ButtonAccessibility",
                                                        defaultValue: "Group Tabs",
                                                        comment: "Accessibility description of the button beside a vertical tab bar's search field that opens a menu of ways to group the tabs"),
                       action: #selector(showOrderMenu(_:)),
                       target: self)
        Self.configure(sortButton,
                       symbol: .arrowUpArrowDown,
                       accessibilityDescription: String(localized: "TabBarSort.ButtonAccessibility",
                                                        defaultValue: "Sort Tabs",
                                                        comment: "Accessibility description of the button beside a vertical tab bar's search field that opens a menu of ways to sort tabs within each group"),
                       action: #selector(showSortMenu(_:)),
                       target: self)

        // The field, then the buttons, laid out from the view's bounds. The
        // tab bar sets the view's width whenever its own changes.
        accessoryView.autoresizingMask = []
        if let accessoryView = accessoryView as? AccessoryView {
            accessoryView.layoutSubviewsInBounds = { [weak self] bounds in
                self?.layOut(in: bounds)
            }
        }
        accessoryView.addSubview(searchField)
        accessoryView.addSubview(orderButton)
        accessoryView.addSubview(sortButton)
        layOut(in: accessoryView.bounds)
        updateOrderAppearance()
    }

    /// Items are found by tag, and the Manual items' tag is 0, which a new
    /// item also has, so give headings one no item uses.
    private static let headingTag = -1

    private static func heading(_ title: String) -> NSMenuItem {
        let item: NSMenuItem
        if #available(macOS 14.0, *) {
            item = NSMenuItem.sectionHeader(title: title)
        } else {
            item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
        }
        item.tag = headingTag
        return item
    }

    private static func configure(_ button: NSButton,
                                  symbol: SFSymbol,
                                  accessibilityDescription: String,
                                  action: Selector,
                                  target: AnyObject) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: symbol.rawValue,
                               accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        button.target = target
        button.action = action
        // As a menu button does, so press, drag, and release picks an item.
        button.sendAction(on: [.leftMouseDown])
    }

    private func layOut(in bounds: NSRect) {
        let buttonWidth = min(Self.buttonWidth, bounds.width / 2)
        sortButton.frame = NSRect(x: bounds.maxX - buttonWidth,
                                  y: bounds.minY,
                                  width: buttonWidth,
                                  height: bounds.height)
        orderButton.frame = NSRect(x: sortButton.frame.minX - buttonWidth,
                                   y: bounds.minY,
                                   width: buttonWidth,
                                   height: bounds.height)
        searchField.frame = NSRect(x: bounds.minX,
                                   y: bounds.minY,
                                   width: max(0, orderButton.frame.minX - bounds.minX - Self.spacing),
                                   height: searchField.frame.height)
    }

    // A button is tinted while it changes the bar from the usual order, so
    // it's clear the order isn't the usual one.
    private func updateOrderAppearance() {
        for item in orderMenu.items where item.tag != Self.headingTag {
            item.state = (item.tag == order.rawValue) ? .on : .off
        }
        // Sorting applies within the sections of the other orders. The
        // Manual order is the window's, with its tab groups, so it isn't
        // sorted.
        let sortApplies = (order != .manual)
        for item in sortMenu.items where item.tag != Self.headingTag {
            let selected = (item.tag == sort.rawValue)
            item.state = selected ? .on : .off
            // The chosen sort shows which way it runs: down for its usual
            // direction, up when reversed.
            if selected && sort != .manual {
                let symbol = reversed ? SFSymbol.arrowUp : SFSymbol.arrowDown
                let direction = reversed
                    ? String(localized: "TabBarSort.DirectionAccessibility.Reversed",
                             defaultValue: "Reversed",
                             comment: "Accessibility description of the arrow beside the chosen sort in a vertical tab bar's sort menu, when the sort is reversed")
                    : String(localized: "TabBarSort.DirectionAccessibility.Usual",
                             defaultValue: "Not Reversed",
                             comment: "Accessibility description of the arrow beside the chosen sort in a vertical tab bar's sort menu, when the sort runs its usual way")
                item.image = NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: direction)
            } else {
                item.image = nil
            }
        }
        orderButton.contentTintColor = (order == .manual) ? .secondaryLabelColor : .controlAccentColor
        sortButton.isEnabled = sortApplies
        sortButton.contentTintColor = (sortApplies && sort != .manual) ? .controlAccentColor : .secondaryLabelColor
        switch order {
        case .manual:
            orderButton.toolTip = String(localized: "TabBarGroup.ButtonToolTip.TabGroups",
                                         defaultValue: "Group tabs. Tabs are in the order you arranged them, with their groups.",
                                         comment: "Tooltip for the button beside a vertical tab bar's search field that opens a menu of groupings, while the tabs are in the user's order")
        case .status:
            orderButton.toolTip = String(localized: "TabBarGroup.ButtonToolTip.Status",
                                         defaultValue: "Group tabs. Tabs are in a section for each status.",
                                         comment: "Tooltip for the button beside a vertical tab bar's search field that opens a menu of groupings, while the tabs are in sections by status")
        case .workingDirectory:
            orderButton.toolTip = String(localized: "TabBarGroup.ButtonToolTip.Directory",
                                         defaultValue: "Group tabs. Tabs are in a section for each directory.",
                                         comment: "Tooltip for the button beside a vertical tab bar's search field that opens a menu of groupings, while the tabs are in sections by working directory")
        }
        sortButton.toolTip = sortApplies
            ? String(localized: "TabBarSort.ButtonToolTip",
                     defaultValue: "Sort tabs within each group. Pick the sort that’s shown again to reverse it.",
                     comment: "Tooltip for the button beside a vertical tab bar's search field that opens a menu of ways to sort tabs within each group")
            : String(localized: "TabBarSort.ButtonToolTip.Unavailable",
                     defaultValue: "Sort tabs within each group. Choose a grouping other than Tab Groups to sort.",
                     comment: "Tooltip for the button that sorts tabs within each group of a vertical tab bar, while it's unavailable because the tabs are in the user's own order and tab groups")
    }

    @objc private func showOrderMenu(_ sender: NSButton) {
        orderMenu.popUp(positioning: nil,
                        at: NSPoint(x: 0, y: sender.bounds.maxY + 4),
                        in: sender)
    }

    @objc private func showSortMenu(_ sender: NSButton) {
        sortMenu.popUp(positioning: nil,
                       at: NSPoint(x: 0, y: sender.bounds.maxY + 4),
                       in: sender)
    }

    @objc private func orderMenuItemPicked(_ sender: NSMenuItem) {
        guard let mode = TabBarOrderMode(rawValue: sender.tag), mode != order else {
            return
        }
        DLog("Tab bar order picked: \(mode.rawValue)")
        order = mode
        orderDidChange?(mode)
    }

    @objc private func sortMenuItemPicked(_ sender: NSMenuItem) {
        guard let picked = TabBarSortMode(rawValue: sender.tag) else {
            return
        }
        if picked == sort {
            guard picked != .manual else {
                return
            }
            DLog("Tab bar sort picked again: reverse \(picked.rawValue)")
            reversed = !reversed
        } else {
            DLog("Tab bar sort picked: \(picked.rawValue)")
            sort = picked
            // A newly picked sort starts in its usual direction.
            reversed = false
        }
        sortDidChange?(sort, reversed)
    }

    /// Clears the field without reporting a change.
    @objc func clear() {
        searchField.stringValue = ""
        reported = ""
    }

    @objc private func searchFieldDidChange(_ sender: NSSearchField) {
        guard sender.stringValue != reported else {
            return
        }
        reported = sender.stringValue
        DLog("Tab bar search query is now \(reported)")
        queryDidChange?(reported)
    }

    func controlTextDidChange(_ obj: Notification) {
        searchFieldDidChange(searchField)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            commit?()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancel?()
            return true
        default:
            return false
        }
    }
}

/// Lays its subviews out from its bounds whenever they change, so they never
/// drift the way autoresizing can after a very narrow size.
private final class AccessoryView: NSView {
    var layoutSubviewsInBounds: ((NSRect) -> Void)?

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutSubviewsInBounds?(bounds)
    }
}
