//
//  ProfilesTerminalViews.swift
//  iTerm2
//
//  The parts of Settings › Profiles › Terminal that aren't plain controls: the bell sound, the
//  locale summary, the paired phone's alert status, and the shell integration note.
//

import AppKit
import UniformTypeIdentifiers

/// The sound the bell plays: the system alert, an installed sound, a file the profile names, or
/// another file chosen with Other…. Choosing one plays it.
final class BellSoundPopUp: NSView, SettingsFormCustomView {
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private weak var context: SettingsNodeContext?
    private let setting = SettingReference(ProfileKey<String>.bellSound)
    private var observer: NSObjectProtocol?

    private static let otherTag = 1

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.target = self
        popup.action = #selector(choose(_:))
        addSubview(popup)
        NSLayoutConstraint.activate([
            popup.leadingAnchor.constraint(equalTo: leadingAnchor),
            popup.trailingAnchor.constraint(equalTo: trailingAnchor),
            popup.topAnchor.constraint(equalTo: topAnchor),
            popup.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        observer = NotificationCenter.default.addObserver(forName: iTermBellSound.installedSoundsDidChangeNotification,
                                                          object: nil,
                                                          queue: .main) { [weak self] _ in
            guard let self, let context = self.context else {
                return
            }
            self.refresh(in: context, enabled: self.popup.isEnabled)
        }
        // Pick up sounds added to or removed from the Sounds folders since the last scan.
        iTermBellSound.refreshInstalledSounds()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Test hook: the menu's titles.
    var titles: [String] { popup.itemTitles }

    private func value(in context: SettingsNodeContext) -> String {
        // Nil if it isn't a string, as in a hand-edited profile: the system alert.
        iTermBellSound.profileValue(fromObject: context.value(of: setting)) ?? iTermBellSound.systemAlertValue
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        popup.isEnabled = enabled
        let value = value(in: context)
        // Rebuilt each time, as the classic pane does, so a file the profile names that's gone
        // missing (or come back) shows as it is. Not while the menu is open.
        if popup.menu?.highlightedItem == nil {
            rebuild(sounds: iTermBellSound.installedSoundNames, value: value)
        }
        select(value)
    }

    private func rebuild(sounds: [String], value: String) {
        let menu = NSMenu()
        let systemAlert = NSMenuItem(title: String(localized: "Settings.Profiles.Terminal.SystemAlertSound",
                                                   defaultValue: "System Alert Sound",
                                                   comment: "Bell sound choice: the Mac's own alert sound"),
                                     action: nil, keyEquivalent: "")
        systemAlert.representedObject = iTermBellSound.systemAlertValue
        menu.addItem(systemAlert)
        menu.addItem(.separator())
        for name in sounds {
            // Localization unneeded: the installed sounds' own names.
            let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            item.representedObject = name
            menu.addItem(item)
        }
        // A profile can name a file that isn't in a Sounds folder, or that's gone. It gets an
        // item of its own so the menu shows what the profile says.
        if !value.isEmpty, !sounds.contains(value) {
            menu.addItem(.separator())
            let item = NSMenuItem(title: iTermBellSound.displayName(forProfileValue: value), action: nil, keyEquivalent: "")
            item.representedObject = value
            if !iTermBellSound.isPlayable(profileValue: value) {
                item.image = NSImage(systemSymbolName: SFSymbol.exclamationmarkTriangleFill.rawValue,
                                     accessibilityDescription: nil)
                item.toolTip = String(localized: "Settings.Profiles.Terminal.UnplayableBellSound",
                                      defaultValue: "This sound can’t be played, so the bell plays the system alert sound.",
                                      comment: "Tooltip of a bell sound the profile names that's missing or can't be played")
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let other = NSMenuItem(title: String(localized: "Settings.Profiles.Terminal.OtherBellSound",
                                             defaultValue: "Other…",
                                             comment: "Bell sound menu item that asks for an audio file"),
                               action: nil, keyEquivalent: "")
        other.tag = Self.otherTag
        menu.addItem(other)
        popup.menu = menu
    }

    private func select(_ value: String) {
        let index = popup.indexOfItem(withRepresentedObject: value)
        if index >= 0 {
            popup.selectItem(at: index)
        }
    }

    @objc private func choose(_ sender: Any?) {
        guard let context else {
            return
        }
        if popup.selectedItem?.tag == Self.otherTag {
            // It shows Other… until a file is chosen, if one is.
            select(value(in: context))
            browse(in: context)
            return
        }
        let chosen = popup.selectedItem?.representedObject as? String ?? iTermBellSound.systemAlertValue
        DLog("Choose bell sound \(chosen)")
        context.set(chosen, for: setting)
        iTermBellSoundPlayer.shared.play(profileValue: chosen)
    }

    private func browse(in context: SettingsNodeContext) {
        guard let window = context.window else {
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        panel.message = String(localized: "Settings.Profiles.Terminal.ChooseBellSound",
                               defaultValue: "Choose the sound the bell should play.",
                               comment: "Message in the panel for choosing the bell's sound")
        let guid = (context as? PageContext)?.profileIdentifier
        panel.beginSheetModal(for: window) { [weak self, weak context] response in
            guard response == .OK, let url = panel.url else {
                return
            }
            // Whether the file can be stored by name depends on what's in the Sounds folders,
            // which takes a scan to find out.
            iTermBellSound.profileValue(for: url) { value in
                guard let self, let context,
                      (context as? PageContext)?.profileIdentifier == guid else {
                    DLog("The profile changed while finding the bell sound's name")
                    return
                }
                context.set(value, for: self.setting)
                iTermBellSoundPlayer.shared.play(profileValue: value)
            }
        }
    }
}

/// What the locale choice sets, and for a custom locale, Change… to pick it.
final class LocaleSummary: NSView, SettingsFormCustomView {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let change = NSButton()
    private weak var context: SettingsNodeContext?
    private let mode = SettingReference(ProfileKey<Int>.setLocalEnvironmentVars)
    private let encoding = SettingReference(ProfileKey<Int>.characterEncoding)
    private let customLocale = SettingReference(ProfileKey<String>.customLocale)

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isSelectable = false
        change.translatesAutoresizingMaskIntoConstraints = false
        change.bezelStyle = .rounded
        change.title = String(localized: "Settings.Profiles.Terminal.ChangeLocale",
                              defaultValue: "Change…",
                              comment: "Button that picks a custom locale")
        change.target = self
        change.action = #selector(changeLocale(_:))
        change.setContentHuggingPriority(.required, for: .horizontal)
        change.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stack = NSStackView(views: [label, change])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hooks.
    var text: String { label.stringValue }
    var showsChangeButton: Bool { !change.isHidden }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // The description's color is resolved when the string is made.
        if let context {
            refresh(in: context, enabled: change.isEnabled)
        }
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        change.isEnabled = enabled && !context.isEditingCurrentSession
        let encodingValue = UInt(SettingsValueConversion.convert(context.value(of: encoding), to: Int.self) ?? 0)
        let modeValue = UInt(SettingsValueConversion.convert(context.value(of: mode), to: Int.self) ?? 0)
        change.isHidden = true
        switch iTermSetLocalVarsMode(rawValue: modeValue) {
        case .minimal:
            let guesser = iTermLocaleGuesser(encoding: encodingValue)
            guard let environment = guesser.dictionaryWithLC_CTYPE() else {
                label.stringValue = String(localized: "Settings.Profiles.Terminal.LocaleInvalidEncoding",
                                           defaultValue: "Invalid encoding: neither $LC_CTYPE nor $LANG set.",
                                           comment: "Shown when no locale variable can represent the character encoding")
                return
            }
            if let ctype = environment["LC_CTYPE"] {
                // Localization unneeded: an environment variable.
                label.stringValue = "LC_CTYPE=\(ctype)"
            } else {
                label.stringValue = String(localized: "Settings.Profiles.Terminal.LocaleMissingCType",
                                           defaultValue: "Unexpectedly missing LC_CTYPE. Report a bug.",
                                           comment: "Shown when LC_CTYPE is unexpectedly missing")
            }
        case .custom:
            change.isHidden = false
            if let locale = context.value(of: customLocale) as? String, !locale.isEmpty {
                label.attributedStringValue = attributedString(forLocale: locale)
            } else {
                label.stringValue = String(localized: "Settings.Profiles.Terminal.NoLocaleSelected",
                                           defaultValue: "No locale selected.",
                                           comment: "Shown when the custom locale hasn't been chosen")
            }
        case .setAutomatically:
            if let lang = iTermLocaleGuesser(encoding: encodingValue).valueForLanguageEnvironmentVariable(), !lang.isEmpty {
                label.attributedStringValue = attributedString(forLocale: lang)
            } else {
                label.stringValue = String(localized: "Settings.Profiles.Terminal.NoValidLocale",
                                           defaultValue: "No valid locale exists for this machine’s language and country.",
                                           comment: "Shown when no locale can be chosen automatically")
            }
        case .doNotSet, .none:
            label.stringValue = String(localized: "Settings.Profiles.Terminal.LangNotSet",
                                       defaultValue: "$LANG will not be set.",
                                       comment: "Shown when the locale variables won't be set")
        @unknown default:
            label.stringValue = ""
        }
    }

    /// LANG=… in a fixed-pitch font, then the locale's name.
    private func attributedString(forLocale locale: String) -> NSAttributedString {
        let title = iTermLocaleGuesser.title(for: locale)
            ?? String(localized: "Settings.Profiles.Terminal.NoLocaleDescription",
                      defaultValue: "(No description available)",
                      comment: "Shown when a locale has no name to show")
        let result = NSMutableAttributedString()
        // Localization unneeded: an environment variable.
        result.append(NSAttributedString(string: "LANG=\(locale)",
                                         attributes: [.font: NSFont.userFixedPitchFont(ofSize: NSFont.systemFontSize) as Any]))
        result.append(NSAttributedString(string: "\u{2002}\u{2002}\u{2002}\(title)",
                                         attributes: [.foregroundColor: NSColor.secondaryLabelColor,
                                                      .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]))
        return result
    }

    @objc private func changeLocale(_ sender: Any?) {
        guard let context else {
            return
        }
        let encodingValue = UInt(SettingsValueConversion.convert(context.value(of: encoding), to: Int.self) ?? 0)
        let prompt = iTermLocalePrompt(encoding: encodingValue)
        prompt.defaultLocale = context.value(of: customLocale) as? String
        prompt.message = String(localized: "Settings.Profiles.Terminal.SelectLocale",
                                defaultValue: "Select your preferred locale:",
                                comment: "Message asking for a custom locale")
        prompt.allowRemember = false
        _ = prompt.requestLocaleFromUser(profileName: nil, window: context.window, cancelUsesC: false)
        guard let locale = prompt.selectedLocale else {
            return
        }
        if encodingValue == String.Encoding.utf8.rawValue, !locale.contains("UTF-8") {
            let guid = (context as? PageContext)?.profileIdentifier ?? ""
            let selection = iTermWarning.show(
                withTitle: String(localized: "Settings.Profiles.Terminal.UTF8Mismatch",
                                  defaultValue: "This profile uses UTF-8, but the locale you chose doesn’t. Error messages and non-ASCII text may appear wrong.",
                                  comment: "Warning when a custom locale doesn't use UTF-8 but the profile does"),
                actions: [iTermWarningAction.localOnlyAction(withLabel: String(localized: "Settings.Profiles.Terminal.ChangeLocaleAction",
                                                                               defaultValue: "Change Locale",
                                                                               comment: "Button that picks a different locale")),
                          String(localized: "Settings.Profiles.Terminal.KeepLocale",
                                 defaultValue: "Keep This Locale",
                                 comment: "Button that keeps the chosen locale")],
                accessory: nil,
                identifier: "NoSyncUTF8Mismatch_" + guid,
                silenceable: .kiTermWarningTypePermanentlySilenceable,
                heading: String(localized: "Settings.Profiles.Terminal.WrongEncoding",
                                defaultValue: "Wrong Encoding",
                                comment: "Heading of the warning that a locale doesn't match the encoding"),
                window: context.window)
            if selection == .kiTermWarningSelection0 {
                changeLocale(sender)
                return
            }
        }
        DLog("Use custom locale \(locale)")
        context.set(locale, for: customLocale)
    }
}

/// Whether alerts can reach the paired iPhone, and if not, what to do about it.
final class CompanionAlertStatusLabel: NSTextField, SettingsFormCustomView {
    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        textColor = .secondaryLabelColor
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        // Learned asynchronously from the phone, so read each time.
        stringValue = MainActor.assumeIsolated { CompanionAlertBridge.sendToPhoneStatusMessage }
    }
}

/// Says the features above need shell integration, with a button that explains it.
final class ShellIntegrationRequiredNote: NSView, SettingsFormCustomView {
    private let button = NSButton()

    /// The note, under the row above it, until command history has been used (which shows
    /// shell integration is installed somewhere).
    static func node(id: String) -> SettingsNode {
        .custom(id: id) { _ in
            ShellIntegrationRequiredNote()
        }
        .visible(when: .custom(name: "shell integration never used") { _ in
            !iTermShellHistoryController.sharedInstance().commandHistoryHasEverBeenUsed()
        })
        .attachedToPreviousRow()
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        // Localization unneeded: the warning sign, as the page's other warnings start.
        button.title = "⚠️ " + String(localized: "Settings.Profiles.Terminal.RequiresShellIntegration",
                                      defaultValue: "These need shell integration. Learn More…",
                                      comment: "Button under the shell integration settings: they need shell integration installed; clicking explains how")
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.target = self
        button.action = #selector(explain(_:))
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {}

    @objc private func explain(_ sender: Any?) {
        iTermShellHistoryController.showInformationalMessage(in: window)
    }
}
