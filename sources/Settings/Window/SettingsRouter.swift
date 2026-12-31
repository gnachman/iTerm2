//
//  SettingsRouter.swift
//  iTerm2
//
//  The one way to show the Settings window to the user. The useNewSettingsWindow advanced setting
//  chooses between the new window, which has every page (docs/settings-rewrite.md), and the
//  classic one, so callers don't need to know which is in use. With the new window in use, going
//  to a setting or profile opens it there, and the classic window only for a setting the new
//  window doesn't have. Only one of them is open at a time, for the ways of opening Settings that
//  come through here. Edit Session is the exception: it's a window of its own, which can be open
//  alongside either.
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
            addSwitchToNewWindow()
            closeNewWindowIfClassicIsShown()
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
            showNewWindow(makeKey: true)
            return
        }
        closeNewWindow()
        sharedPanel.run()
        addSwitchToNewWindow()
        sharedPanel.window?.makeKeyAndOrderFront(nil)
    }

    /// Shows the new window in place of the classic one. Without `makeKey`, it's ordered front
    /// without taking key focus from what has it.
    private static func showNewWindow(makeKey: Bool) {
        iTermUserDefaults.userDefaults().set(true, forKey: hasUsedNewWindowKey)
        // Close the classic window if it's open, but don't load it just to close it, and
        // keep it loaded if it's hidden: search uses it, and loading it again is slow.
        // (A hidden app's windows aren't visible, so close it then too, to be safe.)
        if let classic = sharedPanel.windowIfLoaded,
           classic.isVisible || classic.isMiniaturized || NSApp.isHidden {
            classic.close()
        }
        let controller = newWindow
        if controller.window?.isVisible != true {
            controller.moveAside(from: newEditSessionIfMade?.window)
        }
        guard makeKey else {
            controller.window?.orderFront(nil)
            return
        }
        // As the classic window does, so Settings from the status bar menu takes key focus.
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
    }

    /// The classic window's search menu offers switching to the new window once it's been used;
    /// this adds it to a classic window loaded before then (the new window's search loads it).
    private static func addSwitchToNewWindow() {
        guard offersNewWindow, sharedPanel.windowIfLoaded != nil else {
            return
        }
        sharedPanel.updateSearchOptionsMenu()
    }

    /// Whether the new window has been shown: the classic window offers to switch to it only
    /// then, to someone who has chosen the classic window after trying the new one.
    private static let hasUsedNewWindowKey = "NoSyncHasUsedNewSettingsWindow"

    @objc static var offersNewWindow: Bool {
        iTermUserDefaults.userDefaults().bool(forKey: hasUsedNewWindowKey)
    }

    /// From the classic window's search menu: the new window from now on.
    @objc static func switchToNewWindow() {
        DLog("Switch to the new Settings window")
        iTermAdvancedSettingsModel.setUseNewSettingsWindow(true)
        showSettings()
    }

    /// From the new window's options menu: the classic window from now on, where the new window was
    /// (the tab with the page's first setting), if it can tell.
    static func switchToClassicWindow() {
        DLog("Switch to the classic Settings window")
        iTermAdvancedSettingsModel.setUseNewSettingsWindow(false)
        guard let controller = newWindowIfMade,
              let place = controller.selectedPlace,
              case .page(let page) = place.content,
              let location = classicLocation(of: page,
                                             profileGuid: controller.profileGuid,
                                             classicSettings: classicSettingKeys()) else {
            showSettings()
            return
        }
        openClassic(at: location)
    }

    /// The keys of the settings the classic window has controls for.
    private static func classicSettingKeys() -> Set<String> {
        // Its settings are known once its window is loaded.
        _ = sharedPanel.window
        return Set(sharedPanel.allSettings().map(\.info.key))
    }

    /// Where a page of the new window is in the classic window: its own place there if it names
    /// one, or else the first of its settings that the classic window has (some, such as AI's,
    /// are kept elsewhere or edited by a sheet there). Nil if neither, or if it's in a profile
    /// and no profile is chosen.
    static func classicLocation(of page: SettingsPage.Type,
                                profileGuid: String?,
                                classicSettings: Set<String>) -> SettingsClassicLocation? {
        let key: String
        let scope: SettingReference.Scope
        if let searchKey = page.classicSearchKey {
            key = searchKey
            scope = page.scope
        } else if let setting = page.init().define().editedSettings.first(where: { classicSettings.contains($0.name) }) {
            // A profile page can have a global setting too (Text's bidi), so it's the setting's.
            key = setting.name
            scope = setting.scope
        } else {
            DLog("No place in the classic window for \(page.identifier)")
            return nil
        }
        switch scope {
        case .global:
            return .setting(key)
        case .profile:
            guard let profileGuid else {
                return nil
            }
            return .inProfile(profileGuid, .setting(key))
        }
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
        if usesNewWindow {
            showNewWindow(makeKey: true)
            newWindow.select(identifierPath: ["profiles", ProfilesGeneralPage.identifier])
            return
        }
        sharedPanel.run()
        sharedPanel.window?.makeKeyAndOrderFront(nil)
        sharedPanel.selectProfilesTab()
        closeNewWindowIfClassicIsShown()
    }

    /// Closes the new window once the classic one is on screen, and not before, so a failure to
    /// open the classic window doesn't leave neither open.
    private static func closeNewWindowIfClassicIsShown() {
        if sharedPanel.windowIfLoaded?.isVisible == true {
            closeNewWindow()
        }
    }

    /// Shows Settings and highlights the control for a global or profile setting (for the profile
    /// chosen), in the new window if it's in use and has the setting.
    @objc(revealSettingWithKey:)
    static func revealSetting(key: String) {
        if usesNewWindow, SettingsWindowController.place(forKey: key, in: SettingsNavigation.tree) != nil {
            showNewWindow(makeKey: true)
            newWindow.reveal(settingKey: key)
            return
        }
        openClassic(at: .setting(key))
    }

    /// Highlights a setting in the classic window, for a page the classic window shows.
    static func revealSettingInClassicWindow(key: String) {
        openClassic(at: .setting(key))
    }

    /// Shows a profile's settings at its General tab.
    @objc(editProfileWithGuid:)
    static func editProfile(guid: String) {
        if usesNewWindow {
            showNewWindow(makeKey: true)
            newWindow.editProfile(guid: guid)
            return
        }
        sharedPanel.openToProfile(withGuid: guid,
                                  selectGeneralTab: true,
                                  tmux: false,
                                  scope: nil,
                                  showWindow: true)
        sharedPanel.window?.makeKeyAndOrderFront(nil)
        closeNewWindowIfClassicIsShown()
    }

    /// Shows a shared profile's settings and highlights one of them, in the new window if it's in
    /// use and has the setting.
    @objc(revealSettingWithKey:inProfileWithGuid:makeKey:)
    static func revealSetting(key: String, profileGuid: String, makeKey: Bool) {
        if usesNewWindow, SettingsWindowController.place(forKey: key, in: SettingsNavigation.tree) != nil {
            showNewWindow(makeKey: makeKey)
            newWindow.reveal(settingKey: key, profileGuid: profileGuid)
            return
        }
        sharedPanel.openToProfile(withGuid: profileGuid, key: key)
        if makeKey {
            sharedPanel.window?.makeKeyAndOrderFront(nil)
        }
        closeNewWindowIfClassicIsShown()
    }

    /// Shows a session's own profile in Edit Session and highlights one of its settings, in the
    /// new Edit Session window if the new window is in use and has the setting.
    @objc(revealSettingWithKey:inSessionProfileWithGuid:tmux:scope:)
    static func revealSetting(key: String,
                              sessionProfileGuid guid: String,
                              tmux: Bool,
                              scope: (iTermVariableScope & iTermSessionScope)?) {
        if usesNewWindow, SettingsWindowController.place(forKey: key, in: SettingsNavigation.editSessionTree) != nil {
            editSessionProfile(guid: guid, selectGeneralTab: false, tmux: tmux, scope: scope, makeKey: true)
            newEditSession.reveal(settingKey: key)
            return
        }
        let panel = editSessionPanel
        panel.openToProfile(withGuid: guid, selectGeneralTab: false, tmux: tmux, scope: scope, showWindow: true)
        panel.openToPreference(withKey: key)
        panel.window?.makeKeyAndOrderFront(nil)
        if panel.windowIfLoaded?.isVisible == true {
            closeNewEditSession()
        }
    }

    /// Shows a profile's status bar settings, editing one component (or none if nil).
    @objc(editStatusBarComponentWithIdentifier:profileGuid:tmux:scope:editSession:)
    static func editStatusBarComponent(identifier: String?,
                                       profileGuid: String,
                                       tmux: Bool,
                                       scope: iTermVariableScope & iTermSessionScope,
                                       editSession: Bool) {
        if usesNewWindow {
            if editSession {
                editSessionProfile(guid: profileGuid, selectGeneralTab: false, tmux: tmux, scope: scope, makeKey: true)
                newEditSession.configureStatusBar(componentIdentifier: identifier, profileGuid: nil)
            } else {
                showNewWindow(makeKey: true)
                newWindow.configureStatusBar(componentIdentifier: identifier, profileGuid: profileGuid)
            }
            return
        }
        if editSession {
            closeNewEditSession()
        } else {
            closeNewWindow()
        }
        let panel = profilePanel(editSession: editSession)
        panel.openToProfile(withGuid: profileGuid,
                            andEditComponentWithIdentifier: identifier,
                            tmux: tmux,
                            scope: scope)
        if !editSession {
            addSwitchToNewWindow()
        }
        panel.window?.makeKeyAndOrderFront(nil)
    }

    /// Whether Settings is recording a new app hotkey: its window is key and the app hotkey field
    /// has keyboard focus. Pressing the current hotkey then goes to the field instead of hiding or
    /// showing windows.
    @objc
    static var isRecordingAppHotkey: Bool {
        // The new window's app hotkey field.
        if let keyWindow = NSApp.keyWindow, keyWindow === newWindowIfMade?.window,
           let field = (keyWindow.firstResponder as? NSView)?.superview as? HotkeyRecorderField,
           field.isAppHotkey {
            return true
        }
        let panel = sharedPanel
        // Don't load the Settings window just to check whether it's in use: if it was never
        // loaded, it can't be. Loading it needlessly also surfaces a damaged bundle (e.g., after
        // the app was replaced while running) on an unrelated keystroke.
        guard panel.isWindowLoaded, let window = panel.window, window == NSApp.keyWindow else {
            return false
        }
        return window.firstResponder == panel.hotkeyField()
    }

    /// Shows a profile's hotkey window settings, as after choosing to configure an existing hotkey
    /// window profile instead of making another.
    static func configureHotkey(forProfileGuid guid: String?) {
        guard let guid, let profile = ProfileModel.sharedInstance().bookmark(withGuid: guid) else {
            return
        }
        guard usesNewWindow else {
            sharedPanel.configureHotkey(forProfile: profile)
            return
        }
        showSettings()
        newWindow.configureHotkey(profileGuid: guid)
    }

    /// Shows Edit Session for a session's own (divorced) profile. With the new window in use,
    /// that's the new Edit Session window, except that a classic Edit Session panel the user is
    /// looking at (opened for a setting the new window doesn't have) keeps following the
    /// current session.
    @objc(editSessionProfileWithGuid:selectGeneralTab:tmux:scope:makeKey:)
    static func editSessionProfile(guid: String,
                                   selectGeneralTab: Bool,
                                   tmux: Bool,
                                   scope: (iTermVariableScope & iTermSessionScope)?,
                                   makeKey: Bool) {
        if editSessionUsesNewWindow(usesNewWindow: usesNewWindow, makeKey: makeKey,
                                    classicShown: classicEditSessionIsShown) {
            // Even one that isn't shown: toggling a profile setting loads it unseen, and a loaded
            // panel would keep Edit Session following the current session after the new window
            // closes.
            editSessionPanel.windowIfLoaded?.close()
            editSessionTmux = tmux
            editSessionScope = scope
            let controller = newEditSession
            controller.edit(profileGuid: guid, session: SettingsEditedSession(scope: scope, isTmux: tmux),
                            selectGeneral: selectGeneralTab)
            // As the classic panel does.
            NSApp.activate(ignoringOtherApps: true)
            let opening = controller.window?.isVisible != true
            if opening {
                controller.moveAside(from: newWindowIfMade?.window)
                controller.showWindow(nil)
            }
            if makeKey {
                controller.window?.makeKeyAndOrderFront(nil)
            }
            if opening {
                controller.focusSessionName()
            }
            return
        }
        closeNewEditSession()
        let panel = editSessionPanel
        panel.openToProfile(withGuid: guid,
                            selectGeneralTab: selectGeneralTab,
                            tmux: tmux,
                            scope: scope,
                            showWindow: true)
        if makeKey {
            panel.window?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - Edit Session

    private static var editSessionPanel: PreferencePanel { PreferencePanel.sessionsInstance() }
    private static var newEditSessionIfMade: SettingsWindowController?

    /// Whether the classic Edit Session panel is on screen or minimized.
    private static var classicEditSessionIsShown: Bool {
        guard let window = editSessionPanel.windowIfLoaded else {
            return false
        }
        return window.isVisible || window.isMiniaturized
    }
    /// What the classic Edit Session panel needs to know about the session, for opening it from
    /// the new window.
    private static var editSessionTmux = false
    private static weak var editSessionScope: (iTermVariableScope & iTermSessionScope)?

    /// The new Edit Session window, made the first time it's needed and discarded when closed.
    static var newEditSession: SettingsWindowController {
        if let newEditSessionIfMade {
            return newEditSessionIfMade
        }
        let controller = SettingsWindowController(tree: SettingsNavigation.editSessionTree,
                                                  kind: .editSession,
                                                  profileModel: ProfileModel.sessionsInstance())
        controller.openClassic = { location in
            openClassicEditSession(at: location)
        }
        controller.didClose = { [weak controller] in
            guard let controller, newEditSessionIfMade === controller else {
                return
            }
            newEditSessionIfMade = nil
            // Not freed while its window is still closing.
            DispatchQueue.main.async {
                withExtendedLifetime(controller) {}
            }
        }
        newEditSessionIfMade = controller
        return controller
    }

    private static func closeNewEditSession() {
        newEditSessionIfMade?.close()
    }

    /// Opens the classic Edit Session panel at a setting the new one doesn't have.
    private static func openClassicEditSession(at location: SettingsClassicLocation) {
        let panel = editSessionPanel
        defer {
            // Only now, so a failure to open the classic panel doesn't leave neither open.
            if panel.windowIfLoaded?.isVisible == true {
                closeNewEditSession()
            }
        }
        switch location {
        case .inProfile(let guid, .setting(let key)):
            // Not openToProfile(withGuid:key:), which forgets the session's tmux flag and scope.
            panel.openToProfile(withGuid: guid,
                                selectGeneralTab: false,
                                tmux: editSessionTmux,
                                scope: editSessionScope,
                                showWindow: true)
            panel.openToPreference(withKey: key)
        case .inProfile(let guid, _):
            panel.openToProfile(withGuid: guid,
                                selectGeneralTab: false,
                                tmux: editSessionTmux,
                                scope: editSessionScope,
                                showWindow: true)
        case .setting, .pane:
            // Every place in Edit Session edits its profile, so there's always one.
            DLog("Edit Session has no profile for \(location)")
            return
        }
        panel.window?.makeKeyAndOrderFront(nil)
    }

    /// Whether Edit Session has been opened (and not closed since). While it is, it follows the
    /// current session. With the new window in use, a classic panel counts only if it's shown
    /// (one loaded unseen, to toggle a profile setting, would bring Edit Session back).
    @objc
    static var editSessionIsLoaded: Bool {
        editSessionIsLoaded(newWindowMade: newEditSessionIfMade != nil,
                            usesNewWindow: usesNewWindow,
                            classicShown: classicEditSessionIsShown,
                            classicLoaded: editSessionPanel.isWindowLoaded)
    }

    /// Whether Edit Session for a session goes to the new window: with it in use, unless this
    /// only follows the current session (not makeKey) and the classic panel is shown, having
    /// been opened for a setting the new window doesn't have.
    static func editSessionUsesNewWindow(usesNewWindow: Bool, makeKey: Bool, classicShown: Bool) -> Bool {
        usesNewWindow && (makeKey || !classicShown)
    }

    /// See editSessionIsLoaded.
    static func editSessionIsLoaded(newWindowMade: Bool, usesNewWindow: Bool,
                                    classicShown: Bool, classicLoaded: Bool) -> Bool {
        if newWindowMade {
            return true
        }
        return usesNewWindow ? classicShown : classicLoaded
    }

    /// Whether an Edit Session window is on screen.
    @objc
    static var editSessionIsVisible: Bool {
        newEditSessionIfMade?.window?.isVisible == true || editSessionPanel.windowIfLoaded?.isVisible == true
    }

    /// The guid of the session profile Edit Session is editing, if any.
    @objc
    static var editSessionProfileGuid: String? {
        if let newEditSessionIfMade {
            return newEditSessionIfMade.profileGuid
        }
        return editSessionPanel.currentProfileGuid
    }

    /// Shows the latest values of the session profile Edit Session is editing, after something
    /// other than Edit Session changed it.
    @objc
    static func editSessionProfileDidChange() {
        newEditSessionIfMade?.profileDidChangeElsewhere()
        editSessionPanel.underlyingProfileDidChange()
    }

    private static var sessionValuesRefreshPending = false

    /// A session's own values that the new Edit Session window shows changed with no notification
    /// (its tmux pane's title, its tmux window's name). Refreshes the window if it's showing that
    /// session, at most five times a second (a program animating its title changes it more often
    /// than that). Not the classic panel, which reads these when it opens and reloads entirely on a
    /// change.
    @objc(editSessionValuesDidChangeForProfileGuid:)
    static func editSessionValuesDidChange(profileGuid: String?) {
        guard let controller = newEditSessionIfMade,
              controller.window?.isVisible == true,
              profileGuid != nil,
              profileGuid == controller.profileGuid,
              !sessionValuesRefreshPending else {
            return
        }
        sessionValuesRefreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            sessionValuesRefreshPending = false
            newEditSessionIfMade?.sessionValuesDidChange()
        }
    }

    /// Closes Edit Session's window, if it's open.
    @objc
    static func closeEditSession() {
        closeNewEditSession()
        editSessionPanel.windowIfLoaded?.close()
    }
}
