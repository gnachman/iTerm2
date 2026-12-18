//
//  ProfileSettingsTarget.swift
//  iTerm2
//
//  Decides which profile to show when a session opens settings for itself.
//

import Foundation

@objc(iTermProfileSettingsTarget)
final class ProfileSettingsTarget: NSObject {
    /// Whether to edit the session's own (divorced) profile in the Edit Session panel, rather than
    /// its original profile in Settings. Only when the session overrides one of the settings being
    /// edited: otherwise a change to the original profile is what takes effect, and it applies to
    /// every session using that profile.
    @objc(editsSessionProfileWhenDivorced:overriddenKeys:keys:)
    static func editsSessionProfile(isDivorced: Bool, overriddenKeys: Set<String>, keys: [String]) -> Bool {
        isDivorced && keys.contains { overriddenKeys.contains($0) }
    }
}
