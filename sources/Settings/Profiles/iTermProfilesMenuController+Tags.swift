//
//  iTermProfilesMenuController+Tags.swift
//  iTerm2SharedARC
//

import AppKit

extension iTermProfilesMenuController {
    /// Updates the tags of a profiles menu's items for a journal entry.
    /// +applyJournal:toMenu:startingAtItem:params: calls this for each entry,
    /// before it adds or removes the entry's items.
    ///
    /// The tag of each item that opens a profile is the profile's index in
    /// the model's list, and the menu puts an added profile's item before
    /// the first item whose tag is greater than the new profile's index. An
    /// addition moves each profile after it one place down the list and a
    /// removal moves each one up, so the tags of their items change by one
    /// in the same direction. Without this update, a profile added later
    /// would be placed using out-of-date indexes. The items updated are
    /// those from `skip` up to the first separator, which is where the menu
    /// keeps its profile items, and those in the tag submenus among them, at
    /// every depth. The items before `skip`, and the separator and Open All
    /// items after the profile items, are left alone.
    @objc(updateTagsOfProfileItemsInMenu:startingAtItem:forJournalEntry:)
    static func updateTagsOfProfileItems(in menu: NSMenu,
                                         startingAtItem skip: Int32,
                                         for entry: BookmarkJournalEntry) {
        switch entry.action {
        case JOURNAL_ADD:
            addToTags(of: menu,
                      startingAt: numericCast(skip),
                      atLeast: numericCast(entry.index),
                      delta: 1)
        case JOURNAL_REMOVE:
            addToTags(of: menu,
                      startingAt: numericCast(skip),
                      atLeast: numericCast(entry.index) + 1,
                      delta: -1)
        default:
            break
        }
    }

    // Adds delta to the tag of each profile item in the menu whose tag is at
    // least minimum, and does the same in each tag submenu.
    private static func addToTags(of menu: NSMenu, startingAt skip: Int, atLeast minimum: Int, delta: Int) {
        for item in menu.items.dropFirst(skip) {
            if item.isSeparatorItem {
                break
            }
            if let submenu = item.submenu {
                addToTags(of: submenu, startingAt: 0, atLeast: minimum, delta: delta)
            } else if item.tag >= minimum {
                item.tag += delta
            }
        }
    }
}
