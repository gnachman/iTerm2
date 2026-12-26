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
    /// Makes the session whose profile has guid `sessionGuid` use a shared profile: see
    /// useProfile(guid:for:).
    @objc(useProfileWithGuid:forSessionProfileWithGuid:)
    static func useProfile(guid: String, forSessionProfileWithGuid sessionGuid: String) {
        if let session = iTermController.sharedInstance()?.allSessions().first(where: {
            ($0.profile?[KEY_GUID] as? String) == sessionGuid
        }) {
            useProfile(guid: guid, for: session)
            return
        }
        // No session has it (it just closed): change its profile, which no one follows now.
        guard let shared = ProfileModel.sharedInstance().bookmark(withGuid: guid),
              let sessions = ProfileModel.sessionsInstance(),
              let sessionProfile = sessions.bookmark(withGuid: sessionGuid) else {
            DLog("No profile \(guid) or session profile \(sessionGuid)")
            return
        }
        let preventAPS = iTermProfilePreferences.bool(forKey: KEY_PREVENT_APS, inProfile: sessionProfile)
        DLog("No session with profile \(sessionGuid); its profile uses \(guid)")
        sessions.setProfilePreservingGuidWithGuid(sessionGuid,
                                                  fromProfile: shared,
                                                  overrides: preventAPS ? [KEY_PREVENT_APS: true] : [:])
    }

    /// Makes a session use a shared profile's settings and follow the profile from then on, so
    /// later edits to it reach the session. The session keeps a name the user gave it (one that
    /// differs from the profile it came from) and its protection from automatic profile
    /// switching if it had it. As Automatic Profile Switching and Open Quickly switch a session.
    /// `editSession` shows Edit Session for the session's new copy of its profile (tests replace
    /// it).
    static func useProfile(guid: String, for session: PTYSession,
                           editSession: (PTYSession, String) -> Void = showEditSession) {
        guard let shared = ProfileModel.sharedInstance().bookmark(withGuid: guid),
              let current = session.profile else {
            DLog("No profile \(guid), or the session has none")
            return
        }
        let preventAPS = iTermProfilePreferences.bool(forKey: KEY_PREVENT_APS, inProfile: current)
        let preserveName: Bool
        if session.isDivorced,
           let originalGuid = current[KEY_ORIGINAL_GUID] as? String,
           let original = ProfileModel.sharedInstance().bookmark(withGuid: originalGuid) {
            preserveName = (original[KEY_NAME] as? String) != (current[KEY_NAME] as? String)
        } else {
            preserveName = false
        }
        DLog("Session uses profile \(guid), preserving name: \(preserveName), preventing APS: \(preventAPS)")
        // Following the new profile before anything is compared with the old one: otherwise every
        // setting the two profiles differ in would count as the session's own.
        // The name is kept below, as the session's own: kept by the switch, it would be the
        // profile's, and the profile's next edit would replace it.
        guard session.setProfile(shared, preservingName: false) else {
            DLog("Can't switch to profile \(guid): its type differs from the session's")
            return
        }
        // What's the session's own: kept when the profile is edited later.
        var own = [AnyHashable: Any]()
        if preventAPS {
            own[KEY_PREVENT_APS] = true
        }
        if preserveName {
            for (key, value) in SubstitutedProfileName.nameValues(in: current) {
                own[key] = value
            }
        }
        if !own.isEmpty {
            session.setSessionSpecificProfileValues(own)
        }
        if preserveName {
            // As renaming the session did: its title shows the name it was given.
            session.enableNameTitleComponentIfPossible()
        }
        // Edit Session edits a copy of the session's profile, which the switch left behind: have
        // it edit the session's copy now, as when it was opened.
        editSession(session, session.divorceAddressBookEntryFromPreferences())
    }

    /// As opening Edit Session for a session does, without making it key or changing its page,
    /// and without its trigger statistics: written to the session's profile, they would make its
    /// triggers its own, no longer following the profile's.
    private static func showEditSession(_ session: PTYSession, guid: String) {
        SettingsRouter.editSessionProfile(guid: guid,
                                          selectGeneralTab: false,
                                          tmux: session.isTmuxClient,
                                          scope: session.variablesScope,
                                          makeKey: false)
    }

    /// Asks, then replaces a shared profile's settings with a session's.
    @objc(copySessionProfile:toProfileWithGuid:window:)
    static func copy(sessionProfile: [AnyHashable: Any], toProfileWithGuid guid: String, window: NSWindow?) {
        copy(sessionProfile: sessionProfile, toProfileWithGuid: guid, window: window,
             model: ProfileModel.sharedInstance())
    }

    /// As above, for a profile in `model` (tests use their own).
    static func copy(sessionProfile: [AnyHashable: Any], toProfileWithGuid guid: String, window: NSWindow?,
                     model: ProfileModel) {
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
        ProfileDynamicWarning.showIfNeeded(for: destination, model: model, window: window)
        // Again, since the warning can mark it rewritable.
        let current = model.bookmark(withGuid: guid) ?? destination
        model.setBookmark(profile(copying: sessionProfile, to: current), withGuid: guid)
        NotificationCenter.default.post(name: NSNotification.Name(kReloadAllProfiles), object: nil)
        // Saves the profiles to user defaults.
        model.flush()
    }

    /// What says whether a profile is dynamic and where it came from. A session's copy has its
    /// original profile's, which would make a profile it's copied to dynamic (and removed as an
    /// orphan on the next reload) or undo its being marked rewritable.
    static let dynamicProfileKeys = [KEY_DYNAMIC_PROFILE,
                                     KEY_DYNAMIC_PROFILE_FILENAME,
                                     KEY_DYNAMIC_PROFILE_REWRITABLE,
                                     KEY_DYNAMIC_PROFILE_PARENT_NAME,
                                     KEY_DYNAMIC_PROFILE_PARENT_GUID]

    /// What a shared profile becomes when a session's settings are copied to it: the session's
    /// settings, with the shared profile's name, guid and dynamic profile keys and without what
    /// means something only for that session.
    static func profile(copying source: [AnyHashable: Any],
                        to destination: [AnyHashable: Any]) -> [AnyHashable: Any] {
        var result = source
        result[KEY_GUID] = destination[KEY_GUID]
        result[KEY_NAME] = destination[KEY_NAME]
        for key in dynamicProfileKeys {
            result[key] = destination[key]
        }
        result[KEY_ORIGINAL_GUID] = nil
        result[SubstitutedProfileName.profileKey] = nil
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
