//
//  SnoozeMenu.swift
//  iTerm2SharedARC
//
//  The Snooze submenu shared by the tab context menu and the session status
//  tool: snooze until the status changes or for a fixed time, or un-snooze.
//

import AppKit

@objc(iTermSnoozeMenu)
class SnoozeMenu: NSObject {
    private let sessionIDs: [String]
    private let controller: SessionStatusController

    private struct Duration {
        var title: String
        var interval: TimeInterval
    }

    private static var durations: [Duration] {
        return [
            Duration(title: String(localized: "SnoozeMenu.For15Minutes",
                                   defaultValue: "For 15 Minutes",
                                   comment: "Item in the Snooze submenu. Snoozes a session for 15 minutes, or until its status changes if that comes first."),
                     interval: 15 * 60),
            Duration(title: String(localized: "SnoozeMenu.For30Minutes",
                                   defaultValue: "For 30 Minutes",
                                   comment: "Item in the Snooze submenu. Snoozes a session for 30 minutes, or until its status changes if that comes first."),
                     interval: 30 * 60),
            Duration(title: String(localized: "SnoozeMenu.For1Hour",
                                   defaultValue: "For 1 Hour",
                                   comment: "Item in the Snooze submenu. Snoozes a session for one hour, or until its status changes if that comes first."),
                     interval: 60 * 60),
            Duration(title: String(localized: "SnoozeMenu.For2Hours",
                                   defaultValue: "For 2 Hours",
                                   comment: "Item in the Snooze submenu. Snoozes a session for two hours, or until its status changes if that comes first."),
                     interval: 2 * 60 * 60),
            Duration(title: String(localized: "SnoozeMenu.For4Hours",
                                   defaultValue: "For 4 Hours",
                                   comment: "Item in the Snooze submenu. Snoozes a session for four hours, or until its status changes if that comes first."),
                     interval: 4 * 60 * 60),
        ]
    }

    init(sessionIDs: [String], controller: SessionStatusController = .instance) {
        self.sessionIDs = sessionIDs
        self.controller = controller
        super.init()
    }

    /// An item titled `title` whose submenu snoozes or wakes these sessions.
    /// It shows a checkmark while every one of them is snoozed.
    @objc(itemWithTitle:sessionIDs:)
    static func item(title: String, sessionIDs: [String]) -> NSMenuItem {
        let snoozeMenu = SnoozeMenu(sessionIDs: sessionIDs)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = snoozeMenu.makeMenu(title: title)
        item.state = snoozeMenu.isSnoozed ? .on : .off
        return item
    }

    private var isSnoozed: Bool {
        return !sessionIDs.isEmpty && sessionIDs.allSatisfy { controller.isSnoozed(sessionID: $0) }
    }

    func makeMenu(title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        let deadline = controller.snoozeDeadline(sessionIDs: sessionIDs)

        let untilChange = addItem(to: menu,
                                  title: String(localized: "SnoozeMenu.UntilStatusChanges",
                                                defaultValue: "Until Status Changes",
                                                comment: "Item in the Snooze submenu. Snoozes a session until its status next changes. Shows a checkmark while the session is snoozed that way."),
                                  action: #selector(snoozeUntilStatusChanges(_:)))
        untilChange.state = (isSnoozed && deadline == nil) ? .on : .off

        for duration in Self.durations {
            let item = addItem(to: menu, title: duration.title, action: #selector(snoozeForInterval(_:)))
            item.tag = Int(duration.interval)
        }

        addItem(to: menu,
                title: String(localized: "SnoozeMenu.Custom",
                              defaultValue: "Custom…",
                              comment: "Item in the Snooze submenu that asks how long to snooze a session for."),
                action: #selector(snoozeForCustomInterval(_:)))

        if isSnoozed {
            menu.addItem(.separator())
            if let deadline {
                let format = String(localized: "SnoozeMenu.SnoozedUntil",
                                    defaultValue: "Snoozed until %@",
                                    comment: "Disabled item in the Snooze submenu telling when the snooze ends. The placeholder is a time, such as 3:45 PM, or a date and time when it isn’t today.")
                let info = NSMenuItem(title: String(format: format, Self.format(deadline)),
                                      action: nil,
                                      keyEquivalent: "")
                info.isEnabled = false
                menu.addItem(info)
            }
            addItem(to: menu,
                    title: String(localized: "SnoozeMenu.Unsnooze",
                                  defaultValue: "Un-snooze",
                                  comment: "Item in the Snooze submenu that ends the snooze now."),
                    action: #selector(unsnooze(_:)))
        }
        return menu
    }

    @discardableResult
    private func addItem(to menu: NSMenu, title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        // Menu items hold their targets weakly. This keeps self alive as long
        // as the menu.
        item.representedObject = self
        menu.addItem(item)
        return item
    }

    private static func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
        return formatter.string(from: date)
    }

    @objc private func snoozeUntilStatusChanges(_ sender: NSMenuItem) {
        controller.snooze(sessionIDs: sessionIDs, until: nil)
    }

    @objc private func snoozeForInterval(_ sender: NSMenuItem) {
        controller.snooze(sessionIDs: sessionIDs,
                          until: controller.now().addingTimeInterval(TimeInterval(sender.tag)))
    }

    @objc private func snoozeForCustomInterval(_ sender: NSMenuItem) {
        guard let interval = SnoozeDurationPrompt.show(sessionGuid: sessionIDs.first) else {
            return
        }
        // Measured from when the user answers, not from when the menu opened.
        controller.snooze(sessionIDs: sessionIDs,
                          until: controller.now().addingTimeInterval(interval))
    }

    @objc private func unsnooze(_ sender: NSMenuItem) {
        controller.setSnoozed(false, sessionIDs: sessionIDs)
    }
}
