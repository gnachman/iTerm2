//
//  RichTabsFollowUpWindowController.swift
//  iTerm2SharedARC
//
//  Opens after the user turns on rich tabs. It offers to move the tab bar to
//  the left side, and to put every setting back the way it was. Unless they do
//  that, it shows them the setting afterward.
//

import AppKit

// The settings that introducing rich tabs can change, as they were before.
struct RichTabsOriginalSettings {
    private let profiles: [(guid: String, value: Any?)]
    private let tabPosition: PSMTabPosition

    // Make this before turning on rich tabs in the profiles with these GUIDs.
    init(guids: [String], model: ProfileModel) {
        profiles = guids.map { guid in
            (guid: guid, value: model.bookmark(withGuid: guid)?[KEY_SHOW_RICH_TAB_CONTENT])
        }
        tabPosition = Self.currentTabPosition
    }

    // Tabs are listed vertically, so there's room for rich content already.
    var tabBarWasVertical: Bool {
        return tabPosition == PSMTabPosition.leftTab || tabPosition == PSMTabPosition.rightTab
    }

    func restore(in model: ProfileModel) {
        RichTabsActivation.setValues(profiles, in: model)
        if model === ProfileModel.sharedInstance() {
            // Dynamic profiles that inherited rich tabs from one of these
            // follow it back.
            iTermDynamicProfileManager.sharedInstance().reloadDynamicProfiles()
        }
        restoreTabPosition()
        RLog("Restored settings from before rich tabs in \(profiles.count) profile(s)")
    }

    func restoreTabPosition() {
        Self.setTabPosition(tabPosition)
    }

    static func moveTabsToLeft() {
        setTabPosition(PSMTabPosition.leftTab)
    }

    static var currentTabPosition: PSMTabPosition {
        return PSMTabPosition(rawValue: PSMTabPosition.RawValue(iTermPreferences.integer(forKey: kPreferenceKeyTabPosition))) ?? .topTab
    }

    private static func setTabPosition(_ position: PSMTabPosition) {
        guard position != currentTabPosition else {
            return
        }
        iTermPreferences.setInteger(Int(position.rawValue), forKey: kPreferenceKeyTabPosition)
        // As Settings does, so open windows lay out their tabs again.
        NotificationCenter.default.post(name: .refreshTerminal, object: nil)
        // Updates the menu in Settings if it's open.
        NotificationCenter.default.post(name: NSNotification.Name(kPreferenceDidChangeFromOtherPanel),
                                        object: nil,
                                        userInfo: [kPreferenceDidChangeFromOtherPanelKeyUserInfoKey: kPreferenceKeyTabPosition])
    }
}

final class RichTabsFollowUpWindowController: NSWindowController, NSWindowDelegate {
    private(set) static var current: RichTabsFollowUpWindowController?

    // Shows the setting in Settings for the profile with this GUID. Tests replace it.
    static var revealSetting: (String) -> Void = { guid in
        let panel = PreferencePanel.sharedInstance()
        panel.openToProfile(withGuid: guid, key: KEY_SHOW_RICH_TAB_CONTENT)
        panel.window?.makeKeyAndOrderFront(nil)
    }

    private let profileGUID: String
    private weak var parent: NSWindow?
    private var parentObserver: WindowCloseObserver?
    // Waits for a window to close before revealing the setting. There's only one,
    // so that turning on rich tabs repeatedly doesn't reveal it repeatedly.
    private static var pendingReveal: WindowCloseObserver?
    private var finished = false
    private let original: RichTabsOriginalSettings
    private let model: ProfileModel
    private var completion: ((Bool) -> Void)?
    private var reverted = false

    // Shows it as a sheet, or as a window when there's no parent. completion
    // gets whether rich tabs were left on. If they were, the setting is shown in
    // Settings for the profile with profileGUID once this and the parent close.
    static func present(over parent: NSWindow?,
                        profileGUID: String,
                        original: RichTabsOriginalSettings,
                        model: ProfileModel,
                        completion: ((Bool) -> Void)?) {
        let controller = RichTabsFollowUpWindowController(profileGUID: profileGUID, original: original, model: model, completion: completion)
        guard let window = controller.window else {
            completion?(true)
            return
        }
        current = controller
        if let parent {
            controller.parent = parent
            parent.beginSheet(window) { [weak controller] _ in
                controller?.finish()
            }
            controller.parentObserver = WindowCloseObserver(window: parent) { [weak controller, weak parent, weak window] in
                controller?.parent = nil
                controller?.finish()
                if let window {
                    parent?.endSheet(window)
                    window.orderOut(nil)
                }
            }
        } else {
            window.center()
            controller.showWindow(nil)
        }
    }

    // Moves the open window, if there is one, to a new parent, so that the parent's
    // owner learns the result and the setting is revealed after that parent closes.
    // With no new parent, it only comes forward. completion is called in addition
    // to the original one. Returns false if there's no open window.
    static func reuseCurrent(over newParent: NSWindow?, completion: ((Bool) -> Void)?) -> Bool {
        guard let current, let window = current.window else {
            return false
        }
        current.completion = RichTabsIntroWindowController.combine(current.completion, completion)
        guard let newParent, newParent !== window.sheetParent else {
            window.makeKeyAndOrderFront(nil)
            return true
        }
        let combined = current.completion
        // Don't report a result or reveal the setting yet.
        current.completion = nil
        current.finished = true
        current.parentObserver?.invalidate()
        current.parentObserver = nil
        current.dismiss()
        present(over: newParent,
                profileGUID: current.profileGUID,
                original: current.original,
                model: current.model,
                completion: combined)
        return true
    }

    init(profileGUID: String, original: RichTabsOriginalSettings, model: ProfileModel, completion: ((Bool) -> Void)?) {
        self.profileGUID = profileGUID
        self.original = original
        self.model = model
        self.completion = completion
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 200),
                            styleMask: [.titled, .closable],
                            backing: .buffered,
                            defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.title = RichTabsIntroView.featureName
        super.init(window: panel)
        panel.delegate = self
        let content = makeContent()
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    private func makeContent() -> NSView {
        let title = NSTextField(labelWithString: String(
            localized: "RichTabsIntro.FollowUpTitle",
            defaultValue: "Rich Tabs Are On",
            comment: "Title of the window shown right after the user turns on rich tabs"))
        title.font = NSFont.systemFont(ofSize: 28, weight: .ultraLight)

        var views: [NSView] = [title]
        if !original.tabBarWasVertical {
            let checkbox = NSButton(checkboxWithTitle: String(
                localized: "RichTabsIntro.ShowOnLeft",
                defaultValue: "Show tabs on the left side in all windows",
                comment: "Checkbox that moves the tab bar to the left side of every window as soon as it’s turned on"),
                                    target: self,
                                    action: #selector(toggleLeftSide(_:)))
            // It's already there if this replaces a window where it was checked.
            checkbox.state = RichTabsOriginalSettings.currentTabPosition == PSMTabPosition.leftTab ? .on : .off
            views.append(makeLabel(String(
                localized: "RichTabsIntro.LeftSideDetail",
                defaultValue: "Rich tabs are easiest to read in a list along the left side of the window.",
                comment: "Suggests moving the tab bar. A checkbox that does it follows.")))
            views.append(checkbox)
        }
        views.append(makeLabel(String(
            localized: "RichTabsIntro.RevertDetail",
            defaultValue: "If you change your mind, you can go back to the settings you had before.",
            comment: "Explains the Revert to Original Settings button, in the window shown after turning on rich tabs")))

        let revertButton = NSButton(title: String(localized: "RichTabsIntro.Revert",
                                                  defaultValue: "Revert to Original Settings",
                                                  comment: "Button that turns rich tabs back off and puts the tab bar back where it was"),
                                    target: self,
                                    action: #selector(revert(_:)))
        let doneButton = NSButton(title: String(localized: "General.Done",
                                                defaultValue: "Done",
                                                comment: "Done button"),
                                  target: self,
                                  action: #selector(done(_:)))
        doneButton.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [revertButton, spacer, doneButton])
        views.append(buttons)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setCustomSpacing(20, after: views[views.count - 3])
        stack.setCustomSpacing(20, after: views[views.count - 2])
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 520),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40)])
        return content
    }

    private func makeLabel(_ string: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: string)
        label.alignment = .center
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 480
        return label
    }

    @objc private func toggleLeftSide(_ sender: NSButton) {
        if sender.state == .on {
            RichTabsOriginalSettings.moveTabsToLeft()
        } else {
            original.restoreTabPosition()
        }
    }

    @objc private func revert(_ sender: Any?) {
        original.restore(in: model)
        reverted = true
        showReverted()
        dismiss()
    }

    private func showReverted() {
        let warning = iTermWarning()
        warning.heading = String(localized: "RichTabsIntro.RevertedHeading",
                                 defaultValue: "Original Settings Restored",
                                 comment: "Heading of the alert shown after the user clicks Revert to Original Settings, which turned rich tabs back off")
        warning.title = String(localized: "RichTabsIntro.RevertedBody",
                               defaultValue: "You can turn on rich tabs at any time in “\(RichTabsSettingsPath.showRichTabContent)”.",
                               comment: "Body of the alert shown after the user turns rich tabs back off. %@ is the path to a setting in Settings, such as “Settings › Profiles › Window › Show rich tab content”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")
        warning.actionLabels = [iTermLocalizedOK()]
        warning.warningType = .kiTermWarningTypePersistent
        warning.window = window
        warning.runModal()
    }

    @objc private func done(_ sender: Any?) {
        dismiss()
    }

    private func dismiss() {
        if let window {
            if let parent = window.sheetParent {
                parent.endSheet(window)
                window.orderOut(nil)
            } else {
                window.close()
            }
        }
        finish()
    }

    func windowWillClose(_ notification: Notification) {
        finish()
    }

    private func finish() {
        guard !finished else {
            return
        }
        finished = true
        parentObserver?.invalidate()
        parentObserver = nil
        if Self.current === self {
            Self.current = nil
        }
        if !reverted {
            // Before calling completion, which could close the parent.
            revealSettingAfterParentCloses()
        }
        let completion = self.completion
        self.completion = nil
        completion?(!reverted)
    }

    // Settings would get in the way of What's New or the Claude Code installer,
    // so it waits for them.
    private func revealSettingAfterParentCloses() {
        let guid = profileGUID
        let reveal = {
            // Let the window finish closing first.
            DispatchQueue.main.async {
                guard RichTabsActivation.isOn(guid: guid) else {
                    DLog("Rich tabs are off in \(guid) now. Not revealing the setting.")
                    return
                }
                Self.revealSetting(guid)
            }
        }
        Self.pendingReveal?.invalidate()
        Self.pendingReveal = nil
        if let parent, parent.isVisible {
            Self.pendingReveal = WindowCloseObserver(window: parent) {
                Self.pendingReveal = nil
                reveal()
            }
        } else {
            reveal()
        }
    }
}
