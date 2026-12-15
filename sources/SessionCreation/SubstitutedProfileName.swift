//
//  SubstitutedProfileName.swift
//  iTerm2SharedARC
//
//  A profile's name can have variables like $$USER$$ whose values come from a URL or from the user.
//  The name is used two ways. Most code takes it literally (for example, to set $ITERM_PROFILE), but
//  it is also the default format for the session's name, which is an interpolated string. Values have
//  to be escaped for the second use but not for the first. The profile's name is the literal one.
//  When the interpolated string differs, it is kept beside it in the session's copy of the profile
//  so that it also survives restoring, duplicating, and splitting the session.
//

import Foundation

@objc(iTermSubstitutedProfileName)
class SubstitutedProfileName: NSObject {
    // This is not a real setting. It is only found in the profiles of sessions. The value is a
    // dictionary. Its format applies only while the profile's name is equal to its name, so it has
    // no effect after the profile is renamed.
    @objc static let profileKey = "Substituted Name"

    private enum Key {
        static let name = "Name"
        static let format = "Format"
    }

    // The interpolated string to use for a profile's name.
    @objc(formatForName:profile:)
    static func format(forName name: String?, profile: [AnyHashable: Any]?) -> String? {
        guard let name,
              let saved = profile?[profileKey] as? [String: Any],
              saved[Key.name] as? String == name,
              let format = saved[Key.format] as? String else {
            return name
        }
        return format
    }

    // The values to copy from a session's profile for another profile to have the same name. Copying
    // only the name would make its substituted values part of an interpolated string.
    @objc(nameValuesInProfile:)
    static func nameValues(in profile: [AnyHashable: Any]) -> [String: Any] {
        var values = [String: Any]()
        for key in [KEY_NAME, profileKey] {
            values[key] = profile[key]
        }
        return values
    }

    // The values to set in a session's profile to replace the variables in its name.
    @objc(profileValuesForName:profile:substitutions:)
    static func profileValues(name: String,
                              profile: [AnyHashable: Any]?,
                              substitutions: [String: String]?) -> [String: Any] {
        let literalName: String = substitutions.map {
            (name as NSString).performingSubstitutions($0)
        } ?? name
        let originalFormat = format(forName: name, profile: profile) ?? name
        let newFormat: String = (originalFormat as NSString).interpolatedString(byPerformingSubstitutions: substitutions)
        guard newFormat != literalName else {
            // Don't mention a key the profile lacks because that looks like a change to the profile.
            return profile?[profileKey] == nil
                ? [KEY_NAME: literalName]
                : [KEY_NAME: literalName, profileKey: NSNull()]
        }
        return [KEY_NAME: literalName,
                profileKey: [Key.name: literalName, Key.format: newFormat]]
    }
}
