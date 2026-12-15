//
//  EditSessionGeneralViews.swift
//  iTerm2
//
//  The custom controls on Edit Session's General page (EditSessionGeneralPage): the session
//  name's lock, the title components menu, the profile chooser, and the session hotkey.
//

import AppKit

/// Locks the session's name, so programs running in it can't change it (Allow Title Setting
/// off). On means locked.
final class SessionNameLockButton: NSButton, SettingsFormCustomView {
    private static let setting = SettingReference(ProfileKey<Bool>.allowTitleSetting)
    private weak var context: SettingsNodeContext?

    init() {
        super.init(frame: .zero)
        setButtonType(.toggle)
        isBordered = false
        imagePosition = .imageOnly
        image = NSImage(named: NSImage.lockUnlockedTemplateName)
        alternateImage = NSImage(named: NSImage.lockLockedTemplateName)
        let help = String(localized: "Settings.EditSession.General.LockName",
                          defaultValue: "Lock the session name, so programs running in the session can’t change it",
                          comment: "Tool tip and accessibility label of a lock button beside the session name in the Edit Session window. Locked means programs can't rename the session.")
        toolTip = help
        setAccessibilityLabel(help)
        setAccessibilityIdentifier("session.nameLock")
        target = self
        action = #selector(toggle(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        self.context = context
        let allowed = SettingsValueConversion.convert(context.value(of: Self.setting), to: Bool.self) ?? true
        state = allowed ? .off : .on
        isEnabled = enabled
    }

    @objc private func toggle(_ sender: Any?) {
        guard let context else {
            return
        }
        DLog("Session name \(state == .on ? "locked" : "unlocked")")
        context.set(state != .on, for: Self.setting)
        refresh(in: context, enabled: isEnabled)
    }
}

/// The session title's components: a pull-down menu of components to show (several may be
/// chosen), and the titles scripts provide. Its button shows a sample title.
final class TitleComponentsPopUpButton: NSPopUpButton, SettingsFormCustomView, SettingsFormStretchingView {
    private static let componentsSetting = SettingReference(ProfileKey<Int>.titleComponents)
    private static let functionSetting = SettingReference(ProfileKey<[Any]>.titleFunction)
    private static let commandSetting = SettingReference(ProfileKey<String>.customCommand)
    /// Items for titles scripts provide have this tag; built-in components have their bit.
    private static let functionTag = -1

    private weak var context: SettingsNodeContext?
    private var observer: NSObjectProtocol?
    /// What the menu was last built from, so a refresh that changes none of it (the form refreshes
    /// on every keystroke elsewhere) leaves it alone.
    private var builtFrom: [AnyHashable]?

    init() {
        super.init(frame: .zero, pullsDown: true)
        autoenablesItems = false
        // A long sample title is cut off rather than widening the page.
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        (cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
        (cell as? NSPopUpButtonCell)?.arrowPosition = .arrowAtBottom
        target = self
        action = #selector(choose(_:))
        setAccessibilityIdentifier("session.titleComponents")
        // A script registered a title function.
        observer = NotificationCenter.default.addObserver(
            forName: .iTermAPIDidRegisterSessionTitleFunction,
            object: nil, queue: .main) { [weak self] _ in
                guard let self, let context = self.context else {
                    return
                }
                self.builtFrom = nil
                self.refresh(in: context, enabled: self.isEnabled)
            }
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// A built-in component's item.
    private struct Component {
        var title: String
        var tag: iTermTitleComponents?
        var indented = false
        var isSeparator = false

        static func header(_ title: String) -> Self { Self(title: title, tag: nil) }
        static func item(_ title: String, _ tag: iTermTitleComponents, indented: Bool = false) -> Self {
            Self(title: title, tag: tag, indented: indented)
        }
        static let separator = Self(title: "", tag: nil, isSeparator: true)
    }

    /// As in Profiles › General.
    private static var components: [Component] {
        [
            .header(String(localized: "Settings.EditSession.General.TitleComponents.Name", defaultValue: "Name", comment: "Heading in the session title components menu, above the kinds of name a title can show")),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.SessionName", defaultValue: "Session Name", comment: "Session title component: the session's name"), .sessionName, indented: true),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.ProfileName", defaultValue: "Profile Name", comment: "Session title component: the profile's name"), .profileName, indented: true),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.ProfileAndSessionName", defaultValue: "Profile & Session Name", comment: "Session title component: the profile's name and the session's name"), .profileAndSessionName, indented: true),
            .separator,
            .header(String(localized: "Settings.EditSession.General.TitleComponents.ForegroundJob", defaultValue: "Foreground Job", comment: "Heading in the session title components menu, above ways to show the program running in the session")),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.JobName", defaultValue: "Job Name", comment: "Session title component: the name of the program running in the session"), .job, indented: true),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.JobNameWithArguments", defaultValue: "Job Name with Arguments", comment: "Session title component: the program running in the session and its arguments"), .commandLine, indented: true),
            .separator,
            .item(String(localized: "Settings.EditSession.General.TitleComponents.Size", defaultValue: "Columns × Rows", comment: "Session title component: the session's size in columns and rows"), .size),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.Host", defaultValue: "Host", comment: "Session title component: the host name"), .host),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.User", defaultValue: "User", comment: "Session title component: the user name"), .user),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.PWD", defaultValue: "PWD", comment: "Session title component: the current directory. PWD is the name of the shell variable that holds it."), .workingDirectory),
            .item(String(localized: "Settings.EditSession.General.TitleComponents.TTY", defaultValue: "TTY", comment: "Session title component: the session's terminal device. TTY is the Unix name for it."), .TTY),
        ]
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        self.context = context
        isEnabled = enabled
        let selected = UInt(SettingsValueConversion.convert(context.value(of: Self.componentsSetting), to: Int.self) ?? 0)
        let function = iTermTuple<NSString, NSString>.fromPlistValue(context.value(of: Self.functionSetting))
        let functionName = function.firstObject as String?
        let functionIdentifier = function.secondObject as String?
        let isCustom = selected & iTermTitleComponents.custom.rawValue != 0
        let isBrowser = SettingsValueConversion.convert(context.value(of: Self.commandSetting), to: String.self) == kProfilePreferenceCommandTypeBrowserValue
        let offersAI = TitleComponentsMenu.shouldOfferAIComponent(settingEnabled: iTermAdvancedSettingsModel.aiGeneratedTabTitles(),
                                                                  components: selected)
        let providers = iTermAPIHelper.sessionTitleFunctions() ?? []
        let inputs: [AnyHashable] = [selected, functionName ?? "", functionIdentifier ?? "", isBrowser, offersAI]
            + providers.map { [$0.uniqueIdentifier, $0.displayName] as [AnyHashable] }
        guard inputs != builtFrom else {
            return
        }
        builtFrom = inputs

        let menu = NSMenu()
        menu.autoenablesItems = false
        // A pull-down menu's first item is its button's title.
        menu.addItem(NSMenuItem(title: "", action: nil, keyEquivalent: ""))
        func add(_ title: String, tag: Int, indented: Bool, on: Bool, hidden: Bool = false) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.tag = tag
            item.indentationLevel = indented ? 1 : 0
            item.state = on ? .on : .off
            item.isHidden = hidden
            menu.addItem(item)
        }
        for component in Self.components {
            if component.isSeparator {
                menu.addItem(.separator())
            } else if let tag = component.tag {
                // Browsers have no job, directory, and so on; one already chosen stays so it can
                // be turned off.
                add(component.title, tag: Int(tag.rawValue), indented: component.indented,
                    on: !isCustom && selected & tag.rawValue != 0,
                    hidden: iTermBrowserSessionTitle.shouldHideTitleComponentMenuItem(tag: Int(tag.rawValue),
                                                                                     isBrowser: isBrowser,
                                                                                     selectedComponents: selected))
            } else {
                let header = NSMenuItem(title: component.title, action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
            }
        }
        if offersAI {
            let ai = iTermTitleComponents.AI
            add(String(localized: "ProfilesGeneral.TitleComponentAIGeneratedName", defaultValue: "AI-generated name", comment: "Title component menu item in Settings > Profiles > General > Title: the short name on-device AI generates for the work on screen. Keep consistent with the “AI-generated name” wording in the aiGeneratedTabTitles advanced setting."),
                tag: Int(ai.rawValue), indented: false, on: !isCustom && selected & ai.rawValue != 0)
        }

        // Titles scripts provide, and the one chosen even if its script isn't running.
        let chosenIsListed = providers.contains { $0.uniqueIdentifier == functionIdentifier }
        if !providers.isEmpty || functionIdentifier != nil {
            menu.addItem(.separator())
        }
        for provider in providers {
            add(provider.displayName, tag: Self.functionTag, indented: false,
                on: isCustom && provider.uniqueIdentifier == functionIdentifier)
            menu.items.last?.representedObject = provider.uniqueIdentifier
        }
        if let functionIdentifier, !chosenIsListed {
            add(functionName ?? functionIdentifier, tag: Self.functionTag, indented: false, on: isCustom)
            menu.items.last?.representedObject = functionIdentifier
            menu.items.last?.isEnabled = false
        }
        self.menu = menu
        title = (isCustom ? functionName : nil) ?? TitleComponentsMenu.previewTitle(components: selected)
    }

    @objc private func choose(_ sender: Any?) {
        guard let context, let item = selectedItem else {
            return
        }
        if item.tag == Self.functionTag {
            guard let identifier = item.representedObject as? String else {
                return
            }
            DLog("Title function \(identifier)")
            context.set(iTermTuple<NSString, NSString>(object: item.title as NSString,
                                                       andObject: identifier as NSString).plistValue,
                        for: Self.functionSetting)
            context.set(Int(iTermTitleComponents.custom.rawValue), for: Self.componentsSetting)
        } else {
            let original = UInt(SettingsValueConversion.convert(context.value(of: Self.componentsSetting), to: Int.self) ?? 0)
            let updated = TitleComponentsMenu.components(afterChoosing: UInt(item.tag), original: original)
            DLog("Title components \(original) -> \(updated)")
            context.set(Int(updated), for: Self.componentsSetting)
        }
        builtFrom = nil
        refresh(in: context, enabled: isEnabled)
    }
}

/// Chooses a profile for the session: use its settings, or copy the session's settings to it.
/// Double-clicking a profile uses it.
final class EditSessionProfileChooser: NSView, SettingsFormCustomView, ProfileListViewDelegate {
    let list: ProfileListView
    let useButton: SettingsFormButton
    let copyButton: SettingsFormButton
    private weak var context: SettingsNodeContext?
    private var enabled = true
    /// The session profile and the profile it came from when the list last chose one, so it's
    /// chosen again only when they change, not whenever a setting does.
    private var shownOrigin: (session: String?, original: String?)

    init() {
        list = ProfileListView(frame: NSRect(x: 0, y: 0, width: 400, height: 200),
                               model: ProfileModel.sharedInstance())
        useButton = SettingsFormButton(title: String(localized: "Settings.EditSession.General.UseSelectedProfile",
                                                     defaultValue: "Use Selected Profile",
                                                     comment: "Button in the Edit Session window: the session takes the settings of the profile chosen in the list"))
        copyButton = SettingsFormButton(title: String(localized: "Settings.EditSession.General.CopyToSelectedProfile",
                                                      defaultValue: "Copy Current Settings to Selected Profile",
                                                      comment: "Button in the Edit Session window: the profile chosen in the list takes the session's current settings"))
        super.init(frame: .zero)
        list.delegate = self
        list.translatesAutoresizingMaskIntoConstraints = false
        list.setAccessibilityIdentifier("session.profiles")
        // One column, so no header.
        list.tableView().headerView = nil
        for button in [useButton, copyButton] {
            button.bezelStyle = .rounded
            button.isEnabled = false
        }
        useButton.setAccessibilityIdentifier("session.useSelectedProfile")
        copyButton.setAccessibilityIdentifier("session.copyToSelectedProfile")
        useButton.onAction = { [weak self] in
            self?.useSelected()
        }
        copyButton.onAction = { [weak self] in
            self?.copyToSelected()
        }
        let buttons = NSStackView(views: [copyButton, useButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(list)
        addSubview(buttons)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: leadingAnchor),
            list.trailingAnchor.constraint(equalTo: trailingAnchor),
            list.topAnchor.constraint(equalTo: topAnchor),
            list.heightAnchor.constraint(equalToConstant: 200),
            buttons.topAnchor.constraint(equalTo: list.bottomAnchor, constant: 8),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor),
            buttons.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    private var sessionProfile: [AnyHashable: Any]? {
        guard let guid = (context as? PageContext)?.profileIdentifier else {
            return nil
        }
        return ProfileModel.sessionsInstance().bookmark(withGuid: guid)
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        self.context = context
        let session = sessionProfile
        // Only profiles of the session's kind (a terminal can't become a browser).
        // Setting it reloads the list, so only when it changes.
        if let type = (session as NSDictionary?)?.profileType, type != list.profileTypes {
            list.profileTypes = type
        }
        let origin = (session: session?[KEY_GUID] as? String, original: session?[KEY_ORIGINAL_GUID] as? String)
        if origin != shownOrigin {
            shownOrigin = origin
            if let original = origin.original {
                list.selectRow(byGuid: original)
            }
        }
        self.enabled = enabled
        updateButtons()
    }

    private func updateButtons() {
        useButton.isEnabled = enabled && list.hasSelection
        copyButton.isEnabled = enabled && list.hasSelection
    }

    private func useSelected() {
        guard let guid = list.selectedGuid, let session = sessionProfile?[KEY_GUID] as? String else {
            return
        }
        EditSessionProfileActions.useProfile(guid: guid, forSessionProfileWithGuid: session)
    }

    private func copyToSelected() {
        guard let guid = list.selectedGuid, let session = sessionProfile else {
            return
        }
        EditSessionProfileActions.copy(sessionProfile: session, toProfileWithGuid: guid, window: window)
    }

    // MARK: ProfileListViewDelegate

    func profileTableSelectionDidChange(_ profileTable: Any!) {
        updateButtons()
    }

    func profileTableRowSelected(_ profileTable: Any!) {
        useSelected()
    }
}

/// The session's own hotkey, which brings it to the front from anywhere.
final class SessionHotkeyField: NSView, SettingsFormCustomView, iTermShortcutInputViewDelegate {
    private static let setting = SettingReference(ProfileKey<[String: Any]>.sessionHotkey)
    let input = iTermShortcutInputView(frame: NSRect(x: 0, y: 0, width: 215, height: 22))
    private weak var context: SettingsNodeContext?

    init() {
        super.init(frame: .zero)
        input.leaderAllowed = false
        input.purpose = .hotkey
        input.shortcutDelegate = self
        input.translatesAutoresizingMaskIntoConstraints = false
        input.setAccessibilityIdentifier("session.hotkey")
        addSubview(input)
        NSLayoutConstraint.activate([
            input.leadingAnchor.constraint(equalTo: leadingAnchor),
            input.trailingAnchor.constraint(equalTo: trailingAnchor),
            input.topAnchor.constraint(equalTo: topAnchor),
            input.bottomAnchor.constraint(equalTo: bottomAnchor),
            input.widthAnchor.constraint(equalToConstant: 215),
            input.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        self.context = context
        input.isEnabled = enabled
        // Not while a shortcut is being recorded.
        guard window?.firstResponder !== input else {
            return
        }
        let dictionary = context.value(of: Self.setting) as? [AnyHashable: Any]
        input.shortcut = dictionary.flatMap { iTermShortcut(dictionary: $0) }
    }

    func shortcutInputView(_ view: iTermShortcutInputView, didReceiveKeyPress event: NSEvent?) {
        guard let context else {
            return
        }
        DLog("Session hotkey \(view.shortcut?.stringValue ?? "cleared")")
        context.set(view.shortcut?.dictionaryValue, for: Self.setting)
        // A tmux session tells the server.
        NotificationCenter.default.post(name: NSNotification.Name(kProfileSessionHotkeyDidChange),
                                        object: (context as? PageContext)?.profileIdentifier)
    }
}

/// In place of the subtitle field when tabs can't show subtitles: says why, with a button that
/// makes the tab bar tall enough.
final class TallTabBarRequest: NSView, SettingsFormStretchingView {
    let button: SettingsFormButton

    init() {
        button = SettingsFormButton(title: String(localized: "Settings.EditSession.General.EnableTallTabBar",
                                                  defaultValue: "Enable Tall Tab Bar",
                                                  comment: "Button that makes the tab bar tall enough to show subtitles, in the Edit Session window"))
        super.init(frame: .zero)
        let message = NSTextField(wrappingLabelWithString: String(
            localized: "Settings.EditSession.General.SubtitleNeedsTallTabBar",
            defaultValue: "Subtitle support requires a taller tab bar.",
            comment: "Shown in the Edit Session window in place of the subtitle field when tabs are too short to show subtitles"))
        message.isSelectable = false
        message.textColor = .secondaryLabelColor
        // A long translation wraps rather than squeezing the row's title.
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.bezelStyle = .rounded
        button.setAccessibilityIdentifier("session.enableTallTabBar")
        button.onAction = {
            SubtitleSupport.enableTallTabBar()
        }
        let stack = NSStackView(views: [message, button])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }
}
