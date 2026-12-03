//
//  iTermOpenQuicklyWindowController+ChangeProfile.swift
//  iTerm2
//

import Foundation

extension iTermOpenQuicklyWindowController {
    /// Switches `session` to the shared profile `profile`, as Open Quickly's
    /// change-profile command does. A session renamed for itself alone keeps
    /// that name; any other session takes the new profile's name.
    @objc(changeProfileOfSession:toProfile:)
    func changeProfile(of session: PTYSession, to profile: [AnyHashable: Any]) {
        if !session.setProfile(profile, preservingName: session.hasNameOfItsOwn) {
            DLog("Could not switch \(session) to a profile whose type differs from its own")
        }
    }
}
