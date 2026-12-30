//
//  ProfileTableRow.swift
//  iTerm
//
//  Created by George Nachman on 1/9/12.
//

import Foundation

// One row of a profile list. A row holds only its profile's GUID and the
// model the profile came from, and looks the profile up again each time it
// is asked, because the model replaces a profile's dictionary whenever the
// profile changes.
//
// ProfileModelWrapper sorts rows with sort descriptors whose keys are the
// list's column identifiers, so name, shortcut and command are read through
// key-value coding and must keep those names.
@objc(ProfileTableRow)
class ProfileTableRow: NSObject {
    // The values -default returns. Ascending order puts the default profile
    // before the others, which a BOOL or a "Yes"/"No" string would not do.
    private static let isDefault: Int32 = 1
    private static let isNotDefault: Int32 = 2

    // The GUID of the profile this row shows, read once from the profile the
    // row was made with.
    private let profileGUID: String?
    private let underlyingModel: ProfileModel?

    @objc(initWithBookmark:underlyingModel:)
    init(bookmark: NSDictionary?, underlyingModel: ProfileModel?) {
        profileGUID = bookmark?[KEY_GUID] as? String
        self.underlyingModel = underlyingModel
        super.init()
    }

    // The model's current dictionary for this row's GUID, or nil when the
    // model no longer has such a profile.
    @objc var bookmark: NSDictionary? {
        guard let underlyingModel else {
            return nil
        }
        // -[ProfileModel bookmarkWithGuid:] returns the model's own
        // dictionary. Swift imports its result as a Swift dictionary, and
        // converting it copies every entry into a new dictionary with a
        // different key order on each call, so the message is sent through
        // the runtime to get the model's object itself.
        let selector = #selector(ProfileModel.bookmark(withGuid:))
        // SWIFT-MIGRATION-SHIM: ProfileModel, still Objective-C, declares -bookmarkWithGuid: with a Profile (NSDictionary) result that Swift can call only by converting it; performSelector returns the object unretained.
        return underlyingModel.perform(selector, with: profileGUID)?.takeUnretainedValue() as? NSDictionary
    }

    // 1 when this row's profile is the shared model's default profile, and 2
    // otherwise, including when the row no longer has a profile.
    @objc func `default`() -> NSNumber {
        let defaultGUID = ProfileModel.sharedInstance()?.defaultBookmark()?[KEY_GUID] as? String
        guard let guid = bookmark?[KEY_GUID] as? String, let defaultGUID else {
            return NSNumber(value: Self.isNotDefault)
        }
        // GUIDs are compared as -isEqualToString: does, one UTF-16 unit at a
        // time; Swift's == would also match canonically equivalent text.
        let isDefault = (guid as NSString).isEqual(to: defaultGUID)
        return NSNumber(value: isDefault ? Self.isDefault : Self.isNotDefault)
    }

    @objc var name: String? {
        return bookmark?[KEY_NAME] as? String
    }

    @objc var shortcut: String? {
        return bookmark?[KEY_SHORTCUT] as? String
    }

    @objc var command: String? {
        return bookmark?[KEY_COMMAND_LINE] as? String
    }

    // The GUID of the profile the model holds now, or nil when it has none.
    @objc var guid: String? {
        return bookmark?[KEY_GUID] as? String
    }
}
