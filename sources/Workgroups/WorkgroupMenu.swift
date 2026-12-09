//
//  WorkgroupMenu.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/24/26.
//

import AppKit

// Owns the "Workgroups" submenu in the Shell menu. The menu item
// itself is defined in MainMenu.xib and reaches us through the
// app delegate's `workgroupsMenuItem` IBOutlet — install() wires
// the existing item to this delegate, which populates the submenu
// on demand from iTermWorkgroupModel. The xib also carries a
// trailing separator + "Exit Workgroup" item that we leave alone;
// dynamic workgroup entries are inserted above the separator.
@objc(iTermWorkgroupMenu)
final class WorkgroupMenu: NSObject, NSMenuDelegate {
    @objc static let instance = WorkgroupMenu()

    private weak var separator: NSMenuItem?

    @objc
    static func attach(to menuItem: NSMenuItem, separator: NSMenuItem) {
        instance.attach(to: menuItem, separator: separator)
    }

    private func attach(to menuItem: NSMenuItem, separator: NSMenuItem) {
        let submenu = menuItem.submenu ?? {
            let m = NSMenu(title: menuItem.title)
            menuItem.submenu = m
            return m
        }()
        submenu.delegate = self
        self.separator = separator
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Drop previous dynamic entries (everything above the
        // separator); leave the separator and "Exit Workgroup" item
        // from the xib in place.
        while let first = menu.items.first, first !== separator {
            menu.removeItem(first)
        }
        let workgroups = iTermWorkgroupModel.instance.workgroups
        separator?.isHidden = workgroups.isEmpty
        for (index, wg) in workgroups.enumerated() {
            let title = wg.name.isEmpty ? String(localized: "Workgroup.Untitled", defaultValue: "Untitled", comment: "Shown in place of the name of a workgroup that has no name") : wg.name
            let entry = NSMenuItem(
                title: title,
                action: #selector(enterWorkgroup(_:)),
                keyEquivalent: "")
            entry.target = self
            entry.representedObject = wg.uniqueIdentifier
            menu.insertItem(entry, at: index)
        }
    }

    // Disabled when there's no current session, or when the current
    // session is already part of a workgroup (entering a second
    // workgroup on top would clobber the existing peerPort and leak
    // the spawned splits/tabs).
    func menu(_ menu: NSMenu,
              update item: NSMenuItem,
              at index: Int,
              shouldCancel: Bool) -> Bool {
        item.isEnabled = shouldEnable(item: item)
        return false
    }

    // NSMenu also routes validation through the action target's
    // validateMenuItem:. Without this, items show as enabled
    // (greyed-out flag from menuNeedsUpdate gets overridden) when
    // there's no current terminal window. This is the seam AppKit
    // reliably drives (menu(_:update:...) only fires for lazy menus
    // that implement numberOfItemsInMenu:), so the current-workgroup
    // checkmark is set here as a side effect.
    @objc
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.state = isCurrentWorkgroup(item: menuItem) ? .on : .off
        menuItem.toolTip = disabledExplanation(item: menuItem)
        return shouldEnable(item: menuItem)
    }

    // Why a per-workgroup entry is disabled, when that is worth explaining (e.g. tmux is too old).
    private func disabledExplanation(item: NSMenuItem) -> String? {
        guard let id = item.representedObject as? String, let session = currentSession() else {
            return nil
        }
        return iTermWorkgroupController.instance.enterRefusal(workgroupUniqueIdentifier: id,
                                                              on: session)?.explanation
    }

    private func shouldEnable(item: NSMenuItem) -> Bool {
        guard let session = currentSession() else { return false }
        guard let id = item.representedObject as? String else {
            // Not a per-workgroup entry (e.g. the parent menu item).
            return true
        }
        // The shared menu/trigger policy: in no workgroup yet AND the
        // controller would proceed. Routing through the one seam keeps
        // this enable check, the browser/terminal triggers, and enter()
        // itself from drifting as refusal predicates evolve.
        return iTermWorkgroupController.instance.canEnterFromUI(
            workgroupUniqueIdentifier: id, on: session)
    }

    // True when `item` is the per-workgroup entry for the workgroup the
    // current session belongs to. Resolved through the controller's
    // registered instance so a stale back-pointer on a session that
    // outlived its workgroup can't show a false checkmark.
    private func isCurrentWorkgroup(item: NSMenuItem) -> Bool {
        guard let id = item.representedObject as? String,
              let session = currentSession(),
              let instance = iTermWorkgroupController.instance.workgroupInstance(on: session) else {
            return false
        }
        return instance.workgroupUniqueIdentifier == id
    }

    // MARK: - Action

    @objc
    private func enterWorkgroup(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let session = currentSession() else {
            return
        }
        iTermWorkgroupController.instance.enter(workgroupUniqueIdentifier: id,
                                                on: session,
                                                mechanism: .menu)
    }

    private func currentSession() -> PTYSession? {
        guard let term = iTermController.sharedInstance()?.currentTerminal else {
            return nil
        }
        return term.currentSession()
    }
}
