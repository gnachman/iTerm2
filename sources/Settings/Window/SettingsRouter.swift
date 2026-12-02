//
//  SettingsRouter.swift
//  iTerm2
//
//  The one way to show the Settings window to the user. During the rewrite of Settings in code
//  (docs/settings-rewrite.md), the useNewSettingsWindow advanced setting chooses between the
//  classic window and the new one, so callers don't need to know which is in use. Only Settings…
//  opens the new window so far; everything that goes to a particular setting or profile still
//  opens the classic window. Only one of them is open at a time, for the ways of opening Settings
//  that come through here. Edit Session is the exception: it's a window of its own, which can be
//  open alongside either.
//
//  The Edit Session panel's bookkeeping (following the current session, refreshing it, closing
//  it) also comes through here, so a new Edit Session window can take its place. Code that uses
//  the classic window for other purposes (listing settings, toggling a setting without showing
//  the window) still talks to PreferencePanel directly.
//

import AppKit

@objc(iTermSettingsRouter)
final class SettingsRouter: NSObject {
    private static var sharedPanel: PreferencePanel { PreferencePanel.sharedInstance() }
    private static var newWindowIfMade: SettingsWindowController?

    private static var usesNewWindow: Bool { iTermAdvancedSettingsModel.useNewSettingsWindow() }

    /// The new Settings window, made the first time it's needed.
    static var newWindow: SettingsWindowController {
        if let newWindowIfMade {
            return newWindowIfMade
        }
        let controller = SettingsWindowController(tree: SettingsNavigation.tree)
        controller.openClassic = { location in
            openClassic(at: location)
        }
        newWindowIfMade = controller
        return controller
    }

    /// Closes the new window before the classic one opens.
    private static func closeNewWindow() {
        newWindowIfMade?.close()
    }

    /// Opens the classic window at a page that isn't in the new window yet.
    static func openClassic(at location: SettingsClassicLocation) {
        defer {
            // Only now, so a failure to open the classic window doesn't leave neither open.
            if sharedPanel.windowIfLoaded?.isVisible == true {
                closeNewWindow()
            }
        }
        switch location {
        case .inProfile(let guid, .setting(let key)):
            sharedPanel.openToProfile(withGuid: guid, key: key)
        case .inProfile(let guid, _):
            // The pane, on whichever of its tabs was last shown (as .pane(.profiles) does).
            sharedPanel.openToProfile(withGuid: guid, selectGeneralTab: false, tmux: false, scope: nil, showWindow: true)
        case .setting(let key):
            sharedPanel.openToPreference(withKey: key)
            if sharedPanel.windowIfLoaded?.isVisible != true {
                // The classic window's search didn't find the key (for example, a profile setting
                // hidden for the selected profile's type). Show the window anyway.
                DLog("Classic Settings has no search result for \(key)")
                sharedPanel.run()
                sharedPanel.window?.makeKeyAndOrderFront(nil)
            }
        case .pane(let pane):
            sharedPanel.run()
            sharedPanel.window?.makeKeyAndOrderFront(nil)
            switch pane {
            case .general: sharedPanel.showGlobalTabView(nil)
            case .appearance: sharedPanel.showAppearanceTabView(nil)
            case .profiles: sharedPanel.showProfilesTabView(nil)
            case .keys: sharedPanel.showKeyboardTabView(nil)
            case .pointer: sharedPanel.showMouseTabView(nil)
            case .arrangements: sharedPanel.showArrangementsTabView(nil)
            case .advanced: sharedPanel.showAdvancedTabView(nil)
            case .shortcuts: sharedPanel.showShortcutsTabView(nil)
            }
        }
    }

    /// The panel that edits a profile: the Edit Session panel for a session's own profile, or the
    /// shared Settings window.
    private static func profilePanel(editSession: Bool) -> PreferencePanel {
        editSession ? PreferencePanel.sessionsInstance() : PreferencePanel.sharedInstance()
    }

    /// Shows Settings, as the Settings… menu item does.
    @objc
    static func showSettings() {
        if usesNewWindow {
            // Close the classic window if it's open, but don't load it just to close it, and
            // keep it loaded if it's hidden: search uses it, and loading it again is slow.
            // (A hidden app's windows aren't visible, so close it then too, to be safe.)
            if let classic = sharedPanel.windowIfLoaded,
               classic.isVisible || classic.isMiniaturized || NSApp.isHidden {
                classic.close()
            }
            // As the classic window does, so Settings from the status bar menu takes key focus.
            NSApp.activate(ignoringOtherApps: true)
            newWindow.showWindow(nil)
            return
        }
        closeNewWindow()
        sharedPanel.run()
        sharedPanel.window?.makeKeyAndOrderFront(nil)
    }

    /// Shows Settings in front of other apps' windows too.
    @objc
    static func showSettingsInFrontOfOtherApps() {
        showSettings()
        if usesNewWindow {
            newWindow.window?.orderFrontRegardless()
        } else {
            sharedPanel.window?.orderFrontRegardless()
        }
    }

    /// Shows Settings at the Profiles tab.
    @objc
    static func showProfiles() {
        closeNewWindow()
        sharedPanel.run()
        sharedPanel.window?.makeKeyAndOrderFront(nil)
        sharedPanel.selectProfilesTab()
    }

    /// Shows Settings and highlights the control for a global or profile setting.
    @objc(revealSettingWithKey:)
    static func revealSetting(key: String) {
        closeNewWindow()
        sharedPanel.openToPreference(withKey: key)
    }

    /// Shows a profile's settings at its General tab.
    @objc(editProfileWithGuid:)
    static func editProfile(guid: String) {
        closeNewWindow()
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
        if !editSession {
            closeNewWindow()
        }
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
        if !editSession {
            closeNewWindow()
        }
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

    // MARK: - Edit Session bookkeeping

    private static var editSessionPanel: PreferencePanel { PreferencePanel.sessionsInstance() }

    /// Whether Edit Session has been opened. Once it has, it follows the current session, even
    /// after its window is closed.
    @objc
    static var editSessionIsLoaded: Bool {
        editSessionPanel.isWindowLoaded
    }

    /// Whether Edit Session's window is on screen.
    @objc
    static var editSessionIsVisible: Bool {
        editSessionPanel.windowIfLoaded?.isVisible == true
    }

    /// The guid of the session profile Edit Session is editing, if any.
    @objc
    static var editSessionProfileGuid: String? {
        editSessionPanel.currentProfileGuid
    }

    /// Shows the latest values of the session profile Edit Session is editing, after something
    /// other than Edit Session changed it.
    @objc
    static func editSessionProfileDidChange() {
        editSessionPanel.underlyingProfileDidChange()
    }

    /// Closes Edit Session's window, if it's loaded.
    @objc
    static func closeEditSession() {
        editSessionPanel.windowIfLoaded?.close()
    }
}
