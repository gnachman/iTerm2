//
//  iTermAppHotKey.swift
//  iTerm2SharedARC
//
//  The hotkey that shows or hides the whole app, as opposed to a profile
//  hotkey, which shows or hides one hotkey window.
//

import AppKit

@objc(iTermAppHotKey)
class iTermAppHotKey: iTermBaseHotKey {
    // The app that the workspace most recently reported deactivated, or nil
    // before any app was.
    private var previousApp: NSRunningApplication?

    // The app to switch back to when the hotkey is pressed in a full screen
    // window. It starts as the app in front when the hotkey is made, and is
    // made again from previousApp each time this app becomes active (nil when
    // no app was deactivated before then).
    private var previousState: iTermPreviousState?

    @objc(initWithShortcuts:hasModifierActivation:modifierActivation:)
    override init(shortcuts: [iTermShortcut]?,
                  hasModifierActivation: Bool,
                  modifierActivation: iTermHotKeyModifierActivation) {
        super.init(shortcuts: shortcuts,
                   hasModifierActivation: hasModifierActivation,
                   modifierActivation: modifierActivation)
        let state = iTermPreviousState()
        previousState = state
        DLog("Initialize previousState to \(state)")
        // Both notification centers stop sending to an observer registered
        // with a selector once it is deallocated, so nothing removes these.
        NSWorkspace.shared.notificationCenter.addObserver(self,
                                                          selector: #selector(workspaceDidDeactivateApplication(_:)),
                                                          name: NSWorkspace.didDeactivateApplicationNotification,
                                                          object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(applicationDidBecomeActive(_:)),
                                               name: NSApplication.didBecomeActiveNotification,
                                               object: nil)
    }

    // The base class sends this when the hotkey is pressed. Returns the
    // siblings it handled, which is none.
    @objc(hotKeyPressedWithSiblings:)
    func hotKeyPressed(withSiblings siblings: [iTermBaseHotKey]?) -> [iTermBaseHotKey]? {
        DLog("hotkey pressed")

        if NSApp?.isActive ?? false {
            let keyWindow = NSApplication.shared.keyWindow
            if !SettingsRouter.isRecordingAppHotkey {
                if let previousState, let keyWindow, keyWindow.styleMask.contains(.fullScreen) {
                    RLog("Retore previously active app \(previousState)")
                    previousState.restorePreviouslyActiveApp()
                } else {
                    RLog("Hide app")
                    NSApp?.hide(nil)
                }
            } else {
                RLog("Ignoring hotkey because prefs is active")
            }
        } else {
            let controller = iTermController.sharedInstance()
            let numberOfTerminals = controller?.numberOfTerminals ?? 0
            RLog("Activate app")
            NSRunningApplication.current.it_activate(options: .activateIgnoringOtherApps)
            if numberOfTerminals == 0 {
                RLog("Make new window")
                controller?.newWindow(nil)
            }
        }
        return nil
    }

    @objc(workspaceDidDeactivateApplication:)
    private func workspaceDidDeactivateApplication(_ notification: Notification) {
        previousApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        DLog("workspace did deactivate. Set previous app to \(d(notification.userInfo))")
    }

    @objc(applicationDidBecomeActive:)
    private func applicationDidBecomeActive(_ notification: Notification) {
        DLog("erase previous state")
        previousState = nil
        if let previousApp {
            let state = iTermPreviousState(runningApp: previousApp)
            previousState = state
            DLog("Set previous state to \(state) from \(previousApp)")
        }
    }
}
