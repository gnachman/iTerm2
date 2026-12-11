//
//  ProfilesGeneralViews.swift
//  iTerm2
//
//  Views and rules of the new Settings window's Profiles › General page (ProfilesGeneralPage):
//  the command field, the shortcut key menu, the icon chooser, the URL schemes menu, the browser
//  plugin's status, and whether shell integration can load automatically.
//

import AppKit
import UniformTypeIdentifiers

// MARK: - Command

/// How a profile starts its sessions (KEY_CUSTOM_COMMAND's values).
enum ProfileCommandType: String {
    case loginShell = "No"
    case command = "Yes"
    case customShell = "Custom Shell"
    case ssh = "SSH"
    case browser = "Browser"

    static func of(_ context: SettingsConditionContext) -> ProfileCommandType {
        (context.value(of: SettingReference(ProfileKey<String>.customCommand)) as? String)
            .flatMap(ProfileCommandType.init(rawValue:)) ?? .loginShell
    }

    /// The user's login shell, looked up once (each lookup asks a service and waits for it).
    static let loginShellPath: String = iTermOpenDirectory.userShell() ?? "/bin/zsh"
}

/// Whether shell integration can load automatically, and why not (or what it needs).
enum ShellIntegrationSupport {
    private static let shells: Set<String> = ["bash", "fish", "nu", "xonsh", "zsh"]

    static func evaluate(in context: SettingsConditionContext) -> (enabled: Bool, reason: String?) {
        let commandLine = (context.value(of: SettingReference(ProfileKey<String>.command)) as? String) ?? ""
        switch ProfileCommandType.of(context) {
        case .command, .customShell:
            let parts = (commandLine as NSString).componentsInShellCommand()
            return check(shell: parts.first)
        case .loginShell:
            return check(shell: ProfileCommandType.loginShellPath)
        case .ssh:
            return (true, String(localized: "ProfilesGeneral.ShellIntegrationRequiresShell",
                                 defaultValue: "Requires bash, fish, nu, tcsh, xonsh, or zsh.",
                                 comment: "Reason explaining which shells support automatic shell integration"))
        case .browser:
            return (false, String(localized: "ProfilesGeneral.ShellIntegrationNotAvailableBrowser",
                                  defaultValue: "Not available with browser tabs",
                                  comment: "Reason shell integration cannot be automatically loaded for browser tabs"))
        }
    }

    private static func check(shell path: String?) -> (Bool, String?) {
        // Apple's bash disables sourcing ENV when --posix is set.
        if path == "/bin/bash" {
            return (false, String(localized: "ProfilesGeneral.ShellIntegrationNeedsNewerBash",
                                  defaultValue: "Shell integration needs a newer version of bash.",
                                  comment: "Reason automatic shell integration cannot load with Apple’s old bash"))
        }
        guard let path, !path.isEmpty else {
            return (false, nil)
        }
        let shell = (path as NSString).lastPathComponent
        if shells.contains(shell.lowercased()) {
            return (true, nil)
        }
        return (false, String(format: String(localized: "ProfilesGeneral.AutomaticLoadingUnsupportedShell",
                                             defaultValue: "Automatic loading doesn’t work with %@",
                                             comment: "Reason automatic shell integration is unsupported; %@ is the shell name"),
                              shell))
    }
}

/// The command line, with what goes with the command type: the login shell (shown, not
/// editable), a placeholder saying what to enter, a warning when the command isn't found, and
/// for SSH a Configure… button.
final class ProfileCommandField: NSView, SettingsFormCustomView, NSTextFieldDelegate {
    /// Taller as the command gets longer.
    private let field = SettingsFormTextField()
    private let warning = NSButton()
    private let configure = NSButton(title: String(localized: "Settings.Profiles.General.ConfigureSSH",
                                                   defaultValue: "Configure…",
                                                   comment: "Button that opens SSH settings for a profile whose command is ssh"),
                                     target: nil, action: nil)
    private weak var context: SettingsNodeContext?
    private let commandLine = SettingReference(ProfileKey<String>.command)
    private var completion: iTermFunctionCallTextFieldDelegate?
    /// The type last shown, to notice when it changes.
    private var type: ProfileCommandType?

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.delegate = self
        field.growsWithContent = true
        warning.translatesAutoresizingMaskIntoConstraints = false
        warning.isBordered = false
        warning.image = NSImage(systemSymbolName: SFSymbol.exclamationmarkTriangleFill.rawValue,
                                accessibilityDescription: String(localized: "Settings.Profiles.General.CommandNotFound",
                                                                 defaultValue: "Command not found",
                                                                 comment: "VoiceOver name of the warning beside a command that isn't found"))
        warning.contentTintColor = .systemYellow
        warning.target = self
        warning.action = #selector(explainWarning(_:))
        warning.isHidden = true
        configure.translatesAutoresizingMaskIntoConstraints = false
        configure.bezelStyle = .rounded
        configure.target = self
        configure.action = #selector(configureSSH(_:))
        // Beside the field's first line, as it grows.
        let accessories = NSStackView(views: [warning, configure])
        accessories.orientation = .horizontal
        accessories.alignment = .centerY
        accessories.spacing = 6
        accessories.heightAnchor.constraint(equalToConstant: field.intrinsicContentSize.height).isActive = true
        let stack = NSStackView(views: [field, accessories])
        stack.orientation = .horizontal
        stack.alignment = .top
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        field.setContentHuggingPriority(.init(200), for: .horizontal)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hooks.
    var text: String { field.stringValue }
    var placeholder: String? { field.placeholderString }
    var isEditable: Bool { field.isEnabled }
    var showsConfigureButton: Bool { !configure.isHidden }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        let newType = ProfileCommandType.of(context)
        // A different type (chosen, or another profile's) replaces what's shown, even mid-edit.
        let typeChanged = newType != type
        type = newType
        let type = newType
        configure.isHidden = type != .ssh
        field.isEnabled = enabled && type != .loginShell
        field.placeholderString = placeholder(for: type)
        let shown = type == .loginShell ? ProfileCommandType.loginShellPath : ((context.value(of: commandLine) as? String) ?? "")
        if field.currentEditor() == nil || type == .loginShell || typeChanged, field.stringValue != shown {
            if typeChanged, field.currentEditor() != nil {
                field.abortEditing()
            }
            field.stringValue = shown
        }
        updateCompletion()
        checkCommand(in: context)
    }

    private func placeholder(for type: ProfileCommandType) -> String? {
        switch type {
        case .command:
            return String(localized: "Settings.Profiles.General.CommandPlaceholder",
                          defaultValue: "Enter command to run when a new session is created",
                          comment: "Placeholder for a profile's command")
        case .customShell:
            return String(localized: "Settings.Profiles.General.CustomShellPlaceholder",
                          defaultValue: "Enter full path to shell",
                          comment: "Placeholder for the path of a profile's custom shell")
        case .ssh:
            return String(localized: "Settings.Profiles.General.SSHPlaceholder",
                          defaultValue: "Arguments to ssh",
                          comment: "Placeholder for the arguments to ssh in a profile whose command is ssh")
        case .browser, .loginShell:
            return nil
        }
    }

    /// Interpolated strings complete for commands, ssh and URLs (not for a shell's path).
    private func updateCompletion() {
        let wants = type == .command || type == .ssh || type == .browser
        if wants, completion == nil {
            let delegate = iTermFunctionCallTextFieldDelegate(pathSource: iTermVariableHistory.pathSource(for: .session),
                                                              passthrough: self,
                                                              functionsOnly: false)
            completion = delegate
            field.delegate = delegate
        } else if !wants, completion != nil {
            completion = nil
            field.delegate = self
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let context else {
            return
        }
        var text = field.stringValue
        if type == .customShell {
            // A path to a shell, without spaces.
            let stripped = text.filter { !$0.isWhitespace }
            if stripped != text {
                field.stringValue = stripped
                text = stripped
            }
        }
        context.set(text, for: commandLine)
        checkCommand(in: context)
    }

    // MARK: Command not found

    private var checkGeneration = 0

    private func checkCommand(in context: SettingsNodeContext) {
        checkGeneration += 1
        guard type == .command || type == .customShell else {
            warning.isHidden = true
            return
        }
        let line = (context.value(of: commandLine) as? String) ?? ""
        if line.isEmpty {
            warning.isHidden = false
            return
        }
        if (context.value(of: SettingReference(ProfileKey<Bool>.runCommandInLoginShell)) as? Bool) == true {
            // A shell command can't be checked without running it.
            warning.isHidden = true
            return
        }
        let filename = (line as NSString).componentsInShellCommand().first ?? ""
        let generation = checkGeneration
        iTermSlowOperationGateway.sharedInstance().checkIfExecutableRegularFile(filename, searchPaths: Self.searchPaths) { [weak self] found in
            DispatchQueue.main.async {
                guard let self, self.checkGeneration == generation else {
                    return
                }
                self.warning.isHidden = found
            }
        }
    }

    private static var searchPaths: [String] {
        (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":")
    }

    @objc private func explainWarning(_ sender: Any?) {
        let folders = (Self.searchPaths as NSArray).componentsJoinedWithOxfordComma() ?? ""
        warning.it_showWarning(String(format: String(localized: "ProfilesGeneral.CommandNotFoundWarning",
                                                     defaultValue: "Command not found. You may need to specify the full path because your shell is not used when running this command. The search path contains the following folders: %@.",
                                                     comment: "Warning shown when the command is not found on PATH; %@ is the list of folders in the search path"),
                                      folders))
    }

    // MARK: SSH

    @objc private func configureSSH(_ sender: Any?) {
        guard let context, let window else {
            return
        }
        let setting = SettingReference(ProfileKey<[String: Any]>.ssh)
        let controller = SSHConfigurationWindowController(windowNibName: "SSHConfigurationWindow")
        controller.load((context.value(of: setting) as? [String: AnyObject]) ?? [:])
        guard let sheet = controller.window else {
            return
        }
        window.beginSheet(sheet) { [weak context] response in
            guard response == .OK, let context else {
                return
            }
            DLog("Store SSH settings")
            context.set(controller.dictionaryValue, for: setting)
        }
    }
}

// MARK: - Shortcut key

/// The ⌃⌘ key that opens a new session with the profile (A–Z, 0–9). A key belongs to one profile:
/// choosing one another profile has takes it from that profile. Each key shows the profile that
/// has it.
final class ProfileShortcutPopUp: NSPopUpButton, SettingsFormCustomView {
    private weak var context: PageContext?
    private let setting = SettingReference(ProfileKey<String>.shortcut)
    private static let keys: [String] = (0..<26).map { String(UnicodeScalar(UInt8(65 + $0))) } +
        (0..<10).map { String($0) }

    init(context: SettingsNodeContext) {
        self.context = context as? PageContext
        super.init(frame: .zero, pullsDown: false)
        translatesAutoresizingMaskIntoConstraints = false
        target = self
        action = #selector(choose(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        isEnabled = enabled
        rebuild(current: (context.value(of: setting) as? String) ?? "")
    }

    /// What the menu was last built from, so it's rebuilt only when that changes (not under the
    /// user, while it's open).
    private var builtFrom: [String]?

    private func rebuild(current: String) {
        let owners = ProfileModel.sharedInstance().bookmarks().compactMap { profile -> String? in
            guard let key = profile[KEY_SHORTCUT] as? String, !key.isEmpty else {
                return nil
            }
            return key + ":" + (profile[KEY_NAME] as? String ?? "")
        }
        let inputs = [current] + owners
        guard inputs != builtFrom else {
            return
        }
        builtFrom = inputs
        removeAllItems()
        addItem(withTitle: "")
        lastItem?.representedObject = ""
        // Localization unneeded below: key combinations and profile names.
        var ownerNames = [String: String]()
        for profile in ProfileModel.sharedInstance().bookmarks() {
            if let key = profile[KEY_SHORTCUT] as? String, !key.isEmpty {
                ownerNames[key] = profile[KEY_NAME] as? String ?? ""
            }
        }
        for key in Self.keys {
            let title = ownerNames[key].map { "⌃⌘\(key) (\($0))" } ?? "⌃⌘\(key)"
            addItem(withTitle: title)
            lastItem?.representedObject = key
        }
        selectItem(at: itemArray.firstIndex { ($0.representedObject as? String) == current } ?? 0)
    }

    @objc private func choose(_ sender: Any?) {
        guard let context, let key = selectedItem?.representedObject as? String else {
            return
        }
        let model = ProfileModel.sharedInstance()!
        if !key.isEmpty {
            // Another profile with this key loses it.
            for profile in model.bookmarks() where (profile[KEY_SHORTCUT] as? String) == key &&
                (profile[KEY_GUID] as? String) != context.profileIdentifier {
                DLog("Take ⌃⌘\(key) from \(profile[KEY_NAME] ?? "")")
                model.setObject(nil, forKey: KEY_SHORTCUT, inBookmark: profile)
            }
            model.flush()
        }
        context.set(key, for: setting)
    }
}

// MARK: - Icon

/// The profile's icon: none, the running app's (a browser's favicon), or a custom image, which
/// is chosen with a file picker or dropped on the well.
final class ProfileIconChooser: NSView, SettingsFormCustomView, iTermImageWellDelegate {
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let well = iTermImageWell()
    private weak var context: SettingsNodeContext?
    private let icon = SettingReference(ProfileKey<Int>.icon)
    private let path = SettingReference(ProfileKey<String>.customIconPath)

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.target = self
        popup.action = #selector(choose(_:))
        well.translatesAutoresizingMaskIntoConstraints = false
        well.delegate = self
        // Takes a dropped image (made in code, it's never awoken from a nib, where it registers
        // for drops). It shows what's loaded for the drop, not the image as dropped.
        well.isEditable = true
        well.registerForDraggedTypes(well.registeredDraggedTypes + [.fileURL])
        well.imageScaling = .scaleProportionallyUpOrDown
        well.setAccessibilityLabel(String(localized: "Settings.Profiles.General.CustomIcon",
                                          defaultValue: "Custom icon",
                                          comment: "VoiceOver name of the image of a profile's custom icon"))
        let stack = NSStackView(views: [popup, well])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: 23),
            well.heightAnchor.constraint(equalToConstant: 23),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hook: the choices offered.
    var titles: [String] { popup.itemTitles }

    /// What the menu and image were last built from.
    private var builtForBrowser: Bool?
    private var loadedPath: String?

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        popup.isEnabled = enabled
        let browser = context.profileType == .browser
        if browser != builtForBrowser {
            builtForBrowser = browser
            rebuildMenu(browser: browser)
        }
        let chosen = SettingsValueConversion.convert(context.value(of: icon), to: Int.self) ?? 0
        popup.selectItem(withTag: chosen)
        let path = (context.value(of: self.path) as? String) ?? ""
        if path != loadedPath {
            loadedPath = path
            well.image = path.isEmpty ? nil : NSImage(contentsOfFile: path)
        }
        well.isHidden = chosen != Int(iTermProfileIcon.custom.rawValue) || well.image == nil
    }

    private func rebuildMenu(browser: Bool) {
        popup.removeAllItems()
        for (title, tag) in [
            (String(localized: "Settings.Profiles.General.NoIcon", defaultValue: "No Icon",
                    comment: "Profile icon choice: none"), Int(iTermProfileIcon.none.rawValue)),
            (browser
                ? String(localized: "Settings.Profiles.General.FaviconIcon", defaultValue: "Favicon",
                         comment: "Profile icon choice for a browser profile: the web page's icon")
                : String(localized: "Settings.Profiles.General.AppIcon", defaultValue: "Built-in Icon for Current App",
                         comment: "Profile icon choice: the icon of the app running in the session"),
             Int(iTermProfileIcon.automatic.rawValue)),
            (String(localized: "Settings.Profiles.General.CustomIconChoice", defaultValue: "Custom",
                    comment: "Profile icon choice: an image the user chooses"), Int(iTermProfileIcon.custom.rawValue)),
        ] {
            popup.addItem(withTitle: title)
            popup.lastItem?.tag = tag
        }
    }

    @objc private func choose(_ sender: Any?) {
        guard let context, let tag = popup.selectedItem?.tag else {
            return
        }
        context.set(tag, for: icon)
        if tag == Int(iTermProfileIcon.custom.rawValue), well.image == nil {
            openFilePicker()
        }
    }

    /// What NSImage opens, as the classic window allows: PDF, too, which isn't public.image.
    static var allowedContentTypes: [UTType] { NSImage.imageTypes.compactMap { UTType($0) } }

    private func openFilePicker() {
        guard let window else {
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.allowedContentTypes
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, let context = self.context else {
                return
            }
            if response == .OK, let url = panel.url {
                self.load(url.path)
            }
            if (context.value(of: self.path) as? String).flatMap({ NSImage(contentsOfFile: $0) }) == nil {
                // Nothing chosen: no icon.
                context.set(Int(iTermProfileIcon.none.rawValue), for: self.icon)
            }
        }
    }

    private func load(_ filename: String) {
        guard NSImage(contentsOfFile: filename) != nil else {
            NSSound.beep()
            return
        }
        DLog("Use icon \(filename)")
        context?.set(filename, for: path)
    }

    func imageWellDidClick(_ imageWell: iTermImageWell) {
        openFilePicker()
    }

    func imageWellDidPerformDropOperation(_ imageWell: iTermImageWell, filename: String) {
        load(filename)
    }

    /// Test hook: the well.
    var imageWell: iTermImageWell { well }
}

// MARK: - URL schemes

/// The URL schemes this profile opens: a pull-down of the schemes iTerm2 can handle, with a check
/// beside those this profile handles. Choosing one makes this profile handle it (offering to make
/// iTerm2 the default handler), or stops it. Not stored in the profile.
final class ProfileURLSchemesButton: NSPopUpButton, SettingsFormCustomView, NSMenuDelegate {
    private weak var context: PageContext?

    init(context: SettingsNodeContext) {
        self.context = context as? PageContext
        super.init(frame: .zero, pullsDown: true)
        translatesAutoresizingMaskIntoConstraints = false
        addItem(withTitle: String(localized: "Settings.Profiles.General.SelectURLSchemes",
                                  defaultValue: "Select URL Schemes…",
                                  comment: "Title of a menu of URL schemes (like ssh or http) a profile can open"))
        for scheme in Self.schemes {
            let item = NSMenuItem(title: scheme, action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = self
            menu?.addItem(item)
        }
        menu?.delegate = self
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// The schemes in the app's Info.plist, sorted.
    private static var schemes: [String] {
        let types = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] ?? []
        return types.flatMap { ($0["CFBundleURLSchemes"] as? [String]) ?? [] }.sorted()
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        isEnabled = enabled
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let services = iTermLaunchServices.sharedInstance()!
        for item in menu.items where item.action == #selector(toggle(_:)) {
            let handled = services.guid(forScheme: item.title) == context?.profileIdentifier &&
                services.iTermIsDefault(forScheme: item.title)
            item.state = handled ? .on : .off
        }
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let guid = context?.profileIdentifier else {
            return
        }
        let services = iTermLaunchServices.sharedInstance()!
        let scheme = sender.title
        if services.guid(forScheme: scheme) == guid {
            DLog("Stop handling \(scheme)")
            services.disconnectHandler(forScheme: scheme)
        } else {
            DLog("Handle \(scheme)")
            services.connectBookmark(withGuid: guid, toScheme: scheme)
        }
    }
}

// MARK: - Browser plugin

/// For a browser profile: whether the browser plugin is installed, with ways to download it,
/// reveal it, or locate it by hand.
final class BrowserPluginStatus: NSView, SettingsFormCustomView {
    private let download = NSButton(title: String(localized: "Settings.Profiles.General.DownloadBrowserPlugin",
                                                  defaultValue: "Download Browser Plugin",
                                                  comment: "Button that opens the page to download the plugin browser profiles need"),
                                    target: nil, action: nil)
    private let installed = NSButton(title: String(localized: "Settings.Profiles.General.BrowserPluginInstalled",
                                                   defaultValue: "✅ Browser Plugin Installed",
                                                   comment: "Button saying the browser plugin is installed; clicking it reveals the plugin in Finder"),
                                     target: nil, action: nil)
    private let locate = NSButton()
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        download.target = self
        download.action = #selector(downloadPlugin(_:))
        installed.target = self
        installed.action = #selector(revealPlugin(_:))
        locate.image = NSImage(systemSymbolName: SFSymbol.rectangleAndTextMagnifyingglass.rawValue,
                               accessibilityDescription: String(localized: "Settings.Profiles.General.LocatePlugin",
                                                                defaultValue: "Locate Plugin",
                                                                comment: "VoiceOver name of the button to find the browser plugin by hand"))
        locate.bezelStyle = .rounded
        locate.toolTip = String(localized: "Settings.Profiles.General.LocatePluginToolTip",
                                defaultValue: "Use this button to manually locate the browser plugin. If it can’t be found automatically, or if something is wrong with the plugin that prevents automatic identification from working, use this to fix the problem or learn why it is failing.",
                                comment: "Tooltip of the button to find the browser plugin by hand")
        locate.target = self
        locate.action = #selector(locatePlugin(_:))
        for button in [download, installed] {
            button.bezelStyle = .rounded
        }
        let stack = NSStackView(views: [download, installed, locate])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        observer = NotificationCenter.default.addObserver(forName: iTermBrowserGateway.didChange,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.update()
        }
        update()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timer?.invalidate()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        update()
    }

    private func update() {
        // false: don't check again from here, which could come back here.
        let isInstalled = iTermBrowserGateway.browserAllowed(checkIfNo: false)
        installed.isHidden = !isInstalled
        download.isHidden = isInstalled
        locate.isHidden = isInstalled
        if isInstalled {
            timer?.invalidate()
            timer = nil
        }
    }

    @objc private func revealPlugin(_ sender: Any?) {
        iTermBrowserGateway.reload()
        update()
        iTermBrowserGateway.revealInFinder()
    }

    @objc private func downloadPlugin(_ sender: Any?) {
        iTermBrowserGateway.openDownloadPage()
        // Notices when it's been installed.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.update()
        }
    }

    @objc private func locatePlugin(_ sender: Any?) {
        let finder = iTermBrowserPluginFinder()
        iTermBrowserPluginFinder.instance = finder
        finder.openFindPanel { [weak self] url in
            iTermBrowserPluginFinder.instance = nil
            guard let self, let url else {
                return
            }
            if let error = iTermBrowserGateway.didLocateBundleManually(url) {
                let warning = iTermWarning()
                warning.heading = String(localized: "ProfilesGeneral.PluginInvalidTitle", defaultValue: "Plugin Invalid",
                                         comment: "Title of the alert shown when a browser plugin is invalid")
                warning.title = error
                warning.actionLabels = [iTermLocalizedOK()]
                warning.warningType = .kiTermWarningTypePersistent
                warning.window = self.window
                warning.runModal()
            }
            self.update()
        }
    }
}
