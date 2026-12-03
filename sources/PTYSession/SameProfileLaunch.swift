//
//  SameProfileLaunch.swift
//  iTerm2
//

import Foundation

// Starts a new session with a profile looked up by GUID, which may be a profile in Settings or a
// session's own modified copy of its profile. Launch the session with `profile`, then pass it to
// `sessionDidLaunch(_:)`.
//
// A session's modified copy (the session is divorced) gets the treatment Shell > New Tab with
// Current Profile gives it. Its GUID belongs to that session alone, so `profile` carries a fresh
// one. Once the new session exists it is divorced too, so it keeps the local changes and still
// follows later edits to the shared profile for the settings nobody changed locally.
@objc(iTermSameProfileLaunch)
final class SameProfileLaunch: NSObject {
    @objc let profile: [AnyHashable: Any]
    private let divorce: Bool

    // Returns nil if no profile has the GUID.
    @objc(initWithGUID:)
    init?(guid: String) {
        if let shared = ProfileModel.sharedInstance().bookmark(withGuid: guid) {
            profile = shared
            divorce = false
        } else if let sessionCopy = ProfileModel.sessionsInstance().bookmark(withGuid: guid) {
            profile = ProfileModel.profileForCreatingNewSessionBased(on: sessionCopy)
            divorce = true
        } else {
            return nil
        }
        super.init()
    }

    @objc(sessionDidLaunch:)
    func sessionDidLaunch(_ session: PTYSession) {
        guard divorce else {
            return
        }
        session.divorceAddressBookEntryFromPreferences()
        session.refreshOverriddenFields()
    }
}
