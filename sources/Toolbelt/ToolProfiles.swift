//
//  ToolProfiles.swift
//  iTerm
//
//  Created by George Nachman on 9/5/11.
//

import AppKit

/// The toolbelt's Profiles tool. It shows every profile of the shared
/// profile model in a list, with a popup menu that chooses how to open the
/// selected profiles (a new tab, a new window, a horizontal or vertical
/// split, or a floating pane) and a button that opens them that way.
/// Choosing a row in the list opens the selection too, in a way picked by
/// the modifier keys held.
@objc(ToolProfiles)
class ToolProfiles: NSView, ToolbeltTool, ProfileListViewDelegate {
    private static let verticalMargin: CGFloat = 5
    private static let margin: CGFloat = 0
    private static let popupHeight: CGFloat = 26
    private static let buttonHeight: CGFloat = 23
    private static let innerMargin: CGFloat = 5
    // The list's state is stored under this key in the dictionary that this
    // tool saves with the window. Saved windows already use it, so it must
    // not change.
    private static let profileListViewStateKey = "iTermToolProfilesProfileListViewState"

    private let listView: ProfileListView
    private let popup: NSPopUpButton
    private let openButton: NSButton

    override init(frame: NSRect) {
        // ProfileListView's initializer calls NSView's, which never returns
        // nil, so the list always exists.
        guard let listView = ProfileListView(frame: NSRect(x: Self.margin,
                                                           y: 0,
                                                           width: frame.size.width - Self.margin * 2,
                                                           height: frame.size.height - Self.popupHeight - Self.verticalMargin),
                                             model: ProfileModel.sharedInstance(),
                                             font: NSFont.it_toolbelt()) else {
            it_fatalError("ProfileListView failed to initialize")
        }

        // The popup's width depends on the button's fitted width, so the
        // button is sized before the popup is made.
        let openButton = NSButton(frame: NSRect(x: 0,
                                                y: frame.size.height - Self.buttonHeight,
                                                width: frame.size.width,
                                                height: Self.buttonHeight))
        openButton.bezelStyle = .regularSquare
        openButton.isBordered = false
        openButton.image = NSImage.it_image(forSymbolName: SFSymbol.play.rawValue,
                                            accessibilityDescription: NSLocalizedString("ToolProfiles.OpenAccessibility",
                                                                                        tableName: nil,
                                                                                        bundle: .main,
                                                                                        value: "Open Profile",
                                                                                        comment: "Accessibility description for the open profile button"))
        openButton.imageScaling = .scaleProportionallyUpOrDown
        openButton.imagePosition = .imageOnly
        openButton.sizeToFit()

        let popup = NSPopUpButton(frame: NSRect(x: 0,
                                                y: frame.size.height - Self.popupHeight,
                                                width: frame.size.width - openButton.frame.size.width - Self.innerMargin,
                                                height: Self.popupHeight))
        self.listView = listView
        self.openButton = openButton
        self.popup = popup

        super.init(frame: frame)

        listView.autoresizingMask = [.width, .height]
        listView.delegate = self
        listView.disableArrowHandler()
        listView.allowMultipleSelections()
        listView.tableView()?.headerView = nil
        listView.tableView()?.enclosingScrollView?.drawsBackground = false
        listView.forceOverlayScroller()
        listView.tableView()?.backgroundColor = .clear
        addSubview(listView)

        openButton.target = self
        openButton.action = #selector(open(_:))
        openButton.autoresizingMask = [.minYMargin]
        addSubview(openButton)
        openButton.bind(.enabled, to: listView, withKeyPath: "hasSelection", options: nil)

        popup.cell?.controlSize = .small
        popup.cell?.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let menu = popup.menu
        menu?.addItem(withTitle: NSLocalizedString("ToolProfiles.NewTab",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "New Tab",
                                                   comment: "Menu item to open the profile in a new tab"),
                      action: #selector(toolProfilesNewTab(_:)),
                      keyEquivalent: "")
        menu?.addItem(withTitle: NSLocalizedString("ToolProfiles.NewWindow",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "New Window",
                                                   comment: "Menu item to open the profile in a new window"),
                      action: #selector(toolProfilesNewWindow(_:)),
                      keyEquivalent: "")
        menu?.addItem(withTitle: NSLocalizedString("ToolProfiles.NewHorizontalSplit",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "New Horizontal Split",
                                                   comment: "Menu item to open the profile in a new horizontal split"),
                      action: #selector(toolProfilesNewHorizontalSplit(_:)),
                      keyEquivalent: "")
        menu?.addItem(withTitle: NSLocalizedString("ToolProfiles.NewVerticalSplit",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "New Vertical Split",
                                                   comment: "Menu item to open the profile in a new vertical split"),
                      action: #selector(toolProfilesNewVerticalSplit(_:)),
                      keyEquivalent: "")
        menu?.addItem(withTitle: NSLocalizedString("ToolProfiles.NewFloatingPane",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "New Floating Pane",
                                                   comment: "Menu item to open the profile in a new floating pane, which floats over the tab’s split panes"),
                      action: #selector(toolProfilesNewFloatingPane(_:)),
                      keyEquivalent: "")
        for item in menu?.items ?? [] {
            item.target = self
        }
        addSubview(popup)
        popup.autoresizingMask = [.minYMargin, .width]
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(refreshTerminal(_:)),
                                               name: .refreshTerminal,
                                               object: nil)

        popup.bind(.enabled, to: listView, withKeyPath: "hasSelection", options: nil)
    }

    // The toolbelt makes only dynamic tools with this initializer, and
    // isDynamic() says that this tool is not one, so nothing calls it.
    required init(frame: NSRect, url: URL?, identifier: String?) {
        it_fatalError("init(frame:url:identifier:) is only for dynamic tools")
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        popup.unbind(.enabled)
        openButton.unbind(.enabled)
    }

    @objc class func isDynamic() -> Bool {
        return false
    }

    @objc class var supportedProfileTypes: ProfileType {
        return [.browser, .terminal]
    }

    @objc func refreshTerminal(_ notification: Notification) {
        listView.reloadData()
    }

    @objc func windowBackgroundColorDidChange() {
        listView.reloadData()
    }

    @objc func relayout() {
        let frame = self.frame
        listView.frame = NSRect(x: Self.margin,
                                y: 0,
                                width: frame.size.width - Self.margin * 2,
                                height: frame.size.height - Self.popupHeight - Self.verticalMargin)
        let margin: CGFloat = 0
        popup.frame = NSRect(x: 0,
                             y: frame.size.height - Self.popupHeight,
                             width: frame.size.width - openButton.frame.width - margin,
                             height: Self.popupHeight)
        var rect = openButton.frame
        let inset = (popup.frame.height - rect.height) / 2.0
        rect.origin.x = popup.frame.maxX + margin
        // The button sits one point above the popup's vertical center.
        let fudgeFactor: CGFloat = 1
        rect.origin.y = inset + popup.frame.minY - fudgeFactor
        openButton.frame = rect
    }

    override var isFlipped: Bool {
        return true
    }

    // The selected profiles' GUIDs, in the order in which the NSSet the list
    // returns enumerates them. Key-value coding hands back that NSSet as it
    // is. The typed selectedGuids property would bridge it to a Swift Set,
    // which enumerates the same GUIDs in another order on each launch, and
    // the profiles open in this order, which decides the order of new tabs.
    private var selectedGuids: [String] {
        guard let guids = listView.value(forKey: #keyPath(ProfileListView.selectedGuids)) as? NSSet else {
            return []
        }
        return guids.compactMap { $0 as? String }
    }

    @objc func toolProfilesNewTab(_ sender: Any?) {
        let terminal = iTermController.sharedInstance()?.currentTerminal
        for guid in selectedGuids {
            let bookmark = ProfileModel.sharedInstance()?.bookmark(withGuid: guid)
            iTermSessionLauncher.launchBookmark(bookmark,
                                                in: terminal,
                                                respectTabbingMode: false,
                                                completion: nil)
        }
    }

    @objc func toolProfilesNewWindow(_ sender: Any?) {
        for guid in selectedGuids {
            let bookmark = ProfileModel.sharedInstance()?.bookmark(withGuid: guid)
            iTermSessionLauncher.launchBookmark(bookmark,
                                                in: nil,
                                                respectTabbingMode: false,
                                                completion: nil)
        }
    }

    @objc func toolProfilesNewHorizontalSplit(_ sender: Any?) {
        let terminal = iTermController.sharedInstance()?.currentTerminal
        for guid in selectedGuids {
            guard let profile = ProfileModel.sharedInstance()?.bookmark(withGuid: guid) else {
                continue
            }
            terminal?.asyncSplitVertically(false,
                                           before: false,
                                           profile: profile,
                                           targetSession: terminal?.currentSession(),
                                           completion: nil,
                                           ready: nil)
        }
    }

    @objc func toolProfilesNewVerticalSplit(_ sender: Any?) {
        let terminal = iTermController.sharedInstance()?.currentTerminal
        for guid in selectedGuids {
            guard let profile = ProfileModel.sharedInstance()?.bookmark(withGuid: guid) else {
                continue
            }
            terminal?.asyncSplitVertically(true,
                                           before: false,
                                           profile: profile,
                                           targetSession: terminal?.currentSession(),
                                           completion: nil,
                                           ready: nil)
        }
    }

    @objc func toolProfilesNewFloatingPane(_ sender: Any?) {
        let terminal = iTermController.sharedInstance()?.currentTerminal
        for guid in selectedGuids {
            guard let profile = ProfileModel.sharedInstance()?.bookmark(withGuid: guid) else {
                continue
            }
            terminal?.newFloatingPane(withProfile: profile)
        }
    }

    @objc func profileTableRowSelected(_ profileTable: Any?) {
        let flags = NSApplication.shared.currentEvent?.it_modifierFlags ?? []
        if flags.contains(.control) {
            toolProfilesNewHorizontalSplit(nil)
        } else if flags.contains(.option) {
            toolProfilesNewVerticalSplit(nil)
        } else if flags.contains(.shift) {
            toolProfilesNewWindow(nil)
        } else {
            toolProfilesNewTab(nil)
        }
    }

    @objc func shutdown() {
    }

    @objc func minimumHeight() -> CGFloat {
        return 110
    }

    // Opens the selected profiles in the way the popup's selected item names,
    // by sending its action to this tool.
    @objc func open(_ sender: Any?) {
        guard let action = popup.selectedItem?.action else {
            return
        }
        it_performNonObjectReturning(action, with: nil)
    }

    @objc func restorableState() -> [AnyHashable: Any]? {
        // The list always returns a dictionary.
        guard let listState = listView.restorableState else {
            return nil
        }
        return [Self.profileListViewStateKey: listState]
    }

    @objc func restore(fromState state: [AnyHashable: Any]?) {
        listView.restore(fromState: state?[Self.profileListViewStateKey] as? [AnyHashable: Any])
    }
}
