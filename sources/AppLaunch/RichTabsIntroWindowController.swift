//
//  RichTabsIntroWindowController.swift
//  iTerm2SharedARC
//
//  Introduces rich tabs and turns them on for a profile or for all of them.
//  The What's New window and the Claude Code installer show it. It also opens
//  once at launch for people who used iTerm2 before it existed.
//

import AppKit

// Finds which profiles have rich tabs on, and turns them on.
enum RichTabsActivation {
    struct Plan: Equatable {
        // GUIDs of profiles to turn rich tabs on in.
        var change = [String]()
        // Names of dynamic profiles iTerm2 can't write to. A change would be
        // lost the next time they're loaded.
        var unwritable = [String]()
    }

    static func isOn(inProfile profile: [AnyHashable: Any]) -> Bool {
        return iTermProfilePreferences.bool(forKey: KEY_SHOW_RICH_TAB_CONTENT, inProfile: profile)
    }

    static func isOn(guid: String?) -> Bool {
        guard let guid, let profile = ProfileModel.sharedInstance()?.bookmark(withGuid: guid) else {
            return false
        }
        return isOn(inProfile: profile)
    }

    static func isWritable(_ profile: [AnyHashable: Any]) -> Bool {
        return !(profile as NSDictionary).profileIsDynamic ||
            iTermProfilePreferences.bool(forKey: KEY_DYNAMIC_PROFILE_REWRITABLE, inProfile: profile)
    }

    static func plan(for profiles: [[AnyHashable: Any]]) -> Plan {
        var plan = Plan()
        for profile in profiles where !isOn(inProfile: profile) {
            guard let guid = profile[KEY_GUID] as? String else {
                continue
            }
            if isWritable(profile) {
                plan.change.append(guid)
            } else {
                plan.unwritable.append(profile[KEY_NAME] as? String ?? guid)
            }
        }
        return plan
    }

    // Open windows that follow these profiles change right away.
    static func turnOn(guids: [String], in model: ProfileModel) {
        setValues(guids.map { (guid: $0, value: true) }, in: model)
        RLog("Turned on rich tabs in \(guids.count) profile(s)")
    }

    // Stores whether profiles have rich tabs, or removes the setting where the
    // value is nil.
    static func setValues(_ values: [(guid: String, value: Any?)], in model: ProfileModel) {
        // Atomic because what's written to a dynamic profile's file depends on
        // its parent, which might be changed after it.
        iTermDynamicProfileManager.sharedInstance().performAtomically {
            // Not through iTermProfilePreferences, which would save every profile
            // after changing each one. This saves once at the end.
            model.performBlock(coalescedNotifications: {
                for (guid, value) in values {
                    guard let profile = model.bookmark(withGuid: guid) else {
                        DLog("Profile \(guid) is gone. Not changing rich tabs in it.")
                        continue
                    }
                    if let value {
                        model.setObjectsFrom([KEY_SHOW_RICH_TAB_CONTENT: value], inProfile: profile)
                    } else {
                        model.setObjectsFrom([:], removingKeys: [KEY_SHOW_RICH_TAB_CONTENT], inProfile: profile)
                    }
                }
            })
        }
        NotificationCenter.default.post(name: NSNotification.Name(kReloadAllProfiles), object: nil)
    }
}

@objc(iTermRichTabsIntroWindowController)
final class RichTabsIntroWindowController: NSWindowController, NSWindowDelegate {
    static let hasBeenShownKey = "NoSyncRichTabsIntroHasBeenShown"
    private(set) static var current: RichTabsIntroWindowController?

    private let popUpButton = NSPopUpButton()
    private let dismissButton = NSButton(title: "", target: nil, action: nil)
    private let turnOnButton = NSButton(title: "", target: nil, action: nil)
    private var completion: ((Bool) -> Void)?
    private var parentObserver: WindowCloseObserver?
    // The profile selected at first.
    private let initialGUID: String?

    // The profile the current terminal window's tabs follow.
    @objc static func currentProfileGUID() -> String? {
        return profileGUID(for: iTermController.sharedInstance()?.currentTerminal)
    }

    static func profileGUID(for terminal: PseudoTerminal?) -> String? {
        return existingProfileGUID(terminal?.richTabContentProfileGUID, in: ProfileModel.sharedInstance())
    }

    // guid if there's a profile with it, or else the default profile's. A
    // window keeps the GUID of a profile that was deleted.
    static func existingProfileGUID(_ guid: String?, in model: ProfileModel?) -> String? {
        if let guid, model?.bookmark(withGuid: guid) != nil {
            return guid
        }
        return model?.defaultProfile()?[KEY_GUID] as? String
    }

    // Keeps it from opening by itself at a later launch.
    @objc static func suppressAtLaunch() {
        iTermUserDefaults.userDefaults().set(true, forKey: hasBeenShownKey)
    }

    // Whether to call presentAtLaunch(). Someone new to iTerm2 is never asked,
    // so this records that when there was no previous launch. Where generative AI
    // is disabled it isn't shown, but it can be later if AI becomes allowed.
    @objc static func shouldPresentAtLaunch() -> Bool {
        return shouldPresentAtLaunch(previousVersion: iTermPreferences.appVersionBeforeThisLaunch(),
                                     aiAllowed: iTermAdvancedSettingsModel.generativeAIAllowed())
    }

    static func shouldPresentAtLaunch(previousVersion: String?, aiAllowed: Bool) -> Bool {
        if iTermUserDefaults.userDefaults().bool(forKey: hasBeenShownKey) {
            return false
        }
        if previousVersion == nil {
            suppressAtLaunch()
            return false
        }
        return aiAllowed
    }

    // Call this after the first terminal windows open and others are restored.
    @objc static func presentAtLaunch() {
        let profiles = ProfileModel.sharedInstance()?.bookmarks() ?? []
        if profiles.contains(where: { RichTabsActivation.isOn(inProfile: $0) }) {
            RLog("Not introducing rich tabs because a profile already has them on")
            suppressAtLaunch()
            return
        }
        RLog("Introducing rich tabs at launch")
        // It doesn't become key, so a Return meant for the terminal can't turn
        // rich tabs on.
        present(over: nil, profileGUID: currentProfileGUID(), makeKey: false, completion: nil)
    }

    // Shows it as a sheet, or as a window when there's no parent.
    // profileGUID is the profile selected at first. completion gets whether
    // rich tabs are on for the selected profiles when it closes.
    @objc(presentOverWindow:profileGUID:completion:)
    static func present(over parent: NSWindow?, profileGUID: String?, completion: ((Bool) -> Void)?) {
        present(over: parent, profileGUID: profileGUID, makeKey: true, completion: completion)
    }

    private static func present(over parent: NSWindow?,
                                profileGUID: String?,
                                makeKey: Bool,
                                completion: ((Bool) -> Void)?) {
        suppressAtLaunch()
        if RichTabsFollowUpWindowController.reuseCurrent(over: parent, completion: completion) {
            return
        }
        var completion = completion
        if let current, let open = current.window {
            completion = combine(current.completion, completion)
            guard let parent, parent !== open.sheetParent else {
                current.completion = completion
                open.makeKeyAndOrderFront(nil)
                return
            }
            // Replace it with one attached to the new parent.
            current.completion = nil
            current.dismiss(turnedOn: false)
        }
        let controller = RichTabsIntroWindowController(profileGUID: profileGUID, completion: completion)
        guard let window = controller.window else {
            completion?(false)
            return
        }
        current = controller
        if let parent {
            parent.beginSheet(window) { [weak controller] _ in
                controller?.finish()
            }
            controller.parentObserver = WindowCloseObserver(window: parent) { [weak controller, weak parent, weak window] in
                controller?.finish()
                if let window {
                    parent?.endSheet(window)
                    window.orderOut(nil)
                }
            }
        } else {
            window.center()
            if makeKey {
                controller.showWindow(nil)
            } else {
                // Since it isn't key, it'd be easy to lose behind terminal
                // windows. Float over them, but not over other apps.
                window.level = .floating
                window.hidesOnDeactivate = true
                window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
                window.orderFront(nil)
            }
        }
    }

    static func combine(_ first: ((Bool) -> Void)?, _ second: ((Bool) -> Void)?) -> ((Bool) -> Void)? {
        guard let first, let second else {
            return first ?? second
        }
        return { result in
            first(result)
            second(result)
        }
    }

    init(profileGUID: String?, completion: ((Bool) -> Void)?) {
        self.completion = completion
        // The profile may have been deleted since the caller looked it up.
        // Without one to select, the menu would be left on All Profiles.
        initialGUID = Self.existingProfileGUID(profileGUID, in: ProfileModel.sharedInstance())
        let bottomMargin: CGFloat = 16
        let undoNoteHeight: CGFloat = 24
        let introBottom = bottomMargin + undoNoteHeight
        let size = NSSize(width: RichTabsIntroView.size.width, height: RichTabsIntroView.size.height + introBottom)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable],
                            backing: .buffered,
                            defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.title = RichTabsIntroView.featureName
        super.init(window: panel)
        panel.delegate = self

        let content = NSView(frame: NSRect(origin: .zero, size: size))
        let intro = RichTabsIntroView(turnOnHandler: nil)
        intro.frame.origin.y = introBottom
        content.addSubview(intro)
        panel.contentView = content

        addProfiles(selecting: initialGUID)
        let controls = makeControls()
        content.addSubview(controls)
        let undoNote = NSTextField(labelWithString: String(localized: "RichTabsIntro.UndoNote",
                                                           defaultValue: "You can easily undo this change.",
                                                           comment: "Reassures the user, in the window where they turn on rich tabs"))
        undoNote.textColor = .secondaryLabelColor
        undoNote.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(undoNote)
        NSLayoutConstraint.activate([
            undoNote.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            undoNote.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -12),
            controls.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            controls.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            controls.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -bottomMargin)])
        updateButtons()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    private func addProfiles(selecting guid: String?) {
        popUpButton.addItem(withTitle: String(localized: "RichTabsIntro.AllProfiles",
                                              defaultValue: "All Profiles",
                                              comment: "Menu item that turns on rich tabs in every profile"))
        popUpButton.menu?.addItem(.separator())
        for profile in ProfileModel.sharedInstance()?.bookmarks() ?? [] {
            guard let profileGUID = profile[KEY_GUID] as? String else {
                continue
            }
            // Not addItem(withTitle:), which removes an item of the same name.
            let item = NSMenuItem(title: profile[KEY_NAME] as? String ?? profileGUID, action: nil, keyEquivalent: "")
            item.representedObject = profileGUID
            popUpButton.menu?.addItem(item)
            if profileGUID == guid {
                popUpButton.select(item)
            }
        }
        popUpButton.target = self
        popUpButton.action = #selector(profileDidChange(_:))
    }

    private func makeControls() -> NSView {
        let label = NSTextField(labelWithString: String(localized: "RichTabsIntro.Profile",
                                                        defaultValue: "Profile:",
                                                        comment: "Label before a menu of profiles to turn on rich tabs in"))
        turnOnButton.title = String(localized: "RichTabsIntro.TurnOn",
                                    defaultValue: "Turn On",
                                    comment: "Button that turns on rich tabs")
        turnOnButton.target = self
        turnOnButton.action = #selector(turnOn(_:))
        dismissButton.target = self
        dismissButton.action = #selector(dismissPressed(_:))
        for button in [turnOnButton, dismissButton] {
            button.bezelStyle = .rounded
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        // A long profile name is cut short rather than widening the window.
        popUpButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [label, popUpButton, spacer, dismissButton, turnOnButton])
        stack.orientation = .horizontal
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    // nil means all profiles.
    private var selectedGUID: String? {
        return popUpButton.selectedItem?.representedObject as? String
    }

    private var selectedProfiles: [[AnyHashable: Any]] {
        guard let model = ProfileModel.sharedInstance() else {
            return []
        }
        guard let selectedGUID else {
            return model.bookmarks()
        }
        return model.bookmark(withGuid: selectedGUID).map { [$0] } ?? []
    }

    private var selectionIsOn: Bool {
        let profiles = selectedProfiles
        return !profiles.isEmpty && profiles.allSatisfy { RichTabsActivation.isOn(inProfile: $0) }
    }

    private func updateButtons() {
        let on = selectionIsOn
        turnOnButton.isEnabled = !on
        turnOnButton.keyEquivalent = on ? "" : "\r"
        if on {
            dismissButton.title = String(localized: "General.Done",
                                         defaultValue: "Done",
                                         comment: "Done button")
            dismissButton.keyEquivalent = "\r"
        } else {
            dismissButton.title = String(localized: "RichTabsIntro.NoThanks",
                                         defaultValue: "No Thanks",
                                         comment: "Button that closes the rich tabs window without turning on rich tabs. It won’t be offered again, so don’t suggest “later” or “not now”.")
            dismissButton.keyEquivalent = "\u{1b}"
        }
    }

    @objc private func profileDidChange(_ sender: Any?) {
        updateButtons()
    }

    @objc private func turnOn(_ sender: Any?) {
        guard let model = ProfileModel.sharedInstance() else {
            return
        }
        if selectedGUID != nil, let profile = selectedProfiles.first {
            // Offers to make a dynamic profile writable. That changes only its
            // file, so reload to make the profile in the model writable too.
            if ProfileDynamicWarning.showIfNeeded(for: profile, model: model, window: window, silenceable: false) {
                iTermDynamicProfileManager.sharedInstance().reloadDynamicProfiles()
            }
        }
        let plan = RichTabsActivation.plan(for: selectedProfiles)
        let original = RichTabsOriginalSettings(guids: plan.change, model: model)
        RichTabsActivation.turnOn(guids: plan.change, in: model)
        if selectedGUID == nil, !plan.unwritable.isEmpty {
            // Some of these may inherit rich tabs from a profile that was just
            // changed. Reload so they do, and list only the rest.
            iTermDynamicProfileManager.sharedInstance().reloadDynamicProfiles()
            let skipped = RichTabsActivation.plan(for: selectedProfiles).unwritable
            if !skipped.isEmpty {
                showSkipped(skipped)
            }
        }
        if selectedGUID != nil, !selectionIsOn {
            // It's still not writable, so there's something left to decide.
            updateButtons()
            return
        }
        guard let firstChanged = plan.change.first else {
            dismiss(turnedOn: selectionIsOn)
            return
        }
        // For All Profiles, the current window's profile is the one to show in
        // Settings, if it's on.
        let guidToReveal = selectedGUID ?? (RichTabsActivation.isOn(guid: initialGUID) ? initialGUID : nil) ?? firstChanged
        // The next window reports the result, since it can turn them off again.
        let parent = window?.sheetParent
        let completion = self.completion
        self.completion = nil
        dismiss(turnedOn: true)
        RichTabsFollowUpWindowController.present(over: parent,
                                                 profileGUID: guidToReveal,
                                                 original: original,
                                                 model: model,
                                                 completion: completion)
    }

    private func showSkipped(_ names: [String]) {
        let warning = iTermWarning()
        warning.heading = String(localized: "RichTabsIntro.SkippedHeading",
                                 defaultValue: "Some Profiles Weren’t Changed",
                                 comment: "Heading of the alert listing profiles rich tabs couldn’t be turned on in")
        let explanation = String(localized: "RichTabsIntro.SkippedBody",
                                 defaultValue: "These dynamic profiles aren’t marked as rewritable:",
                                 comment: "Body of the alert listing dynamic profiles that iTerm2 can’t change. A list of profile names follows on the next lines.")
        warning.title = explanation + "\n\n" + names.map { "\u{2022} \($0)" }.joined(separator: "\n")
        warning.actionLabels = [iTermLocalizedOK()]
        warning.warningType = .kiTermWarningTypePersistent
        warning.window = window
        warning.runModal()
    }

    @objc private func dismissPressed(_ sender: Any?) {
        dismiss(turnedOn: selectionIsOn)
    }

    private var result = false

    private func dismiss(turnedOn: Bool) {
        result = turnedOn
        guard let window else {
            finish()
            return
        }
        if let parent = window.sheetParent {
            parent.endSheet(window)
            window.orderOut(nil)
        } else {
            window.close()
        }
        finish()
    }

    func windowWillClose(_ notification: Notification) {
        finish()
    }

    private func finish() {
        parentObserver?.invalidate()
        parentObserver = nil
        if Self.current === self {
            Self.current = nil
        }
        let completion = self.completion
        self.completion = nil
        completion?(result)
    }
}
