//
//  iTermPreviousState.swift
//  iTerm2SharedARC
//
//  Remembers which app was in front when a hotkey window opened, so that
//  hiding the hotkey window can bring that app back to the front.
//

import AppKit

@objc(iTermPreviousState)
class iTermPreviousState: NSObject {
    // The process ID of the app to switch back to when the hotkey window
    // closes, or nil when there is none (this app was in front, or the state
    // was already restored).
    @NSCopying @objc var previouslyActiveAppPID: NSNumber?
    @objc var previouslyActiveAppBundleID: String?

    // True when this app was active at the time the hotkey window opened.
    @objc var itermWasActiveWhenHotkeyOpened: Bool

    // The profile hotkey whose window this state was saved for.
    @objc var owner: iTermProfileHotKey?

    // The notification that secure keyboard entry blocks switching apps is
    // posted only the first time it happens in a process.
    private static var hasNotifiedThatSecureInputPreventsSwitching = false

    @objc(initWithBundleIdentifier:processID:)
    private init(bundleIdentifier: String?, processID: pid_t) {
        // A missing bundle identifier is not this app's, so the process ID is
        // kept for it.
        if let bundleIdentifier, bundleIdentifier == Bundle.main.bundleIdentifier {
            previouslyActiveAppPID = nil
        } else {
            previouslyActiveAppPID = NSNumber(value: processID)
        }
        previouslyActiveAppBundleID = bundleIdentifier
        itermWasActiveWhenHotkeyOpened = NSApp?.isActive ?? false
        super.init()
        DLog("Previously active pid for \(it_addressString) is \(processID)")
        DLog("_itermWasActiveWhenHotkeyOpened=\(itermWasActiveWhenHotkeyOpened)")
    }

    // Saves the frontmost app.
    @objc
    override convenience init() {
        let runningApp = NSWorkspace.shared.frontmostApplication
        RLog("Saving state: active app is \(d(runningApp))")
        self.init(bundleIdentifier: runningApp?.bundleIdentifier,
                  processID: runningApp?.processIdentifier ?? 0)
    }

    @objc(initWithRunningApp:)
    convenience init(runningApp: NSRunningApplication?) {
        self.init(bundleIdentifier: runningApp?.bundleIdentifier,
                  processID: runningApp?.processIdentifier ?? 0)
    }

    override var description: String {
        let pid = previouslyActiveAppPID?.description ?? "(null)"
        let bundleID = previouslyActiveAppBundleID ?? "(null)"
        return "<\(NSStringFromClass(type(of: self))): \(it_addressString) itermWasActive=\(itermWasActiveWhenHotkeyOpened ? 1 : 0) other app pid=\(pid), bundleID=\(bundleID)>"
    }

    // The app to switch back to, or nil when it is gone or when secure
    // keyboard entry that another app turned on would keep keystrokes from
    // reaching it.
    @objc
    private func appToSwitchBackToIfAllowed() -> NSRunningApplication? {
        // int32Value keeps the low 32 bits, as a C conversion to pid_t does.
        guard let processID = previouslyActiveAppPID?.int32Value,
              let app = NSRunningApplication(processIdentifier: processID) else {
            return nil
        }
        let secureKeyboardEntry = iTermSecureKeyboardEntryController.sharedInstance()
        if !secureKeyboardEntry.isEnabled {
            return app
        }

        RLog("Secure keyboard entry is enabled.")
        if !secureKeyboardEntry.isDesired {
            RLog("Some other app enabled secure keyboard entry")
            if !Self.hasNotifiedThatSecureInputPreventsSwitching {
                Self.hasNotifiedThatSecureInputPreventsSwitching = true
                let title = NSLocalizedString("PreviousState.CantSwitchTitle",
                                              tableName: nil,
                                              bundle: .main,
                                              value: "Can’t Switch Apps",
                                              comment: "Notification title shown when the app can't be brought back to the front")
                let format = NSLocalizedString("PreviousState.CantSwitchDescription",
                                               tableName: nil,
                                               bundle: .main,
                                               value: "Can’t switch back to %@ because another app has enabled secure keyboard entry.",
                                               comment: "Notification body explaining why the app can't be brought back to the front; %@ is the app name")
                // An app with no name is shown as “(null)”, as a nil argument to %@ formats.
                iTermNotificationController.sharedInstance()?.notify(
                    title,
                    withDescription: String(format: format, app.localizedName ?? "(null)"))
            }
            return nil
        }

        secureKeyboardEntry.disableUntilDeactivated()
        return app
    }

    // Returns true if another app was activated.
    @discardableResult
    @objc
    func restorePreviouslyActiveApp() -> Bool {
        DLog("\(self)")
        if previouslyActiveAppPID == nil {
            DLog("Don't have a previously active app PID")
            return false
        }

        var result = false
        if let app = appToSwitchBackToIfAllowed() {
            RLog("Restore app \(app)")
            DLog("** Restore previously active app from\n\(Thread.callStackSymbols)")
            result = app.activate(options: [])
            RLog("activateWithOptions:0 returned \(result)")
        }
        DLog("Erase previouslyActiveAppPID")
        previouslyActiveAppPID = nil
        return result
    }

    // Returns true if another app was activated.
    @discardableResult
    @objc(restoreAllowingAppSwitch:)
    func restoreAllowingAppSwitch(_ allowAppSwitch: Bool) -> Bool {
        RLog("Restore \(it_addressString) with previously active app \(d(previouslyActiveAppPID)) (\(d(previouslyActiveAppBundleID)))")
        let result = allowAppSwitch && restorePreviouslyActiveApp()
        if itermWasActiveWhenHotkeyOpened {
            if let currentTerm = iTermController.sharedInstance()?.currentTerminal, !currentTerm.isHotKeyWindow(), currentTerm.fullScreen() {
                iTermPresentationController.sharedInstance().update()
            } else {
                iTermPresentationController.sharedInstance().forceShowMenuBarAndDock()
            }
        }
        return result
    }

    @objc
    func suppressHideApp() {
        itermWasActiveWhenHotkeyOpened = true
    }

    // The index among the terminal windows of the last one that is key and
    // is not a hotkey window, or -1 when there is none or this app is not
    // active.
    @objc
    private func indexOfFrontNonHotKeyTerminal() -> Int {
        if !(NSApp?.isActive ?? false) {
            return -1
        }
        var result = -1
        let terminals = iTermController.sharedInstance()?.terminals() ?? []
        for (index, term) in terminals.enumerated() {
            if !term.isHotKeyWindow() && term.window?.isKeyWindow == true {
                result = index
            }
        }
        return result
    }
}
