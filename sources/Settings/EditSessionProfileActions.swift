//
//  EditSessionProfileActions.swift
//  iTerm2
//
//  What Edit Session does between a session's own profile and the shared profiles: use a shared
//  profile's settings, or copy the session's settings to a shared profile. Shared by the classic
//  Edit Session panel and the new Edit Session window's General page.
//

import AppKit

@objc(iTermEditSessionProfileActions)
final class EditSessionProfileActions: NSObject {
    /// Makes a session use a shared profile's settings. The session's profile keeps its guid, its
    /// name if it was renamed, and its protection from automatic profile switching if it had it.
    @objc(useProfileWithGuid:forSessionProfileWithGuid:)
    static func useProfile(guid: String, forSessionProfileWithGuid sessionGuid: String) {
        guard let shared = ProfileModel.sharedInstance().bookmark(withGuid: guid),
              let sessions = ProfileModel.sessionsInstance(),
              let session = sessions.bookmark(withGuid: sessionGuid) else {
            DLog("No profile \(guid) or session profile \(sessionGuid)")
            return
        }
        let preventAPS = iTermProfilePreferences.bool(forKey: KEY_PREVENT_APS, inProfile: session)
        DLog("Session profile \(sessionGuid) uses profile \(guid)")
        sessions.setProfilePreservingGuidWithGuid(sessionGuid,
                                                  fromProfile: shared,
                                                  overrides: preventAPS ? [KEY_PREVENT_APS: true] : [:])
    }

    /// Asks, then replaces a shared profile's settings with a session's.
    @objc(copySessionProfile:toProfileWithGuid:window:)
    static func copy(sessionProfile: [AnyHashable: Any], toProfileWithGuid guid: String, window: NSWindow?) {
        let model = ProfileModel.sharedInstance()!
        guard let destination = model.bookmark(withGuid: guid) else {
            DLog("No profile \(guid)")
            return
        }
        let name = iTermProfilePreferences.string(forKey: KEY_NAME, inProfile: destination) ?? ""
        let selection = iTermWarning.show(
            withTitle: String(localized: "ProfilePreferences.ReplaceProfileConfirmation",
                              defaultValue: "Replace profile “\(name)” with the current session's settings?",
                              comment: "Confirmation prompt when copying current settings to a profile. %@ is the destination profile name."),
            actions: [String(localized: "ProfilePreferences.Replace", defaultValue: "Replace", comment: "Button to replace a profile"),
                      iTermLocalizedCancel()],
            identifier: "NoSyncReplaceProfileWarning",
            silenceable: .kiTermWarningTypePermanentlySilenceable,
            window: window)
        if selection == .kiTermWarningSelection1 {
            return
        }
        DLog("Copy session profile \(sessionProfile[KEY_GUID] ?? "nil") to \(guid)")
        // Edits to a dynamic profile that iTerm2 can't write back are lost when it's reloaded.
        ProfileDynamicWarning.showIfNeeded(for: destination, window: window)
        model.setBookmark(profile(copying: sessionProfile, to: destination), withGuid: guid)
        NotificationCenter.default.post(name: NSNotification.Name(kReloadAllProfiles), object: nil)
        iTermUserDefaults.userDefaults().set(model.rawData, forKey: "New Bookmarks")
    }

    /// What a shared profile becomes when a session's settings are copied to it: the session's
    /// settings, with the shared profile's name and guid and without what means something only
    /// for that session.
    static func profile(copying source: [AnyHashable: Any],
                        to destination: [AnyHashable: Any]) -> [AnyHashable: Any] {
        var result = source
        result[KEY_GUID] = destination[KEY_GUID]
        result[KEY_NAME] = destination[KEY_NAME]
        result[KEY_ORIGINAL_GUID] = nil
        result[KEY_SESSION_HOTKEY] = nil
        if let triggers = result[KEY_TRIGGERS] as? [[AnyHashable: Any]] {
            // Performance stats are only meaningful for this session.
            result[KEY_TRIGGERS] = triggers.map { trigger in
                var copy = trigger
                copy[kTriggerPerformanceKey] = nil
                return copy
            }
        }
        return result
    }
}
