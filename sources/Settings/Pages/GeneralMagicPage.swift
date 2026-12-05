//
//  GeneralMagicPage.swift
//  iTerm2SharedARC
//
//  The new Settings window's General › Magic page: Instant Replay, clipboard history, the Python
//  API, the GPU renderer and performance.
//

import AppKit

final class GeneralMagicPage: SettingsPage {
    static let identifier = "general.magic"
    static let title = LocalizedStringResource("Settings.Navigation.General.Magic",
                                               defaultValue: "Magic",
                                               comment: "Title of General › Magic in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// The limit on sessions processing output does something: with the old implementation every
    /// session shares one thread, and an advanced setting can turn it off.
    static let limitApplies: SettingsStateID = {
        let id = SettingsStateID("general.magic.limitApplies")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            TaskNotifier.usesTaskIOMonitors() && ExecutionPermits.limitEnabled
        }, changes: []))
        return id
    }()

    /// This Mac has an integrated and a discrete GPU, so preferring one is a real choice.
    static let canPreferIntegratedGPU: SettingsStateID = {
        let id = SettingsStateID("general.magic.canPreferIntegratedGPU")
        // Asking is slow and the GPUs don't change, so ask once.
        let canPrefer = iTermAdvancedGPUSettingsViewController.canPreferIntegratedGPU()
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: { canPrefer }, changes: []))
        return id
    }()

    init() {}

    private static func metalSettingsDidChange(_ context: SettingsNodeContext) {
        NotificationCenter.default.post(name: .iTermMetalSettingsDidChange, object: nil)
    }

    func define() -> [SettingsNode] {
        let concurrency = SettingReference(GlobalKey<Int>.maximumConcurrentTokenExecutions)
        let apiEnabled = SettingsCondition.setting(.enableAPIServer, .isOn)
        return [
            .section(LocalizedStringResource("Settings.General.Magic.InstantReplay",
                                             defaultValue: "Instant Replay",
                                             comment: "Header of the Instant Replay setting"), [
                .row(LocalizedStringResource("Settings.General.Magic.InstantReplayMemory",
                                             defaultValue: "Memory usage per session (in MB):",
                                             comment: "Label of how much memory Instant Replay may use per session"),
                     .textField(.irMemory, range: 0...1000)),
            ]),
            .section(LocalizedStringResource("Settings.General.Magic.ClipboardHistory",
                                             defaultValue: "Clipboard History",
                                             comment: "Header of the clipboard history setting"), [
                .checkbox(LocalizedStringResource("Settings.General.Magic.SavePasteHistory",
                                                  defaultValue: "Save copy/paste and command history to disk",
                                                  comment: "Checkbox: paste history and command history are saved to disk"),
                          .savePasteHistory)
                    .onChange { _ in
                        iTermShellHistoryController.sharedInstance().backingStoreTypeDidChange()
                    },
            ]),
            .section(LocalizedStringResource("Settings.General.Magic.PythonAPI",
                                             defaultValue: "Python API",
                                             comment: "Header of the Python API settings"), [
                // Turning it on asks first and starts the server; it stays off if that fails.
                .checkbox(LocalizedStringResource("Settings.General.Magic.EnableAPI",
                                                  defaultValue: "Enable Python API",
                                                  comment: "Checkbox: scripts may control iTerm2 through its Python API"),
                          synthetic: "EnableAPIServer",
                          get: { context in
                              context.value(of: SettingReference(GlobalKey<Bool>.enableAPIServer)) as? Bool ?? false
                          },
                          set: { _, on in
                              guard on else {
                                  iTermAPIHelper.setEnabled(false)
                                  return
                              }
                              if iTermAPIHelper.confirmShouldStartServerAndUpdateUserDefaultsForced(true) {
                                  _ = iTermAPIHelper.sharedInstance()
                              }
                          }),
                .row(LocalizedStringResource("Settings.General.Magic.APIAuthentication",
                                             defaultValue: "Authentication:",
                                             comment: "Label of how apps are allowed to connect to the Python API"),
                     // Rebuilt, showing the method in use, when it changes elsewhere.
                     .popup(synthetic: "API Authentication Method",
                            .lazy(rebuildOn: [.iTermAPIHelperDidDetectChangeOfPythonAuthMethod]) { _ in [
                        .item(LocalizedStringResource("Settings.General.Magic.RequireAutomation",
                                                      defaultValue: "Require “Automation” permission",
                                                      comment: "Python API authentication: apps need macOS Automation permission"), tag: 0),
                        .item(LocalizedStringResource("Settings.General.Magic.AllowAllApps",
                                                      defaultValue: "Allow all apps to connect",
                                                      comment: "Python API authentication: any app may connect"), tag: 1),
                     ] }, get: { _ in
                        iTermAPIHelper.requireApplescriptAuth() ? 0 : 1
                     }, set: { context, tag in
                        // This may ask for an administrator's password, and stays as it was if
                        // that's refused.
                        iTermAPIHelper.setRequireApplescriptAuth(tag == 0, window: context.window)
                     }))
                    .help(LocalizedStringResource("Settings.General.Magic.APIAuthenticationHelp",
                                                  defaultValue: "By default, an app connecting to the Python API needs macOS’s “Automation” permission to control iTerm2. Allowing all apps to connect skips that check.",
                                                  comment: "Help for the Python API authentication setting"),
                          learnMore: URL(string: "https://iterm2.com/python-api-auth.html"))
                    .enabled(when: apiEnabled),
                .button(LocalizedStringResource("Settings.General.Magic.ManagePermissions",
                                                defaultValue: "Manage Permissions…",
                                                comment: "Button that shows the websites and remote hosts scripts may use"),
                        id: "general.magic.managePermissions") { context in
                    ScriptingPermissionsWindowController.presentSheet(for: context.window)
                }
                .toolTip(LocalizedStringResource("Settings.General.Magic.ManagePermissionsToolTip",
                                                 defaultValue: "Permissions for scripts and remote hosts",
                                                 comment: "Tooltip of the button that shows the websites and remote hosts scripts may use")),
                .checkbox(LocalizedStringResource("Settings.General.Magic.UseCustomScriptsFolder",
                                                  defaultValue: "Custom Python API Scripts Folder",
                                                  comment: "Checkbox: Python API scripts are kept in a folder of the user's choosing"),
                          .useCustomScriptsFolder)
                    .onChange { context in
                        // With nowhere chosen yet, choose somewhere.
                        let folder = context.value(of: SettingReference(GlobalKey<String>.customScriptsFolder)) as? String ?? ""
                        if context.value(of: SettingReference(GlobalKey<Bool>.useCustomScriptsFolder)) as? Bool == true,
                           folder.isEmpty {
                            ScriptsFolderField.chooseFolder(context: context)
                        } else {
                            NotificationCenter.default.post(name: .iTermScriptsFolderDidChange, object: nil)
                        }
                    }
                    .refinedBy([
                        .custom(id: "general.magic.customScriptsFolder",
                                edits: [SettingReference(GlobalKey<String>.customScriptsFolder)]) { _ in
                            ScriptsFolderField()
                        },
                    ]),
            ]),
            .section(LocalizedStringResource("Settings.General.Magic.GPURenderer",
                                             defaultValue: "GPU Renderer",
                                             comment: "Header of the GPU renderer settings"), [
                .checkbox(LocalizedStringResource("Settings.General.Magic.GPURendering",
                                                  defaultValue: "GPU rendering",
                                                  comment: "Checkbox: terminals are drawn with the GPU"),
                          .useMetal)
                    .toolTip(LocalizedStringResource("Settings.General.Magic.GPURenderingToolTip",
                                                     defaultValue: "When enabled, terminals are rendered using the GPU. This improves performance.",
                                                     comment: "Tooltip of the GPU rendering checkbox"))
                    .refinedBy([
                        .popover(LocalizedStringResource("Settings.General.Magic.AdvancedGPU",
                                                         defaultValue: "Advanced GPU Settings…",
                                                         comment: "Button that shows more GPU renderer settings"),
                                 id: "general.magic.advancedGPU", [
                            .checkbox(LocalizedStringResource("Settings.General.Magic.DisableWhenUnplugged",
                                                              defaultValue: "Disable GPU renderer when disconnected from power",
                                                              comment: "Checkbox: on battery, terminals aren't drawn with the GPU"),
                                      .disableMetalWhenUnplugged)
                                .onChange(Self.metalSettingsDidChange),
                            .checkbox(LocalizedStringResource("Settings.General.Magic.DisableInLowPowerMode",
                                                              defaultValue: "Disable GPU renderer in low power mode",
                                                              comment: "Checkbox: in Low Power Mode, terminals aren't drawn with the GPU"),
                                      .disableMetalInLowPowerMode)
                                .onChange(Self.metalSettingsDidChange),
                            .checkbox(LocalizedStringResource("Settings.General.Magic.PreferIntegratedGPU",
                                                              defaultValue: "Prefer integrated to discrete GPU",
                                                              comment: "Checkbox: the GPU renderer uses the low power GPU"),
                                      .preferIntegratedGPU)
                                // On a Mac with one GPU there's nothing to prefer.
                                .enabled(when: .state(Self.canPreferIntegratedGPU))
                                .onChange { context in
                                    Self.metalSettingsDidChange(context)
                                    iTermWarning.show(withTitle: String(localized: "Settings.General.Magic.RestartRequired",
                                                                        defaultValue: "You must restart iTerm2 for this change to take effect.",
                                                                        comment: "Warning that a setting change requires restarting iTerm2"),
                                                      actions: [iTermLocalizedOK()],
                                                      identifier: nil,
                                                      silenceable: .kiTermWarningTypePersistent,
                                                      window: context.window)
                                },
                        ]),
                    ]),
            ]),
            .section(LocalizedStringResource("Settings.General.Magic.Performance",
                                             defaultValue: "Performance",
                                             comment: "Header of the performance settings"), [
                .checkbox(LocalizedStringResource("Settings.General.Magic.MaximizeThroughput",
                                                  defaultValue: "Maximize throughput at the cost of higher latency",
                                                  comment: "Checkbox: terminals update less often so output is processed faster"),
                          .metalMaximizeThroughput)
                    .onChange(Self.metalSettingsDidChange),
                // The setting stores 0 for automatic; the slider then shows the number it stands
                // for, disabled. A number saved on a Mac with more cores shows as the most this
                // one allows.
                .row(LocalizedStringResource("Settings.General.Magic.ConcurrentSessions",
                                             defaultValue: "Sessions processing output at once:",
                                             comment: "Label of the limit on how many sessions process terminal output at the same time"),
                     .slider(synthetic: "MaximumConcurrentTokenExecutions",
                             range: Double(ExecutionPermits.minimumCapacity)...Double(ExecutionPermits.maximumCapacity),
                             get: { context in
                                 let configured = context.value(of: concurrency) as? Int ?? 0
                                 return Double(configured == 0 ? ExecutionPermits.automaticCapacity
                                                               : ExecutionPermits.clampedCapacity(configured))
                             },
                             set: { context, value in
                                 context.set(ExecutionPermits.clampedCapacity(Int(value.rounded())), for: concurrency)
                             })
                    .onBuild { view, _ in
                        guard let slider = view as? NSSlider else {
                            return
                        }
                        slider.numberOfTickMarks = Int(slider.maxValue - slider.minValue) + 1
                        slider.allowsTickMarkValuesOnly = true
                    }
                    .onChange { _ in ExecutionPermits.capacityPreferenceDidChange() }
                    .enabled(when: .state(Self.limitApplies) && !.setting(.maximumConcurrentTokenExecutions, .equals(0)))),
                .checkbox(LocalizedStringResource("Settings.General.Magic.ConcurrentSessionsAutomatic",
                                                  defaultValue: "Automatic",
                                                  comment: "Checkbox: iTerm2 decides how many sessions process output at once"),
                          synthetic: "MaximumConcurrentTokenExecutionsAutomatic",
                          get: { context in
                              (context.value(of: concurrency) as? Int ?? 0) == 0
                          },
                          set: { context, automatic in
                              // Turning automatic off starts from the number it was using.
                              context.set(automatic ? 0 : ExecutionPermits.automaticCapacity, for: concurrency)
                          })
                    .onChange { _ in ExecutionPermits.capacityPreferenceDidChange() }
                    .enabled(when: .state(Self.limitApplies)),
            ]),
            .section(LocalizedStringResource("Settings.General.Magic.Bonjour",
                                             defaultValue: "Bonjour",
                                             comment: "Header of the Bonjour setting"), [
                .checkbox(LocalizedStringResource("Settings.General.Magic.AddBonjourHosts",
                                                  defaultValue: "Add Bonjour hosts to Profiles",
                                                  comment: "Checkbox: hosts found on the local network with Bonjour get profiles"),
                          .enableRendezvous),
            ]),
        ]
    }
}

/// The custom scripts folder: its path, whether scripts can be kept there, and a button to choose
/// it. Scripts are looked for again once editing ends, not as each character is typed, since a
/// partial path such as “/” would start a very slow search.
final class ScriptsFolderField: NSView, SettingsFormCustomView, NSTextFieldDelegate {
    private static let setting = SettingReference(GlobalKey<String>.customScriptsFolder)
    private let field = NSTextField()
    private let status = NSImageView()
    private let browse = NSButton()
    private weak var context: SettingsNodeContext?
    private var edited = false

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.delegate = self
        field.setAccessibilityLabel(String(localized: "Settings.General.Magic.CustomScriptsFolderName",
                                           defaultValue: "Custom folder for Python API scripts",
                                           comment: "VoiceOver name of the field holding the custom scripts folder"))
        field.setContentHuggingPriority(.init(200), for: .horizontal)
        status.translatesAutoresizingMaskIntoConstraints = false
        browse.translatesAutoresizingMaskIntoConstraints = false
        browse.bezelStyle = .rounded
        browse.title = String(localized: "Settings.General.Magic.Browse",
                              defaultValue: "Browse",
                              comment: "Button that picks the custom scripts folder")
        browse.target = self
        browse.action = #selector(browse(_:))
        browse.setContentHuggingPriority(.required, for: .horizontal)
        let stack = NSStackView(views: [field, status, browse])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            status.widthAnchor.constraint(equalToConstant: 16),
            status.heightAnchor.constraint(equalToConstant: 16),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hooks.
    var path: String { field.stringValue }
    var isValidShown: Bool? {
        status.isHidden ? nil : status.image?.accessibilityDescription == Self.validDescription
    }

    private static var validDescription: String {
        String(localized: "Settings.General.Magic.ScriptsFolderValid",
               defaultValue: "Scripts can be kept in this folder.",
               comment: "VoiceOver description of the check mark beside a usable custom scripts folder")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        self.context = context
        field.isEnabled = enabled
        browse.isEnabled = enabled
        if field.currentEditor() == nil {
            field.stringValue = context.value(of: Self.setting) as? String ?? ""
        }
        updateStatus(enabled: enabled)
    }

    private func updateStatus(enabled: Bool) {
        status.isHidden = !enabled
        guard enabled else {
            return
        }
        let valid = FileManager.default.customScriptsFolderIsValid(field.stringValue)
        status.image = valid
            ? NSImage(systemSymbolName: SFSymbol.checkmarkCircleFill.rawValue, accessibilityDescription: Self.validDescription)
            : NSImage(systemSymbolName: SFSymbol.exclamationmarkTriangleFill.rawValue,
                      accessibilityDescription: String(localized: "Settings.General.Magic.ScriptsFolderInvalid",
                                                       defaultValue: "Scripts can’t be kept in this folder.",
                                                       comment: "VoiceOver description of the warning beside an unusable custom scripts folder"))
        status.contentTintColor = valid ? .systemGreen : .systemYellow
        status.toolTip = status.image?.accessibilityDescription
    }

    func controlTextDidChange(_ obj: Notification) {
        context?.set(field.stringValue, for: Self.setting)
        edited = true
        updateStatus(enabled: field.isEnabled)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if edited {
            edited = false
            NotificationCenter.default.post(name: .iTermScriptsFolderDidChange, object: nil)
        }
    }

    @objc private func browse(_ sender: Any?) {
        guard let context else {
            return
        }
        Self.chooseFolder(context: context)
    }

    /// Asks for a folder and, if one's chosen, stores it and has scripts looked for there.
    static func chooseFolder(context: SettingsNodeContext) {
        guard let window = context.window else {
            return
        }
        // Finish any typing in the field first, or it would keep showing (and then store) that.
        window.makeFirstResponder(nil)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak context] response in
            guard response == .OK, let context, let path = panel.url?.path else {
                return
            }
            DLog("Choose custom scripts folder \(path)")
            context.set(path, for: setting)
            NotificationCenter.default.post(name: .iTermScriptsFolderDidChange, object: nil)
        }
    }
}
