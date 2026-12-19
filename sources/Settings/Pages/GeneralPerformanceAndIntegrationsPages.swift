//
//  GeneralMagicPage.swift
//  iTerm2SharedARC
//
//  The new Settings window's General › Performance page (Instant Replay, the GPU renderer and
//  performance), General › Scripting and General › tmux pages.
//

import AppKit

final class GeneralPerformancePage: SettingsPage {
    static let identifier = "general.performance"
    static let title = LocalizedStringResource("Settings.Navigation.General.Performance",
                                               defaultValue: "Performance",
                                               comment: "Title of General › Performance (Instant Replay, the GPU renderer and processing output) in the Settings sidebar")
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

    // Titles of the checkboxes the classic window had in its Advanced GPU Settings sheet, which
    // also find the sheet's button by its classic name.
    private static let disableWhenUnpluggedTitle = LocalizedStringResource("Settings.General.Magic.DisableWhenUnplugged",
                                                                           defaultValue: "Disable GPU renderer when disconnected from power",
                                                                           comment: "Checkbox: on battery, terminals aren't drawn with the GPU")
    private static let disableInLowPowerModeTitle = LocalizedStringResource("Settings.General.Magic.DisableInLowPowerMode",
                                                                            defaultValue: "Disable GPU renderer in low power mode",
                                                                            comment: "Checkbox: in Low Power Mode, terminals aren't drawn with the GPU")
    private static let preferIntegratedGPUTitle = LocalizedStringResource("Settings.General.Magic.PreferIntegratedGPU",
                                                                          defaultValue: "Prefer integrated to discrete GPU",
                                                                          comment: "Checkbox: the GPU renderer uses the low power GPU")

    func define() -> [SettingsNode] {
        let concurrency = SettingReference(GlobalKey<Int>.maximumConcurrentTokenExecutions)
        return [
            .section(LocalizedStringResource("Settings.General.Performance.InstantReplay",
                                             defaultValue: "Instant Replay",
                                             comment: "Header of the Instant Replay setting"), [
                .row(LocalizedStringResource("Settings.General.Magic.InstantReplayMemoryPerSession",
                                             defaultValue: "Instant Replay memory per session (MB):",
                                             comment: "Label of how much memory Instant Replay may use per session, in megabytes"),
                     .textField(.irMemory, range: 0...1000)
                         .searchKeywords([
                             LocalizedStringResource("Settings.Search.General.InstantReplayMemory", defaultValue: "Instant Replay memory usage limit", comment: "Other words for “Instant Replay memory per session” (Settings › General › Performance) that find it in Settings search. Not shown."),
                         ])),
            ]),
            .section(LocalizedStringResource("Settings.General.Magic.GPURenderer",
                                             defaultValue: "GPU Renderer",
                                             comment: "Header of the GPU renderer settings"), [
                .checkbox(LocalizedStringResource("Settings.General.Magic.GPURendering",
                                                  defaultValue: "GPU rendering",
                                                  comment: "Checkbox: terminals are drawn with the GPU"),
                          .useMetal)
                    .searchDocument(LocalizedStringResource("Settings.Search.General.AdvancedGPU", defaultValue: "Advanced GPU settings", comment: "Name of a result in Settings search: the GPU renderer’s settings under “GPU rendering” (Settings › General › Performance)."),
                        identifier: "general.advancedGPU",
                        keywords: [
                            Self.disableWhenUnpluggedTitle,
                            Self.disableInLowPowerModeTitle,
                            Self.preferIntegratedGPUTitle,
                        ])
                    .toolTip(LocalizedStringResource("Settings.General.Magic.GPURenderingToolTip",
                                                     defaultValue: "When enabled, terminals are rendered using the GPU. This improves performance.",
                                                     comment: "Tooltip of the GPU rendering checkbox"))
                    .refinedBy([
                        // What the classic window has in its Advanced GPU Settings sheet.
                        .checkbox(Self.disableWhenUnpluggedTitle,
                                  .disableMetalWhenUnplugged)
                            .onChange(Self.metalSettingsDidChange),
                        .checkbox(Self.disableInLowPowerModeTitle,
                                  .disableMetalInLowPowerMode)
                            .onChange(Self.metalSettingsDidChange),
                        .checkbox(Self.preferIntegratedGPUTitle,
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
            .section(LocalizedStringResource("Settings.General.Magic.Performance",
                                             defaultValue: "Performance",
                                             comment: "Header of the performance settings"), [
                .checkbox(LocalizedStringResource("Settings.General.Magic.MaximizeThroughput",
                                                  defaultValue: "Maximize throughput at the cost of higher latency",
                                                  comment: "Checkbox: terminals update less often so output is processed faster"),
                          .metalMaximizeThroughput)
                    .onChange(Self.metalSettingsDidChange),
                .checkbox(LocalizedStringResource("Settings.General.Magic.LimitConcurrencyAutomatically",
                                                  defaultValue: "Automatically limit concurrency with many sessions",
                                                  comment: "Checkbox: iTerm2 decides how many sessions process output at once (how many CPU cores to use)"),
                          synthetic: "MaximumConcurrentTokenExecutionsAutomatic",
                          get: { context in
                              (context.value(of: concurrency) as? Int ?? 0) == 0
                          },
                          set: { context, automatic in
                              // Turning automatic off starts from the number it was using.
                              context.set(automatic ? 0 : ExecutionPermits.automaticCapacity, for: concurrency)
                          })
                    .reads([concurrency])
                    .onChange { _ in ExecutionPermits.capacityPreferenceDidChange() }
                    .enabled(when: .state(Self.limitApplies))
                    // The number to use when it isn't automatic.
                    .refinedBy(enabledWhen: !.setting(.maximumConcurrentTokenExecutions, .equals(0)), [
                        // The setting stores 0 for automatic; the slider then shows the number it stands
                        // for, disabled. A number saved on a Mac with more cores shows as the most this
                        // one allows.
                        .row(LocalizedStringResource("Settings.General.Magic.MaximumCPUCores",
                                                     defaultValue: "Maximum number of CPU cores to use:",
                                                     comment: "Label of the limit on how many sessions process terminal output at the same time, each on its own CPU core"),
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
                                     .searchKeywords([
                                         LocalizedStringResource("Settings.Search.General.SessionsProcessingOutput", defaultValue: "Sessions processing output at once", comment: "Other words for “Maximum number of CPU cores to use” (Settings › General › Performance) that find it in Settings search. Not shown."),
                                     ])
                            .reads([concurrency])
                            .onBuild { view, _ in
                                guard let slider = view as? NSSlider else {
                                    return
                                }
                                slider.numberOfTickMarks = Int(slider.maxValue - slider.minValue) + 1
                                slider.allowsTickMarkValuesOnly = true
                            }
                            .onChange { _ in ExecutionPermits.capacityPreferenceDidChange() }
                            .enabled(when: .state(Self.limitApplies))),
                    ]),
            ]),
        ]
    }
}

/// The Python API, and the scripts folder, which holds AppleScripts for the Scripts menu as well
/// as Python API scripts.
final class GeneralScriptingPage: SettingsPage {
    static let identifier = "general.scripting"
    static let title = LocalizedStringResource("Settings.Navigation.General.Scripting",
                                               defaultValue: "Scripting",
                                               comment: "Title of General › Scripting (the Python API and the folder of Python API scripts and AppleScripts) in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    /// The custom scripts folder. Scripts are looked for again once typing ends, not as each
    /// character is typed, since a partial path such as “/” would start a very slow search.
    private static var scriptsFolder: SettingsFolderField.Configuration {
        SettingsFolderField.Configuration(
            setting: SettingReference(GlobalKey<String>.customScriptsFolder),
            accessibilityName: String(localized: "Settings.General.Scripting.CustomScriptsFolderName",
                                      defaultValue: "Custom folder for Python API scripts and AppleScripts",
                                      comment: "VoiceOver name of the field holding the custom scripts folder, which holds Python API scripts and AppleScripts"),
            isValid: { FileManager.default.customScriptsFolderIsValid($0) },
            validDescription: String(localized: "Settings.General.Magic.ScriptsFolderValid",
                                     defaultValue: "Scripts can be kept in this folder.",
                                     comment: "VoiceOver description of the check mark beside a usable custom scripts folder"),
            invalidDescription: String(localized: "Settings.General.Magic.ScriptsFolderInvalid",
                                       defaultValue: "Scripts can’t be kept in this folder.",
                                       comment: "VoiceOver description of the warning beside an unusable custom scripts folder"),
            didFinishChanging: { _ in
                NotificationCenter.default.post(name: .iTermScriptsFolderDidChange, object: nil)
            })
    }

    func define() -> [SettingsNode] {
        let apiEnabled = SettingsCondition.setting(.enableAPIServer, .isOn)
        return [
            // Not only for the Python API: the Scripts menu lists the AppleScripts in it too, so
            // it can be changed with the API off.
            .section(LocalizedStringResource("Settings.General.Scripting.ScriptsFolder",
                                             defaultValue: "Scripts Folder",
                                             comment: "Header of the setting for where Python API scripts and AppleScripts are kept"), [
                .checkbox(LocalizedStringResource("Settings.General.Scripting.UseCustomScriptsFolder",
                                                  defaultValue: "Custom Python API & AppleScript scripts folder",
                                                  comment: "Checkbox: Python API scripts and AppleScripts are kept in a folder of the user's choosing"),
                          .useCustomScriptsFolder)
                    .onChange { context in
                        // With nowhere chosen yet, choose somewhere.
                        let folder = context.value(of: SettingReference(GlobalKey<String>.customScriptsFolder)) as? String ?? ""
                        if context.value(of: SettingReference(GlobalKey<Bool>.useCustomScriptsFolder)) as? Bool == true,
                           folder.isEmpty {
                            SettingsFolderField.chooseFolder(Self.scriptsFolder, context: context)
                        } else {
                            NotificationCenter.default.post(name: .iTermScriptsFolderDidChange, object: nil)
                        }
                    }
                    .refinedBy([
                        .custom(id: "general.magic.customScriptsFolder",
                                edits: [SettingReference(GlobalKey<String>.customScriptsFolder)]) { _ in
                            SettingsFolderField(Self.scriptsFolder)
                        },
                    ]),
            ]),
            .section(LocalizedStringResource("Settings.General.CloneSession",
                                             defaultValue: "Clone Session",
                                             comment: "Header of the setting for Session › Clone Session"), [
                .checkbox(LocalizedStringResource("Settings.General.CloneSession.Track",
                                                  defaultValue: "Let shells tell iTerm2 their environments, for Clone Session",
                                                  comment: "Checkbox: shells report their directory and changed exported variables so Session › Clone Session can copy them"),
                          .trackShellStateForCloning)
                    .help(LocalizedStringResource("Settings.General.CloneSession.TrackHelp",
                                                  defaultValue: "Each shell with Shell Integration tells iTerm2 its directory and the exported variables you’ve changed since it started, including any secrets you’ve exported by hand. iTerm2 keeps them only in memory. Turning this off forgets them at once. It applies to shells started after it’s turned on.",
                                                  comment: "Help for the Clone Session setting")),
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
                          })
                    .reads([SettingReference(GlobalKey<Bool>.enableAPIServer)]),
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
                     })
                     .reads(changes: [.iTermAPIHelperDidDetectChangeOfPythonAuthMethod]))
                    .help(LocalizedStringResource("Settings.General.Magic.APIAuthenticationHelp",
                                                  defaultValue: "By default, an app connecting to the Python API needs macOS’s “Automation” permission to control iTerm2. Allowing all apps to connect skips that check.",
                                                  comment: "Help for the Python API authentication setting"),
                          learnMore: URL(string: "https://iterm2.com/python-api-auth.html"))
                    .enabled(when: apiEnabled),
                // The websites browser scripts may use, and the hosts that may use the API.
                .custom(id: "general.integrations.permissions") { _ in
                    ScriptingPermissionsView()
                }
                .searchDocument(LocalizedStringResource("Settings.Search.General.ScriptingPermissions", defaultValue: "Permissions for scripts and remote hosts", comment: "Name of a result in Settings search: the list of what scripts and remote hosts may do (Settings › General › Scripting)."),
                    keywords: [
                        LocalizedStringResource("Settings.Search.General.ScriptingPermissionsSSH", defaultValue: "ssh", comment: "A word that finds “Permissions for scripts and remote hosts” (Settings › General › Scripting) in Settings search: ssh, the name of a program, usually left as is. Not shown."),
                    ],
                    verbatimKeywords: ["Python API browser JavaScript load URL allowed websites", "it2", "always allow", "api access over ssh"])
                // Usable with the API off, as in the classic window, so a grant can be revoked
                // without turning the API on, which would make it usable again.
                // The lists take the height the window has to spare.
                .fillsHeight(minimum: 0),
            ]),
        ]
    }
}

final class GeneralTmuxPage: SettingsPage {
    static let identifier = "general.tmux"
    static let title = LocalizedStringResource("Settings.Navigation.General.Tmux",
                                               defaultValue: "tmux",
                                               comment: "Title of General › tmux in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        TmuxIntegrationSettings.nodes
    }
}
