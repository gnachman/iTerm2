//
//  iTermActionsMenuController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/8/20.
//

import AppKit

// Fills the Edit > Actions submenu with one item per action of
// iTermActionsModel and keeps it in step with the model's change
// notifications. MainMenu.xib creates the one instance and connects the
// Actions menu item to the outlet named _menu.
@objc(iTermActionsMenuController)
class iTermActionsMenuController: NSObject {
    // The Edit > Actions menu item, whose submenu this object fills. Nib
    // loading sets it by key-value coding under the key "_menu". When the
    // item or its submenu is missing, changes leave the menu alone, but each
    // change still reads the model, so an index the model does not have
    // still crashes.
    @IBOutlet @objc(_menu) private var menu: NSMenuItem?

    override func awakeFromNib() {
        it_betaAssert(Thread.isMainThread, "The Actions menu is built on the main thread only")
        iTermActionsDidChangeNotification.subscribe(self, selector: #selector(actionsDidChange(_:)))
        reload()
    }

    // Called by name for every change iTermActionsModel posts. The
    // notification's indexSet is read only for a deletion and a move, the
    // two kinds of change that set it. For the others it is nil, although
    // the header declares it nonnull.
    @objc(actionsDidChange:)
    func actionsDidChange(_ notification: iTermActionsDidChangeNotification) {
        it_betaAssert(Thread.isMainThread, "The Actions menu is changed on the main thread only")
        switch notification.mutationType {
        case .edit:
            reloadIndex(notification.index)
        case .deletion:
            deleteIndexes(notification.indexSet)
        case .insertion:
            insertAtIndex(notification.index)
        case .move:
            moveIndexes(notification.indexSet, to: notification.index)
        case .fullReplacement:
            reload()
        @unknown default:
            break
        }
    }

    private func reload() {
        menu?.submenu?.removeAllItems()
        for action in iTermActionsModel.sharedInstance().actions {
            add(action)
        }
    }

    // Every item in the submenu is made here, so that an item for an action
    // added or moved later works like one made by a full reload. The item's
    // action, applyAction:, has no target and goes up the responder chain,
    // and AppKit disables a menu item that has no action.
    private func itemForAction(_ action: iTermAction) -> NSMenuItem {
        let item = NSMenuItem(title: action.title,
                              action: #selector(NSResponder.applyAction(_:)),
                              keyEquivalent: "")
        item.representedObject = action
        return item
    }

    private func add(_ action: iTermAction) {
        let item = itemForAction(action)
        menu?.submenu?.addItem(item)
    }

    // Updates the item at index in place to show the model's action there.
    private func reloadIndex(_ index: Int) {
        let action = iTermActionsModel.sharedInstance().actions[index]
        let item = menu?.submenu?.item(at: index)
        item?.title = action.title
        item?.representedObject = action
    }

    // Removes the items at the given indexes, the highest first, so that
    // each removal leaves the indexes still to be removed unchanged.
    private func deleteIndexes(_ indexes: IndexSet) {
        for index in indexes.reversed() {
            menu?.submenu?.removeItem(at: index)
        }
    }

    private func insertAtIndex(_ index: Int) {
        let action = iTermActionsModel.sharedInstance().actions[index]
        let item = itemForAction(action)
        menu?.submenu?.insertItem(item, at: index)
    }

    // The model has already moved the actions at sourceIndexes so that they
    // now start at destinationIndex, in their old order. The items are moved
    // the same way by removing them and making new ones from the model.
    private func moveIndexes(_ sourceIndexes: IndexSet, to destinationIndex: Int) {
        deleteIndexes(sourceIndexes)
        for i in 0..<sourceIndexes.count {
            insertAtIndex(destinationIndex + i)
        }
    }
}
