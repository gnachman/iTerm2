//
//  iTermStatusBarTriggersComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/2/21.
//

import Foundation

@objc(iTermTriggersDataSource)
protocol TriggersDataSource {
    var numberOfTriggers: Int { get }
    // Returns nil if the trigger is malformed, as one in a hand-written dynamic profile can be.
    @objc(nameOfTriggerAtIndex:) func nameOfTrigger(index: Int) -> String?
    var enabledTriggerIndexes: NSIndexSet { get }
    @objc(toggleTriggerAtIndex:) func toggleTrigger(index: Int)
    @objc(addTrigger) func addTrigger()
    @objc(editTriggers) func editTriggers()
}

@objc(iTermStatusBarTriggersComponent)
class StatusBarTriggersComponent: iTermStatusBarTextComponent {
    private var dataSource: TriggersDataSource? {
        return delegate?.statusBarComponentTriggersDataSource(self)
    }

    override static var compatibleProfileTypes: ProfileType {
        [.terminal]
    }

    override func statusBarComponentIcon() -> NSImage {
        guard let image = NSImage.it_cacheableImageNamed("StatusBarIconTriggers", for: Self.self) else {
            AppSignatureValidator.warnAndExit(
                reason: "The icon for the status bar “triggers” component is missing from the app bundle.")
        }
        return image
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarTriggers.ShortDescription", defaultValue: "Triggers Menu", comment: "Short description of the triggers status bar component")
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarTriggers.DetailedDescription", defaultValue: "When clicked, opens a menu of triggers. You can use it to enable or disable triggers.", comment: "Detailed description of the triggers status bar component")
    }

    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor, textColor: NSColor) -> Any {
        return String(localized: "StatusBarTriggers.Title", defaultValue: "Triggers…", comment: "Label for the triggers status bar component")
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    private var stringValue: String {
        return String(localized: "StatusBarTriggers.Title", defaultValue: "Triggers…", comment: "Label for the triggers status bar component")
    }

    override func stringValueForCurrentWidth() -> String? {
        return stringValue
    }

    override var stringVariants: [String]? {
        return [ stringValue ]
    }

    override func statusBarComponentCopyableString() -> String? {
        return nil
    }

    override func statusBarComponentHandlesClicks() -> Bool {
        return true
    }

    override func statusBarComponentIsEmpty() -> Bool {
        return (dataSource?.numberOfTriggers ?? 0) == 0
    }

    override func statusBarComponentDidClick(with view: NSView) {
        openMenu(view)
    }

    override func statusBarComponentMouseDown(with view: NSView) {
        openMenu(view)
    }

    override func statusBarComponentHandlesMouseDown() -> Bool {
        return true
    }

    private func openMenu(_ view: NSView) {
        guard let containingView = view.superview,
              let dataSource else {
            return
        }
        let menu = makeMenu(dataSource: dataSource)
        menu.popUp(positioning: menu.items.first!, at: NSPoint.zero, in: containingView)
    }

    func makeMenu(dataSource: TriggersDataSource) -> NSMenu {
        let enabledIndexes = dataSource.enabledTriggerIndexes
        let menu = NSMenu()
        for index in 0..<dataSource.numberOfTriggers {
            // Skipping a trigger must not change the indexes of those after it, since the index is
            // what says which trigger to toggle.
            guard let triggerName = dataSource.nameOfTrigger(index: index) else {
                DLog("Omit malformed trigger at index \(index)")
                continue
            }
            let item = NSMenuItem(title: triggerName, action: #selector(toggleTrigger(_:)), keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier("\(index)")
            item.target = self
            item.state = enabledIndexes.contains(index) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: String(localized: "StatusBarTriggers.AddTrigger", defaultValue: "Add Trigger…", comment: "Menu item to add a new trigger"), action: #selector(addTrigger(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: String(localized: "StatusBarTriggers.EditTriggers", defaultValue: "Edit Triggers…", comment: "Menu item to edit triggers"), action: #selector(editTriggers(_:)), keyEquivalent: ""))
        return menu
    }

    @objc(toggleTrigger:)
    public func toggleTrigger(_ sender: NSMenuItem) {
        guard let identifier = sender.identifier,
              let index = Int(identifier.rawValue),
              let count = dataSource?.numberOfTriggers,
              index >= 0 && index < count else {
            return
        }

        dataSource?.toggleTrigger(index: index)
    }

    @objc(addTrigger:)
    public func addTrigger(_ sender: Any) {
        dataSource?.addTrigger()
    }

    @objc(editTriggers:)
    public func editTriggers(_ sender: Any) {
        dataSource?.editTriggers()
    }
}
