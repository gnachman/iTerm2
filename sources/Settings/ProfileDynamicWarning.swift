//
//  ProfileDynamicWarning.swift
//  iTerm2
//
//  Warns that an edit to a dynamic profile will be lost, since dynamic profiles are reloaded
//  from their files, unless the profile is marked as rewritable. Both Settings windows show it.
//

import AppKit

@objc(iTermProfileDynamicWarning)
final class ProfileDynamicWarning: NSObject {
    /// Shows the warning if `profile`, in `model`, is a dynamic profile iTerm2 can't write back.
    /// A session's own profile (in the sessions model) is a copy that is never reloaded from the
    /// file, so its edits aren't lost, even though it's still marked dynamic.
    @objc(showIfNeededForProfile:model:window:)
    static func showIfNeeded(for profile: [AnyHashable: Any], model: ProfileModel, window: NSWindow?) {
        _ = showIfNeeded(for: profile, model: model, window: window, silenceable: true)
    }

    /// Returns whether it marked the profile as rewritable. That changes only the file. The model
    /// catches up when dynamic profiles are next reloaded. Pass false for `silenceable` when the
    /// user asked for a change that can't be made without an answer, so a remembered one doesn't
    /// make it look like nothing happened.
    static func showIfNeeded(for profile: [AnyHashable: Any],
                             model: ProfileModel,
                             window: NSWindow?,
                             silenceable: Bool) -> Bool {
        guard model !== ProfileModel.sessionsInstance() else {
            return false
        }
        let dictionary = profile as NSDictionary
        guard let guid = profile[KEY_GUID] as? String,
              dictionary.profileIsDynamic,
              !iTermProfilePreferences.bool(forKey: KEY_DYNAMIC_PROFILE_REWRITABLE, inProfile: profile) else {
            return false
        }
        let profileName = profile[KEY_NAME] as? String ?? String(localized: "ProfilePreferences.UnknownProfileName",
            defaultValue: "(unknown name)",
            comment: "Placeholder shown when a profile has no name")
        let format = String(localized: "ProfilePreferences.DynamicProfileWarningFormat",
            defaultValue: "The selected profile, “%@”, is a dynamic profile. These are generally only edited by hand.\n\niTerm2 is now able to write changes back to dynamic profiles when they are marked as “rewritable“. Rewriting can cause the order of values to change.",
            comment: "Warning about editing a dynamic profile. %@ is the profile name.")
        let revealInFinder = String(localized: "ProfilePreferences.RevealInFinder",
                                               defaultValue: "Reveal in Finder",
                                               comment: "Button to reveal a profile in Finder")
        let warning = iTermWarning()
        warning.title = String(format: format, profileName)
        warning.actionLabels = [String(localized: "ProfilePreferences.MarkAsRewritable",
                                                  defaultValue: "Mark as Rewritable",
                                                  comment: "Button to mark a dynamic profile as rewritable"),
                                revealInFinder,
                                iTermLocalizedCancel()]
        warning.identifier = "NoSyncDynamicProfileChangeWillBeLost"
        let warningType: iTermWarningType = silenceable ? .kiTermWarningTypeTemporarilySilenceable : .kiTermWarningTypePersistent
        warning.warningType = warningType
        warning.heading = String(localized: "ProfilePreferences.ChangesWillBeLost",
                                            defaultValue: "Changes Will Be Lost",
                                            comment: "Heading for the dynamic profile warning")
        warning.window = window
        // A one-time navigation action, which shouldn't be remembered.
        warning.doNotRememberLabels = [revealInFinder]
        warning.notOfferedRemotelyLabels = [revealInFinder]
        switch warning.runModal() {
        case .kiTermWarningSelection0:
            if iTermDynamicProfileManager.sharedInstance().markProfileRewritable(withGuid: guid) {
                return true
            }
            showFailure(profileName: profileName,
                        file: profile[KEY_DYNAMIC_PROFILE_FILENAME] as? String,
                        warningType: warningType,
                        window: window)
            return false
        case .kiTermWarningSelection1:
            iTermDynamicProfileManager.sharedInstance().revealProfile(withGUID: guid)
            return false
        default:
            return false
        }
    }

    private static func showFailure(profileName: String, file: String?, warningType: iTermWarningType, window: NSWindow?) {
        let warning = iTermWarning()
        warning.heading = String(localized: "ProfilePreferences.CouldNotMarkRewritableHeading",
                                 defaultValue: "Couldn’t Change Dynamic Profile",
                                 comment: "Heading of the alert shown when iTerm2 can’t write to the file of a dynamic profile")
        let explanation = String(localized: "ProfilePreferences.CouldNotMarkRewritableBody",
                                 defaultValue: "iTerm2 couldn’t mark “\(profileName)” as rewritable. Make sure that you have permission to change its file and that the file still contains the profile.",
                                 comment: "Body of the alert shown when iTerm2 can’t write to the file of a dynamic profile after the user clicked Mark as Rewritable. %@ is the profile name. The path to the file may follow on its own line.")
        warning.title = [explanation, file].compactMap { $0 }.joined(separator: "\n\n")
        warning.actionLabels = [iTermLocalizedOK()]
        warning.identifier = "NoSyncCouldNotMarkDynamicProfileRewritable"
        warning.warningType = warningType
        warning.window = window
        warning.runModal()
    }
}
