//
//  SettingsRouter.swift
//  iTerm2
//
//  The one way to show the Settings window to the user. During the rewrite of Settings in code
//  (docs/settings-rewrite.md), this is where an advanced setting will choose between the classic
//  window and the new one, so callers don't need to know which is in use. For now it always opens
//  the classic window, exactly as callers used to.
//
//  Code that uses the classic window for other purposes (listing settings, toggling a setting
//  without showing the window, the Edit Session panel's bookkeeping) still talks to
//  PreferencePanel directly.
//

import AppKit

@objc(iTermSettingsRouter)
final class SettingsRouter: NSObject {
    private static var sharedPanel: PreferencePanel { PreferencePanel.sharedInstance() }

    /// The panel that edits a profile: the Edit Session panel for a session's own profile, or the
    /// shared Settings window.
    private static func profilePanel(editSession: Bool) -> PreferencePanel {
        editSession ? PreferencePanel.sessionsInstance() : PreferencePanel.sharedInstance()
    }

    /// Shows Settings, as the Settings… menu item does.
    @objc
    static func showSettings() {
        sharedPanel.run()
        sharedPanel.window?.makeKeyAndOrderFront(nil)
    }

    /// Shows Settings in front of other apps' windows too.
    @objc
    static func showSettingsInFrontOfOtherApps() {
        showSettings()
        sharedPanel.window?.orderFrontRegardless()
    }

    /// Shows Settings at the Profiles tab.
    @objc
    static func showProfiles() {
        sharedPanel.run()
        sharedPanel.window?.makeKeyAndOrderFront(nil)
        sharedPanel.selectProfilesTab()
    }

    /// Shows Settings and highlights the control for a global or profile setting.
    @objc(revealSettingWithKey:)
    static func revealSetting(key: String) {
        sharedPanel.openToPreference(withKey: key)
    }

    /// Shows a profile's settings at its General tab.
    @objc(editProfileWithGuid:)
    static func editProfile(guid: String) {
        sharedPanel.openToProfile(withGuid: guid,
                                  selectGeneralTab: true,
                                  tmux: false,
                                  scope: nil,
                                  showWindow: true)
        sharedPanel.window?.makeKeyAndOrderFront(nil)
    }

    /// Shows a profile's settings and highlights one of them.
    @objc(revealSettingWithKey:inProfileWithGuid:editSession:makeKey:)
    static func revealSetting(key: String, profileGuid: String, editSession: Bool, makeKey: Bool) {
        let panel = profilePanel(editSession: editSession)
        panel.openToProfile(withGuid: profileGuid, key: key)
        if makeKey {
            panel.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// Shows a profile's status bar settings, editing one component (or none if nil).
    @objc(editStatusBarComponentWithIdentifier:profileGuid:tmux:scope:editSession:)
    static func editStatusBarComponent(identifier: String?,
                                       profileGuid: String,
                                       tmux: Bool,
                                       scope: iTermVariableScope & iTermSessionScope,
                                       editSession: Bool) {
        let panel = profilePanel(editSession: editSession)
        panel.openToProfile(withGuid: profileGuid,
                            andEditComponentWithIdentifier: identifier,
                            tmux: tmux,
                            scope: scope)
        panel.window?.makeKeyAndOrderFront(nil)
    }

    /// Whether Settings is recording a new app hotkey: its window is key and the app hotkey field
    /// has keyboard focus. Pressing the current hotkey then goes to the field instead of hiding or
    /// showing windows.
    @objc
    static var isRecordingAppHotkey: Bool {
        let panel = sharedPanel
        // Don't load the Settings window just to check whether it's in use: if it was never
        // loaded, it can't be. Loading it needlessly also surfaces a damaged bundle (e.g., after
        // the app was replaced while running) on an unrelated keystroke.
        guard panel.isWindowLoaded, let window = panel.window, window == NSApp.keyWindow else {
            return false
        }
        return window.firstResponder == panel.hotkeyField()
    }

    /// Shows the Edit Session panel for a session's own (divorced) profile.
    @objc(editSessionProfileWithGuid:selectGeneralTab:tmux:scope:makeKey:)
    static func editSessionProfile(guid: String,
                                   selectGeneralTab: Bool,
                                   tmux: Bool,
                                   scope: (iTermVariableScope & iTermSessionScope)?,
                                   makeKey: Bool) {
        let panel = PreferencePanel.sessionsInstance()
        panel.openToProfile(withGuid: guid,
                            selectGeneralTab: selectGeneralTab,
                            tmux: tmux,
                            scope: scope,
                            showWindow: true)
        if makeKey {
            panel.window?.makeKeyAndOrderFront(nil)
        }
    }
}
