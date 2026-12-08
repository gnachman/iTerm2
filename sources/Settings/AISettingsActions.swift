//
//  AISettingsActions.swift
//  iTerm2SharedARC
//
//  What Settings › General › AI › General does beyond storing settings: the hint saying which
//  API key authorizes a model, managing API keys, checking a local Ollama server, updating the
//  model list, and the AI plugin. Shared by the classic and new Settings windows. Ported from
//  GeneralPreferencesViewController and iTermManualAIModelsPanelController.m.
//

import AppKit

@objc(iTermAISettingsActions)
final class AISettingsActions: NSObject {
    /// Posted when whether AI may be used could have changed (consent, the plugin) or a model list
    /// update starts or ends, so both Settings windows show it.
    @objc static let availabilityDidChange = Notification.Name("iTermSettingsAIPluginStatusDidChange")

    /// A model list update is under way.
    @objc private(set) static var isUpdatingModels = false

    /// The vendors whose API keys can be entered.
    @objc static let apiKeyVendors: [NSNumber] = [
        iTermAIVendor.openAI, .anthropic, .gemini, .deepSeek, .xAI,
    ].map { NSNumber(value: $0.rawValue) }

    // MARK: - Key hints

    /// Whether a key can be entered for the vendor. A self-hosted Llama endpoint and Apple
    /// Intelligence have none, so a hint mustn't claim one.
    @objc(vendorHasEnterableKey:)
    static func hasEnterableKey(_ vendor: iTermAIVendor) -> Bool {
        switch vendor {
        case .openAI, .anthropic, .gemini, .deepSeek, .xAI:
            return true
        case .llama, .apple:
            return false
        @unknown default:
            return true
        }
    }

    /// The hint saying which key authorizes a model, shared by the AI settings and the manual model
    /// editor so they never describe one model differently. `vendor` is the vendor whose stored
    /// key would be used. The withholding flags apply only to automatic, the one kind that
    /// withholds a key from a local endpoint or a host that isn't the vendor's own. With
    /// `reportMissingKey`, a key not entered is called out using `keyIsSet`.
    @objc(keyHintForKind:vendor:withheldForLocalEndpoint:withheldForUnrecognizedHost:reportMissingKey:keyIsSet:)
    static func keyHint(kind: AICredentialKind,
                        vendor: iTermAIVendor,
                        withheldForLocalEndpoint: Bool,
                        withheldForUnrecognizedHost: Bool,
                        reportMissingKey: Bool,
                        keyIsSet: Bool) -> String {
        switch kind {
        case .none:
            return String(localized: "AIKeyHint.NoneSelected",
                          defaultValue: "No API key is sent. If the endpoint requires authentication, use a custom header.",
                          comment: "Hint shown when the user chose to send no API key for a manual AI model")
        case .modelKey:
            if reportMissingKey && !keyIsSet {
                return String(localized: "AIKeyHint.ModelKeyMissing",
                              defaultValue: "No API key has been entered for this model yet.",
                              comment: "Hint shown when a manual AI model is set to use its own API key but none is stored")
            }
            return String(localized: "AIKeyHint.ModelKey",
                          defaultValue: "Authorizes with the API key entered for this model.",
                          comment: "Hint shown when a manual AI model uses its own API key")
        case .automatic:
            if withheldForLocalEndpoint {
                // Conditional, since plain Ollama or LM Studio on localhost needs no credential.
                return String(localized: "AIKeyHint.SelfHosted",
                              defaultValue: "No API key is sent to a local endpoint. If it requires authentication, use a custom header.",
                              comment: "Hint shown when the model URL is on the local network, where iTerm2 withholds the API key")
            }
            if withheldForUnrecognizedHost {
                return String(localized: "AIKeyHint.UnrecognizedHost",
                              defaultValue: "No API key is sent automatically, since this endpoint is not run by the model’s provider. Choose the key it needs, or use a custom header.",
                              comment: "Hint shown when a manual AI model’s endpoint is not its provider’s own server (for example a third-party gateway), where the automatic API key choice sends no key")
            }
        case .vendorKey:
            break
        @unknown default:
            break
        }
        if !hasEnterableKey(vendor) {
            return String(localized: "AIKeyHint.NoKeyUsed",
                          defaultValue: "No API key is used.",
                          comment: "Hint shown when the selected model needs no API key")
        }
        if reportMissingKey && !keyIsSet {
            return String(format: String(localized: "AIKeyHint.NoKeySet",
                                         defaultValue: "No %@ API key is set yet.",
                                         comment: "Hint telling the user no API key is set yet for a provider; %@ is the provider name"),
                          iTermAIVendorProviderName(vendor) ?? "")
        }
        return String(format: String(localized: "AIKeyHint.Authorizes",
                                     defaultValue: "Authorizes with your %@ API key.",
                                     comment: "Hint telling the user which provider's API key authorizes the model; %@ is the provider name"),
                      iTermAIVendorProviderName(vendor) ?? "")
    }

    /// Every hint the manual model editor can show (it never reports a missing key), in the
    /// running language, so it can leave room for the longest.
    @objc static var editorKeyHintVariants: [String] {
        var result = [String]()
        for kind in [AICredentialKind.automatic, .vendorKey, .modelKey, .none] {
            for vendor in [iTermAIVendor.deepSeek, .gemini, .openAI, .llama, .anthropic, .apple, .xAI] {
                for withheld in [false, true] {
                    for withheldFromHost in [false, true] {
                        let hint = keyHint(kind: kind, vendor: vendor, withheldForLocalEndpoint: withheld,
                                           withheldForUnrecognizedHost: withheldFromHost,
                                           reportMissingKey: false, keyIsSet: true)
                        if !result.contains(hint) {
                            result.append(hint)
                        }
                    }
                }
            }
        }
        return result
    }

    /// The hint for the default model menu's item with this identifier, saying which key
    /// authorizes it and whether that key is set; nil when the built-in Ollama vendor is the
    /// default, whose Regular and Budget model menus take its place.
    @objc(keyHintForIdentifier:)
    static func keyHint(forIdentifier identifier: String?) -> String? {
        let settings = AIModelSettings.shared
        if settings.defaultIsOllamaVendor {
            return nil
        }
        let inferredVendor = settings.vendor(forIdentifier: identifier)
        // A manual model at a local endpoint never gets the vendor's key, whatever vendor it
        // classifies as; this uses the same policy as requests and the editor's hint.
        let endpoint = settings.endpoint(forIdentifier: identifier)
        let withheld = endpoint.map { AITermControllerObjC.modelWithholdsAPIKeyForLocalEndpoint(url: $0.url, api: $0.api) } ?? false
        // Automatic also sends nothing to a host that isn't the vendor's own.
        let withheldFromHost = endpoint.map {
            AITermControllerObjC.automaticWithholdsAPIKeyFromUnrecognizedHost(url: $0.url, api: $0.api, keyVendor: inferredVendor)
        } ?? false
        // A manual model may name its key explicitly.
        let configuration = endpoint == nil ? nil : settings.configuration(named: AIModelSettings.manualModelName(fromIdentifier: identifier),
                                                                          in: settings.configurations)
        let stored = configuration.flatMap { LLMMetadata.effectiveCredentialStoredValue(configuration: ($0 as? [String: Any]) ?? [:]) }
        let kind = AIModelCredentialObjC.kind(storedValue: stored)
        // Whether a key is set comes only from what's cached: this runs whenever the page shows or
        // the model list refreshes, and reading the keychain then would ask for access again and
        // again. Until something reads it, the hint names the key without saying it's missing.
        var presence = iTermAIKeyPresence.present
        var vendor = inferredVendor
        switch kind {
        case .modelKey:
            if let id = configuration?[kAIManualModelIDKey] as? String {
                presence = AITermControllerObjC.objcCachedModelAPIKeyPresence(forConfigurationID: id)
            } else {
                presence = .absent
            }
        case .vendorKey:
            vendor = AIModelCredentialObjC.vendor(storedValue: stored)
            presence = AITermControllerObjC.objcCachedAPIKeyPresence(for: vendor)
        case .automatic:
            if !withheld && !withheldFromHost {
                presence = AITermControllerObjC.objcCachedAPIKeyPresence(for: vendor)
            }
        case .none:
            break
        @unknown default:
            break
        }
        return keyHint(kind: kind, vendor: vendor, withheldForLocalEndpoint: withheld,
                       withheldForUnrecognizedHost: withheldFromHost,
                       reportMissingKey: presence != .unknown, keyIsSet: presence == .present)
    }

    // MARK: - API keys

    /// Asks for the API key of each vendor that has one, storing those changed.
    @objc(manageAPIKeysInWindow:completion:)
    static func manageAPIKeys(window: NSWindow?, completion: @escaping () -> Void) {
        let vendors = apiKeyVendors.compactMap { iTermAIVendor(rawValue: $0.uintValue) }
        let width: CGFloat = 620
        let rowHeight: CGFloat = 36
        let padding: CGFloat = 10
        let labelWidth: CGFloat = 90
        let fieldX = labelWidth + 14
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: width,
                                             height: 2 * padding + rowHeight * CGFloat(vendors.count)))
        var fields = [NSSecureTextField]()
        // What each field started with, so only keys the user changed are stored: a field left
        // blank because reading the keychain failed mustn't erase a good key.
        var initialValues = [String]()
        var remoteInputs = [iTermWarningRemoteInput]()
        for (index, vendor) in vendors.enumerated() {
            let name: String = iTermAIVendorProviderName(vendor) ?? ""
            let y = padding + rowHeight * CGFloat(vendors.count - 1 - index)
            let label = NSTextField(labelWithString: name)
            label.frame = NSRect(x: 0, y: y + 5, width: labelWidth, height: 22)
            label.alignment = .right
            accessory.addSubview(label)
            let field = NSSecureTextField(frame: NSRect(x: fieldX, y: y + 2, width: width - fieldX, height: 24))
            field.usesSingleLineMode = true
            field.placeholderString = String(format: String(localized: "GeneralPrefs.APIKeyPlaceholder",
                                                            defaultValue: "%@ API key",
                                                            comment: "Placeholder for an API key field; %@ is the provider name"),
                                             name)
            field.stringValue = AITermControllerObjC.apiKey(for: vendor) ?? ""
            accessory.addSubview(field)
            fields.append(field)
            initialValues.append(field.stringValue)
            // Answerable from iTerm2 Buddy too, without showing the key there.
            remoteInputs.append(iTermWarningRemoteInput.secretInput(withIdentifier: "apiKey.\(vendor.rawValue)",  // Localization unneeded
                                                                    label: name,
                                                                    textField: field))
        }
        let warning = iTermWarning()
        warning.heading = String(localized: "GeneralPrefs.ManageAIAPIKeys",
                                 defaultValue: "Manage AI API Keys",
                                 comment: "Title for the AI API keys management UI")
        warning.title = String(localized: "GeneralPrefs.KeysStoredInKeychain",
                               defaultValue: "Keys are stored securely in the macOS Keychain.",
                               comment: "Explanation that API keys are stored in the Keychain")
        warning.actionLabels = [iTermLocalizedOK(), iTermLocalizedCancel()]
        warning.accessory = accessory
        warning.remoteInputs = remoteInputs
        warning.warningType = .kiTermWarningTypePersistent
        warning.window = window
        warning.initialFirstResponder = fields.first
        let selection = warning.runModal()
        if selection == .kiTermWarningSelection0 {
            for (index, vendor) in vendors.enumerated() where fields[index].stringValue != initialValues[index] {
                AITermControllerObjC.setAPIKey(fields[index].stringValue, for: vendor)
            }
        }
        // Filling the fields read the keys, so the hint's cache is warm (and a key may have changed).
        completion()
    }

    // MARK: - Ollama

    /// Choosing the built-in Ollama vendor checks the local server at once, showing progress, so a
    /// slow or stopped server is obvious. If it fails or is cancelled, `priorDefault`
    /// (AIModelSettings.snapshot) is the default again.
    @objc(probeOllamaInWindow:restoringDefault:)
    static func probeOllama(window: NSWindow?, restoringDefault priorDefault: NSDictionary) {
        let settings = AIModelSettings.shared
        guard let window else {
            // Nowhere to show progress or a problem: don't leave an unchecked vendor the default.
            settings.restore(snapshot: priorDefault)
            return
        }
        let endpoint = LLMMetadata.defaultOllamaEndpoint
        let probe = iTermWarning()
        probe.heading = String(localized: "AISettings.ContactingOllamaTitle",
                               defaultValue: "Contacting Ollama…",
                               comment: "Progress alert title while contacting the local Ollama server")
        probe.title = String(localized: "AISettings.ContactingOllamaBody",
                             defaultValue: "Fetching the models installed on your local Ollama server.",
                             comment: "Progress alert body while contacting the local Ollama server")
        let spinner = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 320, height: 20))
        spinner.style = .bar
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        probe.accessory = spinner
        // Cancel can be pressed from iTerm2 Buddy too. The check ends the warning by pressing it.
        probe.actionLabels = [iTermLocalizedCancel()]
        probe.warningType = .kiTermWarningTypePersistent
        probe.window = window
        // Whether the check ended the warning (rather than the user cancelling), and how it went.
        var finished = false
        var failed = false
        probe.runModalAsync { _, _ in
            guard finished else {
                // Cancelled: back to what it was, not an Ollama vendor whose models never loaded.
                settings.restore(snapshot: priorDefault)
                return
            }
            guard failed else {
                // The model menus filling in say it worked.
                return
            }
            settings.restore(snapshot: priorDefault)
            iTermGeneralPreferencesShowSheet(String(localized: "AISettings.CouldNotReachOllamaTitle",
                                                    defaultValue: "Could Not Reach Ollama",
                                                    comment: "Alert title shown when the local Ollama server can't be reached"),
                                             String(format: String(localized: "AISettings.CouldNotReachOllamaBody",
                                                                   defaultValue: "Could not reach the Ollama server at %@. Make sure Ollama is running, then try again.",
                                                                   comment: "Alert body shown when the local Ollama server can't be reached; %@ is the server endpoint URL"),
                                                    endpoint),
                                             window)
        }
        refreshOllamaModels(endpoint) { didFail in
            if probe.press(actionAt: 0) {
                // The completion runs after this returns, so these are set in time.
                failed = didFail
                finished = true
                return
            }
            // The warning wasn't ended: it was cancelled already (and its completion restored the
            // default), or the window closed under it, in which case its completion never runs.
            // Either way an Ollama server that couldn't be reached mustn't stay the default.
            DLog("Ollama check finished (failed=\(didFail)) but its progress warning couldn't be ended")
            if didFail {
                settings.restore(snapshot: priorDefault)
            }
        }
    }

    /// Fetches the models on the Ollama server at the endpoint, then calls back with whether that
    /// failed. Tests replace it.
    static var refreshOllamaModels: (String, @escaping (Bool) -> Void) -> Void = { endpoint, completion in
        OllamaModelCache.shared.refresh(endpoint: endpoint, headers: [], force: true) { _, didFail in
            completion(didFail)
        }
    }

    /// Makes the default model menu's item with this identifier the default, checking the local
    /// Ollama server when that's what was chosen.
    @objc(chooseDefaultModelIdentifier:window:)
    static func chooseDefaultModel(identifier: String?, window: NSWindow?) {
        let settings = AIModelSettings.shared
        // Taken before, so a failed or cancelled check can go back.
        let prior = settings.snapshot
        if let vendor = settings.selectAsDefault(identifier: identifier),
           iTermAIVendor(rawValue: vendor.uintValue) == .llama {
            probeOllama(window: window, restoringDefault: prior)
        }
    }

    // MARK: - Model list

    /// Checks for a newer list of AI models now and says what happened.
    @objc(updateModelsInWindow:completion:)
    static func updateModels(window: NSWindow?, completion: @escaping () -> Void) {
        isUpdatingModels = true
        NotificationCenter.default.post(name: availabilityDidChange, object: nil)
        AIModelCatalogUpdater.instance.checkNow { outcome in
            isUpdatingModels = false
            NotificationCenter.default.post(name: availabilityDidChange, object: nil)
            completion()
            let title: String
            switch outcome {
            case .updated:
                title = String(localized: "GeneralPrefs.ModelUpdateDownloaded", defaultValue: "A newer AI model list was downloaded. It will take effect the next time you launch iTerm2.", comment: "Alert shown after a newer AI model list was downloaded")
            case .upToDate:
                title = String(localized: "GeneralPrefs.ModelUpdateUpToDate", defaultValue: "Your AI model list is already up to date.", comment: "Alert shown when the AI model list is already current")
            case .failed:
                title = String(localized: "GeneralPrefs.ModelUpdateFailed", defaultValue: "Couldn’t check for AI model updates. Please try again later.", comment: "Alert shown when checking for AI model updates fails")
            case .disabled:
                title = String(localized: "GeneralPrefs.ModelUpdateDisabled", defaultValue: "AI model updates are turned off in Advanced Settings (the update URL is empty).", comment: "Alert shown when AI model updates are disabled")
            case .notEnabled:
                title = String(localized: "GeneralPrefs.ModelUpdateNotEnabled", defaultValue: "Turn on AI features before checking for model updates.", comment: "Alert shown when AI is not enabled but the user checks for model updates")
            case .busy:
                title = String(localized: "GeneralPrefs.ModelUpdateBusy", defaultValue: "A check for AI model updates is already in progress.", comment: "Alert shown when an AI model update check is already running")
            case .declined:
                // They just declined the consent request; another alert would be redundant.
                return
            @unknown default:
                return
            }
            iTermWarning.show(withTitle: title,
                              actions: [iTermLocalizedOK()],
                              identifier: nil,
                              silenceable: .kiTermWarningTypePersistent,
                              window: window)
        }
    }

    // MARK: - Plugin

    @objc(installPluginForWindow:)
    static func installPlugin(window: NSWindow?) {
        guard let url = URL(string: "https://iterm2.com/ai-plugin.html") else {
            return
        }
        NSWorkspace.shared.it_open(url, target: nil, configuration: NSWorkspace.OpenConfiguration(),
                                   style: .tab, upsell: false, window: window)
    }

    @objc static func revealPlugin() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2.iTermAI") else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
