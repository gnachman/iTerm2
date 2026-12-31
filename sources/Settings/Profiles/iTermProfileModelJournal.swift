//
//  iTermProfileModelJournal.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/20/20.
//

import Foundation

/// The selectors and target that the items of a profiles menu send. The
/// creator sets them before handing the params to the menu controller.
@objc(iTermProfileModelJournalParams)
class iTermProfileModelJournalParams: NSObject {
    /// The action of a profile's menu item.
    @objc var selector: Selector?

    /// The action of a profile's menu item when Option is held.
    @objc var alternateSelector: Selector?

    /// The action of the item that opens every profile in a menu.
    @objc var openAllSelector: Selector?

    /// The action of the item that opens every profile in a menu when
    /// Option is held.
    @objc var alternateOpenAllSelector: Selector?

    /// The receiver of the actions above. The menu items hold their own
    /// reference to it, so the params do not keep it alive.
    @objc weak var target: AnyObject?
}

/// One change to the list of profiles: a profile added, a profile removed,
/// every profile removed, or a new default profile. ProfileModel records
/// these entries and posts them with its change notification, and the
/// profiles menus replay them to update their items.
@objc(BookmarkJournalEntry)
class BookmarkJournalEntry: NSObject {
    @objc private(set) var action: JournalAction

    /// The index of the profile in the model's list: where an added profile
    /// now is, or where a removed one was. The factory without an index
    /// gives 0.
    @objc private(set) var index: Int32

    /// The GUID of the profile the change is about, or nil when there is no
    /// such profile.
    @objc private(set) var guid: String?

    @objc private(set) var model: any iTermProfileModelJournalModel

    /// The profile's tags before the change was applied.
    @objc private(set) var tags: [Any]

    /// The factories accept a menu identifier but never store it, so this is
    /// always nil.
    @objc private var identifier: String?

    private init(action: JournalAction,
                 index: Int32,
                 guid: String?,
                 model: any iTermProfileModelJournalModel,
                 tags: [Any]) {
        self.action = action
        self.index = index
        self.guid = guid
        self.model = model
        self.tags = tags
        super.init()
    }

    /// Makes an entry with index 0.
    @objc(journalWithAction:bookmark:model:identifier:)
    class func journal(with action: JournalAction,
                       bookmark: [AnyHashable: Any]?,
                       model: any iTermProfileModelJournalModel,
                       identifier: String?) -> BookmarkJournalEntry {
        return journal(with: action,
                       bookmark: bookmark,
                       model: model,
                       index: 0,
                       identifier: identifier)
    }

    /// Makes an entry that records the index and the profile's GUID and
    /// tags as they are now. A profile with no tags gives an empty list of
    /// tags. The identifier argument is not stored.
    @objc(journalWithAction:bookmark:model:index:identifier:)
    class func journal(with action: JournalAction,
                       bookmark profile: [AnyHashable: Any]?,
                       model: any iTermProfileModelJournalModel,
                       index: Int32,
                       identifier: String?) -> BookmarkJournalEntry {
        return BookmarkJournalEntry(action: action,
                                    index: index,
                                    guid: profile?[KEY_GUID] as? String,
                                    model: model,
                                    tags: tags(of: profile))
    }

    // Every way the app writes a profile stores its tags as an array. A
    // profile whose tags are anything else is corrupt, and the app has
    // always stopped there rather than build menus from it.
    private static func tags(of profile: [AnyHashable: Any]?) -> [Any] {
        guard let value = profile?[KEY_TAGS] else {
            return []
        }
        guard let tags = value as? [Any] else {
            it_fatalError("The tags of a profile are a \(type(of: value)), not an array")
        }
        return tags
    }
}
