//
//  UserDefaultsUnsavedController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/3/24.
//

import Foundation


@objc
fileprivate class UnsavedUserDefaultsViewController: NSViewController {
    private var button: ButtonWithCustomCursor?
    private let rightMargin = 8.0
    private let innerMargin = 0.0
    var onClick: (() -> ())?
    var size: CGFloat {
        if #available(macOS 26, *) {
            23.0
        } else {
            22.0
        }
    }

    var disabled = false {
        didSet {
            button?.isHidden = disabled
        }
    }

    @objc
    init() {
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let button = ButtonWithCustomCursor()
        button.cursor = NSCursor.pointingHand
        button.isBordered = false
        button.target = self
        button.action = #selector(handleClick(_:))
        button.autoresizingMask = []
        button.frame = NSRect(x: 0, y: 0, width: size, height: size)
        self.button = button

        let image = NSImage(systemSymbolName: SFSymbol.exclamationmarkCircleFill.rawValue, accessibilityDescription: nil)
        image?.isTemplate = true
        button.contentTintColor = .red
        button.image = image

        view = NSView()
        view.frame = NSRect(x: 0, y: 0, width: button.bounds.width, height: button.bounds.height)
        view.autoresizingMask = []
        view.addSubview(button)
        if disabled {
            view.isHidden = true
        }
    }

    @objc func handleClick(_ sender: Any) {
        onClick?()
    }
}

@objc
class UserDefaultsUnsavedView: NSView {
}

@objc(iTermUserDefaultsUnsavedController)
class UserDefaultsUnsavedController: NSTitlebarAccessoryViewController {
    private var observer: AnyObject?
    private var savedPrefsObserver: AnyObject?
    // Whether local settings differ from those last saved to the custom folder. Replaceable for tests.
    var localPrefsDiffer: () -> Bool = {
        iTermRemotePreferences.sharedInstance().localPrefsDifferFromSavedRemotePrefsRespectingDefaults()
    }
    // Whether changes are saved to the custom folder automatically. Replaceable for tests.
    var savesAutomatically: () -> Bool = {
        iTermRemotePreferences.sharedInstance().shouldSaveAutomatically()
    }
    var isShowingIndicator: Bool {
        return !innerVC.disabled
    }
    private static let hideKey = "NoSyncHideUnsavedSettingsNotification"

    @objc static var allowed: Bool {
        return !iTermUserDefaults.userDefaults().bool(forKey: hideKey)
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        layoutAttribute = .left
    }

    required init?(coder: NSCoder) {
        it_fatalError("not implemented")
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        if let savedPrefsObserver {
            NotificationCenter.default.removeObserver(savedPrefsObserver)
        }
    }

    private let innerVC = UnsavedUserDefaultsViewController()

    // The indicator, for tests.
    var indicatorView: NSView? {
        return isViewLoaded ? innerVC.view : nil
    }

    // Whether to center the indicator vertically on the close button. The fixed margin above it
    // suits the classic window's title bar but not a taller one, as with a toolbar.
    var alignsWithWindowButtons = false

    override func loadView() {
        let size = innerVC.size
        view = UserDefaultsUnsavedView()
        let topMargin = if #available(macOS 26, *) {
            4.5
        } else {
            3.0
        }
        view.frame = NSRect(x: 0, y: 0, width: size, height: size + topMargin)
        view.autoresizingMask = []

        let subview = innerVC.view
        view.addSubview(subview)
        subview.frame = NSRect(x: 0, y: view.frame.height - size - topMargin, width: size, height: size)
        subview.autoresizingMask = [.minYMargin]

        check()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                               object: nil,
                                               queue: nil) { [weak self] notif in
            if let object = notif.object, let string = object as? String {
                self?.userDefaultsDidChange(string)
            } else {
                self?.userDefaultsDidChange(nil)
            }
        }
        // Save Now writes the folder without changing a local default, so the observer above does
        // not fire for it.
        savedPrefsObserver = NotificationCenter.default.addObserver(
            forName: .iTermRemotePreferencesSavedPrefsDidChange,
            object: nil,
            queue: nil) { [weak self] _ in
                self?.savedPrefsDidChange()
            }
        innerVC.onClick = { [weak self] in
            self?.handleClick()
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        alignWithWindowButtons()
    }

    // The title bar stretches the accessory to its own height, so the indicator can move within
    // it and still take clicks.
    private func alignWithWindowButtons() {
        guard alignsWithWindowButtons,
              let close = view.window?.standardWindowButton(.closeButton),
              close.window === view.window else {
            return
        }
        let indicator = innerVC.view
        let size = innerVC.size
        let target = view.convert(close.bounds, from: close).midY
        let y = min(max(0, target - size / 2), max(0, view.bounds.height - size))
        guard indicator.frame.origin.y != y else {
            return
        }
        DLog("Center the unsaved settings indicator at \(target) in \(view.bounds)")
        indicator.frame = NSRect(x: 0, y: y, width: size, height: size)
    }

    private func handleClick() {
        guard let event = NSApp.currentEvent else {
            return
        }
        let menu = SimpleContextMenu()
        if iTermRemotePreferences.sharedInstance().remoteLocationIsURL {
            menu.addItem(title: String(localized: "UnsavedSettings.DisableLoadFromURL", defaultValue: "Disable Loading Settings from URL", comment: "Menu item to stop loading settings from a remote URL")) { [weak self] in
                self?.disableRemotePrefs()
            }
        } else {
            menu.addItem(title: String(localized: "UnsavedSettings.SaveSettings", defaultValue: "Save Settings", comment: "Menu item to save unsaved settings changes")) { [weak self] in
                self?.save()
            }
            menu.addItem(title: String(localized: "UnsavedSettings.SaveSettingsAutomatically", defaultValue: "Save Settings Automatically", comment: "Menu item to enable automatic saving of settings")) { [weak self] in
                self?.enableAutosave()
            }
            menu.addItem(title: String(localized: "UnsavedSettings.HideNotification", defaultValue: "Hide Unsaved Changes Notification", comment: "Menu item to hide the unsaved changes notification")) { [weak self] in
                self?.hideNotification()
            }
        }
        menu.show(in: view, for: event)
    }

    private func disableRemotePrefs() {
        iTermUserDefaults.userDefaults().set(false, forKey: kPreferenceKeyLoadPrefsFromCustomFolder)
    }

    private func save() {
        iTermRemotePreferences.sharedInstance().saveLocalUserDefaultsToRemotePrefs()
        check()
    }

    private func enableAutosave() {
        save()
        iTermUserDefaults.userDefaults().setValue(true, 
                                       forKey: kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection)
        iTermUserDefaults.userDefaults().setValue(iTermPreferenceSavePrefsMode.always.rawValue,
                                       forKey: kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection)
        NotificationCenter.default.post(name: NSNotification.Name(rawValue: kPreferenceDidChangeFromOtherPanel),
                                        object: nil,
                                        userInfo: [kPreferenceDidChangeFromOtherPanelKeyUserInfoKey: kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection])
    }

    private func hideNotification() {
        iTermUserDefaults.userDefaults().setValue(true, forKey: Self.hideKey)
        if let window = view.window,
           window.styleMask.contains(.titled),
           let i = window.titlebarAccessoryViewControllers.firstIndex(of: self) {
            window.removeTitlebarAccessoryViewController(at: i)
        }
    }

    private var checking = false

    private func userDefaultsDidChange(_ key: String?) {
        if iTermRemotePreferences.sharedInstance().remoteLocationIsURL {
            checkAsynchronously()
            return
        }
        if iTermRemotePreferences.sharedInstance().shouldSaveAutomatically() {
            return
        }
        if checking {
            return
        }
        checkAsynchronously()
    }

    private func savedPrefsDidChange() {
        // An automatic save snapshots the defaults on a background queue, so a setting changed
        // since then would briefly show the indicator until the next save. In that mode only let
        // a save clear an indicator that is already showing.
        if savesAutomatically() && !isShowingIndicator {
            return
        }
        if checking {
            return
        }
        checkAsynchronously()
    }

    private func checkAsynchronously() {
        checking = true
        DispatchQueue.main.async { [weak self] in
            self?.check()
        }
    }

    private func check() {
        checking = false
        let differs = localPrefsDiffer()
        innerVC.disabled = !differs
    }
}
