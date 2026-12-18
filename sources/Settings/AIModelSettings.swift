//
//  AIModelSettings.swift
//  iTerm2SharedARC
//
//  The default AI model for new chats and the manually configured models, as stored in settings.
//  Shared by the classic and new Settings windows, which show these and refresh when
//  `didChange` is posted. Ported from GeneralPreferencesViewController.
//

import AppKit

@objc(iTermAIModelSettings)
final class AIModelSettings: NSObject {
    @objc static let shared = AIModelSettings()

    /// Posted when the default model or the manual models change through this object.
    @objc static let didChange = Notification.Name("iTermAIModelSettingsDidChange")

    /// The default model's name when its settings were last applied, so they're applied once
    /// per change of model.
    private var lastModel: String?

    // MARK: - Default model identifiers

    /// The default model menu's items name a built-in vendor or a manual model.
    private static let providerPrefix = "provider:"
    private static let manualPrefix = "manual:"

    @objc(identifierForProvider:)
    static func identifier(forProvider provider: iTermAIVendor) -> String {
        "\(providerPrefix)\(provider.rawValue)"
    }

    @objc(identifierForManualModelName:)
    static func identifier(forManualModelName name: String?) -> String {
        manualPrefix + (name ?? "")
    }

    @objc(providerFromIdentifier:)
    static func provider(fromIdentifier identifier: String?) -> NSNumber? {
        guard let identifier, identifier.hasPrefix(providerPrefix) else {
            return nil
        }
        return NSNumber(value: UInt(Int(identifier.dropFirst(providerPrefix.count)) ?? 0))
    }

    @objc(manualModelNameFromIdentifier:)
    static func manualModelName(fromIdentifier identifier: String?) -> String? {
        guard let identifier, identifier.hasPrefix(manualPrefix) else {
            return nil
        }
        return String(identifier.dropFirst(manualPrefix.count))
    }

    /// The built-in vendors offered as defaults. Ollama is one: choosing it discovers the models
    /// installed on the local server rather than resolving a catalog model. A non-local Ollama
    /// server is still configured as a manual dynamic entry.
    @objc static let providerVendors: [NSNumber] = [
        iTermAIVendor.openAI, .anthropic, .gemini, .deepSeek, .xAI, .llama,
    ].map { NSNumber(value: $0.rawValue) }

    /// An item in the default model menu.
    @objc(iTermAIDefaultModelMenuItem)
    final class MenuItem: NSObject {
        @objc let title: String
        @objc let identifier: String
        /// A separator goes before it.
        @objc let startsGroup: Bool

        init(title: String, identifier: String, startsGroup: Bool) {
            self.title = title
            self.identifier = identifier
            self.startsGroup = startsGroup
        }
    }

    /// The default model menu: the built-in vendors, then every manual model. A dynamic
    /// (auto-discover) Ollama entry is expanded to its discovered models, each named as it
    /// resolves when a chat starts, so choosing one always maps back to a real model.
    @objc var defaultModelMenuItems: [MenuItem] {
        var items = Self.providerVendors.map { number -> MenuItem in
            let vendor = iTermAIVendor(rawValue: number.uintValue) ?? .openAI
            return MenuItem(title: iTermAIVendorProviderName(vendor),
                            identifier: Self.identifier(forProvider: vendor),
                            startsGroup: false)
        }
        for (index, model) in LLMMetadata.settingsManualModels().enumerated() {
            let vendor = LLMMetadata.objcManualVendor(api: model.api, url: model.url, modelName: model.name)
            let title = String(format: String(localized: "GeneralPrefs.DefaultModelManualTitle",
                                              defaultValue: "Manual: %1$@ — %2$@",
                                              comment: "Menu title for a manual AI model; first %@ is the model name, second is the provider"),
                               model.name, iTermAIVendorProviderName(vendor))
            items.append(MenuItem(title: title,
                                  identifier: Self.identifier(forManualModelName: model.name),
                                  startsGroup: index == 0))
        }
        return items
    }

    /// The identifier of the default model as stored.
    @objc var selectedIdentifier: String {
        if iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel) {
            return Self.identifier(forProvider: storedVendor)
        }
        return Self.identifier(forManualModelName: iTermPreferences.string(forKey: kPreferenceKeyAIModel))
    }

    private var storedVendor: iTermAIVendor {
        iTermAIVendor(rawValue: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor)) ?? .openAI
    }

    /// The built-in Ollama vendor is the default: the only case the Regular and Budget model
    /// menus apply to. A manual model, even one served by Ollama, isn't. Read from what's stored,
    /// not a menu's selection, so a pending selection can't leave those menus shown.
    @objc var defaultIsOllamaVendor: Bool {
        iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel) && storedVendor == .llama
    }

    // MARK: - Manual model configurations

    private static func string(_ configuration: [AnyHashable: Any], _ key: String) -> String? {
        configuration[key] as? String
    }

    @objc(integerIn:forKey:fallback:)
    static func integer(in configuration: [AnyHashable: Any], forKey key: String, fallback: Int) -> Int {
        (configuration[key] as? NSNumber)?.intValue ?? (configuration[key] as? NSString)?.integerValue ?? fallback
    }

    @objc(boolIn:forKey:)
    static func bool(in configuration: [AnyHashable: Any], forKey key: String) -> Bool {
        (configuration[key] as? NSNumber)?.boolValue ?? (configuration[key] as? NSString)?.boolValue ?? false
    }

    /// The manual models as saved, editable. With none saved and a manual model in use from before
    /// they were saved as a list, that one.
    @objc func mutableConfigurations() -> NSMutableArray {
        // Copy the former global headers into the models first. The editor saves an empty header
        // list for a model with none, which the migration treats as the user's choice.
        iTermMigrationHelper.migrateCustomHeadersToPerModelIfNeeded()
        let result = NSMutableArray()
        for entry in (iTermPreferences.object(forKey: kPreferenceKeyAIManualModelConfigurations) as? [Any]) ?? [] {
            // This setting syncs and can be edited by hand: drop entries whose name or URL isn't
            // a string, which would crash the code comparing them.
            guard let dict = entry as? NSDictionary,
                  dict[kAIManualModelNameKey] is String,
                  dict[kAIManualModelURLKey] is String else {
                continue
            }
            result.add(dict.mutableCopy())
        }
        if result.count == 0, !iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel),
           let legacy = legacyConfiguration() {
            result.add((legacy as NSDictionary).mutableCopy())
        }
        return result
    }

    /// The manual models, as mutableConfigurations() has them.
    var configurations: [NSDictionary] {
        (mutableConfigurations() as NSArray).compactMap { $0 as? NSDictionary }
    }

    /// The manual model configured before they were saved as a list, if any.
    private func legacyConfiguration() -> [String: Any]? {
        guard let url = iTermPreferences.string(forKey: kPreferenceKeyAITermURL), !url.isEmpty else {
            return nil
        }
        return [
            kAIManualModelIDKey: UUID().uuidString,
            kAIManualModelNameKey: iTermPreferences.string(forKey: kPreferenceKeyAIModel) ?? "gpt-4o-mini",
            kAIManualModelURLKey: url,
            kAIManualModelAPIKey: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAITermAPI),
            kAIManualModelContextWindowTokensKey: iTermPreferences.integer(forKey: kPreferenceKeyAITokenLimit),
            kAIManualModelMaxResponseTokensKey: iTermPreferences.integer(forKey: kPreferenceKeyAIResponseTokenLimit),
            kAIManualModelHostedCodeInterpreterKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedCodeInterpreter),
            kAIManualModelHostedFileSearchKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedFileSearch),
            kAIManualModelHostedWebSearchKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedWebSearch),
            kAIManualModelFunctionCallingKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureFunctionCalling),
            kAIManualModelStreamingKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureStreamingResponses),
            kAIManualModelVectorStoreKey: iTermPreferences.integer(forKey: kPreferenceKeyAIVectorStore),
            // The legacy model sends the former global headers. Saving this configuration
            // retires them, so they must come along.
            kAIManualModelCustomHeadersKey: iTermMigrationHelper.legacyGlobalCustomHeaders() ?? [],
        ]
    }

    /// Saves the manual models, dropping any without a name or URL.
    @objc func saveConfigurations(_ configurations: [NSDictionary]) {
        let clean = configurations.filter { configuration in
            guard let name = configuration[kAIManualModelNameKey] as? String, !name.isEmpty,
                  let url = configuration[kAIManualModelURLKey] as? String, !url.isEmpty else {
                return false
            }
            return true
        }.map { $0.copy() }
        iTermPreferences.setObject(clean, forKey: kPreferenceKeyAIManualModelConfigurations)
        // The models now carry their own headers. Retire the legacy global list so another Mac
        // sharing these settings doesn't copy it back into them.
        iTermMigrationHelper.retireLegacyGlobalCustomHeadersIfModelsAreConfigured()
    }

    /// The configuration named `name` in `configurations`.
    @objc(configurationNamed:in:)
    func configuration(named name: String?, in configurations: [NSDictionary]) -> NSDictionary? {
        guard let name, !name.isEmpty else {
            return nil
        }
        return configurations.first { ($0[kAIManualModelNameKey] as? String) == name }
    }

    /// The resolved manual model with this (possibly disambiguated) name. A discovered model of a
    /// dynamic entry is found here, though its name isn't a configuration's.
    @objc(settingsManualModelNamed:)
    func settingsManualModel(named name: String?) -> AIModel? {
        guard let name, !name.isEmpty else {
            return nil
        }
        return LLMMetadata.settingsManualModels().first { $0.name == name }
    }

    /// The vendor a manual model is classified as when a chat uses it.
    @objc(vendorForConfiguration:)
    func vendor(for configuration: NSDictionary) -> iTermAIVendor {
        let dict = configuration as? [AnyHashable: Any] ?? [:]
        let api = iTermAIAPI(rawValue: UInt(Self.integer(in: dict, forKey: kAIManualModelAPIKey,
                                                        fallback: Int(iTermAIAPI.chatCompletions.rawValue)))) ?? .chatCompletions
        return LLMMetadata.objcManualVendor(api: api,
                                            url: configuration[kAIManualModelURLKey] as? String ?? "",
                                            modelName: configuration[kAIManualModelNameKey] as? String ?? "")
    }

    /// A new manual model's settings, from the current model's.
    @objc func newConfiguration() -> NSDictionary {
        let savedContextTokens = iTermPreferences.integer(forKey: kPreferenceKeyAITokenLimit)
        let savedResponseTokens = iTermPreferences.integer(forKey: kPreferenceKeyAIResponseTokenLimit)
        // Named for the current model, but never the transient placeholder shown while Ollama's
        // models are discovered (it may have leaked into the setting from an earlier build).
        var name = iTermPreferences.string(forKey: kPreferenceKeyAIModel) ?? ""
        if name.isEmpty || name == LLMMetadata.pendingOllamaModelName {
            name = "gpt-4o-mini"
        }
        let result: [String: Any] = [
            kAIManualModelIDKey: UUID().uuidString,
            kAIManualModelNameKey: name,
            kAIManualModelURLKey: iTermPreferences.string(forKey: kPreferenceKeyAITermURL) ?? "",
            kAIManualModelAPIKey: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAITermAPI),
            kAIManualModelContextWindowTokensKey: savedContextTokens > 0 ? savedContextTokens : 8192,
            kAIManualModelMaxResponseTokensKey: savedResponseTokens > 0 ? savedResponseTokens : 8192,
            kAIManualModelHostedCodeInterpreterKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedCodeInterpreter),
            kAIManualModelHostedFileSearchKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedFileSearch),
            kAIManualModelHostedWebSearchKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedWebSearch),
            kAIManualModelFunctionCallingKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureFunctionCalling),
            kAIManualModelStreamingKey: iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureStreamingResponses),
            kAIManualModelVectorStoreKey: iTermPreferences.integer(forKey: kPreferenceKeyAIVectorStore),
            // A new model, so not one an older build saved (see kAIManualModelCredentialKey).
            kAIManualModelCredentialKey: AIModelCredentialObjC.storedValue(kind: .automatic, vendor: .openAI),
        ]
        return result as NSDictionary
    }

    // MARK: - The default and economy models

    /// The manual model that's the default, if one is.
    @objc var defaultManualModelName: String? {
        if iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel) {
            return nil
        }
        return iTermPreferences.string(forKey: kPreferenceKeyAIModel)
    }

    @objc var economyModelName: String? {
        get {
            let name = iTermPreferences.string(forKey: kPreferenceKeyAIEconomyModelName) ?? ""
            return name.isEmpty ? nil : name
        }
        set {
            iTermPreferences.setString(newValue ?? "", forKey: kPreferenceKeyAIEconomyModelName)
        }
    }

    /// Makes a manual model configuration the default for new chats. A dynamic (auto-discover)
    /// entry has no one model, so it can't be; its discovered models are chosen with
    /// selectAsDefault(model:).
    @objc(selectConfigurationAsDefault:)
    func selectAsDefault(configuration: NSDictionary?) {
        guard let configuration else {
            return
        }
        if Self.bool(in: configuration as? [AnyHashable: Any] ?? [:], forKey: kAIManualModelDynamicModelsKey) {
            return
        }
        // The default can't also be the economy model.
        if let name = configuration[kAIManualModelNameKey] as? String, name == economyModelName {
            economyModelName = nil
        }
        iTermPreferences.setBool(false, forKey: kPreferenceKeyUseRecommendedAIModel)
        apply(configuration: configuration)
        defaultModelDidChange()
    }

    private func apply(configuration: NSDictionary) {
        let dict = configuration as? [AnyHashable: Any] ?? [:]
        iTermPreferences.setString(dict[kAIManualModelNameKey] as? String ?? "gpt-4o-mini", forKey: kPreferenceKeyAIModel)
        iTermPreferences.setString(dict[kAIManualModelURLKey] as? String ?? "", forKey: kPreferenceKeyAITermURL)
        iTermPreferences.setObject(Self.integer(in: dict, forKey: kAIManualModelAPIKey, fallback: Int(iTermAIAPI.chatCompletions.rawValue)),
                                   forKey: kPreferenceKeyAITermAPI)
        iTermPreferences.setInteger(Self.integer(in: dict, forKey: kAIManualModelContextWindowTokensKey, fallback: 8192),
                                    forKey: kPreferenceKeyAITokenLimit)
        iTermPreferences.setInteger(Self.integer(in: dict, forKey: kAIManualModelMaxResponseTokensKey, fallback: 8192),
                                    forKey: kPreferenceKeyAIResponseTokenLimit)
        iTermPreferences.setBool(Self.bool(in: dict, forKey: kAIManualModelHostedCodeInterpreterKey), forKey: kPreferenceKeyAIFeatureHostedCodeInterpreter)
        iTermPreferences.setBool(Self.bool(in: dict, forKey: kAIManualModelHostedFileSearchKey), forKey: kPreferenceKeyAIFeatureHostedFileSearch)
        iTermPreferences.setBool(Self.bool(in: dict, forKey: kAIManualModelHostedWebSearchKey), forKey: kPreferenceKeyAIFeatureHostedWebSearch)
        iTermPreferences.setBool(Self.bool(in: dict, forKey: kAIManualModelFunctionCallingKey), forKey: kPreferenceKeyAIFeatureFunctionCalling)
        iTermPreferences.setBool(Self.bool(in: dict, forKey: kAIManualModelStreamingKey), forKey: kPreferenceKeyAIFeatureStreamingResponses)
        iTermPreferences.setInteger(Self.integer(in: dict, forKey: kAIManualModelVectorStoreKey, fallback: 0),
                                    forKey: kPreferenceKeyAIVectorStore)
        lastModel = dict[kAIManualModelNameKey] as? String
    }

    /// Makes a resolved manual model the default for new chats. Chats resolve the model by name,
    /// so the name is what matters; the rest is stored so the settings agree.
    @objc(selectModelAsDefault:)
    func selectAsDefault(model: AIModel?) {
        guard let model else {
            return
        }
        let name = model.name
        if name == economyModelName {
            economyModelName = nil
        }
        iTermPreferences.setBool(false, forKey: kPreferenceKeyUseRecommendedAIModel)
        iTermPreferences.setString(name, forKey: kPreferenceKeyAIModel)
        iTermPreferences.setString(model.url, forKey: kPreferenceKeyAITermURL)
        iTermPreferences.setObject(model.api.rawValue, forKey: kPreferenceKeyAITermAPI)
        iTermPreferences.setInteger(model.contextWindowTokens, forKey: kPreferenceKeyAITokenLimit)
        iTermPreferences.setInteger(model.maxResponseTokens, forKey: kPreferenceKeyAIResponseTokenLimit)
        iTermPreferences.setBool(model.hostedCodeInterpreterFeatureEnabled, forKey: kPreferenceKeyAIFeatureHostedCodeInterpreter)
        iTermPreferences.setBool(model.hostedFileSearchFeatureEnabled, forKey: kPreferenceKeyAIFeatureHostedFileSearch)
        iTermPreferences.setBool(model.hostedWebSearchFeatureEnabled, forKey: kPreferenceKeyAIFeatureHostedWebSearch)
        iTermPreferences.setBool(model.functionCallingFeatureEnabled, forKey: kPreferenceKeyAIFeatureFunctionCalling)
        iTermPreferences.setBool(model.streamingFeatureEnabled, forKey: kPreferenceKeyAIFeatureStreamingResponses)
        iTermPreferences.setInteger(model.vectorStoreConfig.rawValue, forKey: kPreferenceKeyAIVectorStore)
        lastModel = name
        defaultModelDidChange()
    }

    /// Makes a built-in vendor's recommended model the default for new chats.
    @objc(selectProviderAsDefault:)
    func selectAsDefault(provider: iTermAIVendor) {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyUseRecommendedAIModel)
        iTermPreferences.setObject(provider.rawValue, forKey: kPreferenceKeyAIVendor)
        // Never the transient placeholder shown while Ollama's models are discovered: it isn't a
        // model, and would show up later (as a new manual model's name, for one).
        if let model = AIModel.modelFromSettings(), model.name != LLMMetadata.pendingOllamaModelName {
            iTermPreferences.setString(model.name, forKey: kPreferenceKeyAIModel)
        }
        defaultModelDidChange()
    }

    /// Makes the default model menu's item with this identifier the default. Returns the vendor
    /// chosen when it's a built-in one.
    @objc(selectIdentifierAsDefault:)
    @discardableResult
    func selectAsDefault(identifier: String?) -> NSNumber? {
        if let provider = Self.provider(fromIdentifier: identifier) {
            selectAsDefault(provider: iTermAIVendor(rawValue: provider.uintValue) ?? .openAI)
            return provider
        }
        // The menu's manual items are resolved models, so apply by model first: a discovered
        // model's disambiguated name can equal a dynamic configuration's label, and a dynamic
        // configuration can't be the default.
        let name = Self.manualModelName(fromIdentifier: identifier)
        if let model = settingsManualModel(named: name) {
            selectAsDefault(model: model)
            return nil
        }
        if let configuration = configuration(named: name, in: configurations) {
            selectAsDefault(configuration: configuration)
            return nil
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        return nil
    }

    /// After the default model changes, its catalog settings are applied and windows refresh.
    private func defaultModelDidChange() {
        modelDidChange()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Applies the catalog's settings for the default model, once per change of model.
    @objc func modelDidChange() {
        guard let model = iTermPreferences.string(forKey: kPreferenceKeyAIModel), model != lastModel else {
            return
        }
        lastModel = model
        let metadata = AIMetadata.instance
        let api = metadata.api(for: model,
                               fallback: iTermAIAPI(rawValue: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAITermAPI)) ?? .chatCompletions)
        iTermPreferences.setObject(api.rawValue, forKey: kPreferenceKeyAITermAPI)
        if let tokens = metadata.objc_contextWindowTokens(modelName: model) {
            iTermPreferences.setObject(tokens, forKey: kPreferenceKeyAITokenLimit)
        }
        if let tokens = metadata.objc_responseTokenLimit(modelName: model) {
            iTermPreferences.setObject(tokens, forKey: kPreferenceKeyAIResponseTokenLimit)
        }
        if let url = metadata.objc_url(modelName: model) {
            iTermPreferences.setObject(url, forKey: kPreferenceKeyAITermURL)
        }
        if metadata.modelHasDefaults(model) {
            iTermPreferences.setBool(metadata.modelSupportsHostedCodeInterpreter(model), forKey: kPreferenceKeyAIFeatureHostedCodeInterpreter)
            iTermPreferences.setBool(metadata.modelSupportsHostedFileSearch(model), forKey: kPreferenceKeyAIFeatureHostedFileSearch)
            iTermPreferences.setBool(metadata.modelSupportsHostedWebSearch(model), forKey: kPreferenceKeyAIFeatureHostedWebSearch)
            iTermPreferences.setBool(metadata.modelSupportsFunctionCalling(model), forKey: kPreferenceKeyAIFeatureFunctionCalling)
            iTermPreferences.setBool(metadata.modelSupportsStreamingResponses(model), forKey: kPreferenceKeyAIFeatureStreamingResponses)
            iTermPreferences.setInteger(metadata.vectorStore(for: model), forKey: kPreferenceKeyAIVectorStore)
        }
    }

    /// Notes the model in use without applying its settings (when a window first shows them).
    @objc func noteModelInUse() {
        lastModel = iTermPreferences.string(forKey: kPreferenceKeyAIModel)
    }

    /// The default model as stored, to restore if choosing another fails.
    @objc var snapshot: NSDictionary {
        [
            "useRecommended": iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel),
            "vendor": iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor),
            "model": iTermPreferences.string(forKey: kPreferenceKeyAIModel) ?? "",
        ]
    }

    @objc(restoreSnapshot:)
    func restore(snapshot: NSDictionary) {
        iTermPreferences.setBool((snapshot["useRecommended"] as? NSNumber)?.boolValue ?? false,
                                 forKey: kPreferenceKeyUseRecommendedAIModel)
        iTermPreferences.setObject(snapshot["vendor"], forKey: kPreferenceKeyAIVendor)
        iTermPreferences.setObject(snapshot["model"], forKey: kPreferenceKeyAIModel)
        defaultModelDidChange()
    }

    // MARK: - What a menu item uses

    /// The vendor whose key authorizes the default model menu's item with this identifier, routed
    /// as choosing it would be.
    @objc(vendorForIdentifier:)
    func vendor(forIdentifier identifier: String?) -> iTermAIVendor {
        if let provider = Self.provider(fromIdentifier: identifier) {
            return iTermAIVendor(rawValue: provider.uintValue) ?? .openAI
        }
        let name = Self.manualModelName(fromIdentifier: identifier)
        if let model = settingsManualModel(named: name) {
            return LLMMetadata.objcManualVendor(api: model.api, url: model.url, modelName: model.name)
        }
        if let configuration = configuration(named: name, in: configurations) {
            return vendor(for: configuration)
        }
        return storedVendor
    }

    /// Where a manual model is, for the menu's item with this identifier. Only manual models
    /// have a URL the user chose, so only they can be local; nil for a built-in vendor's.
    @objc(iTermAIModelEndpoint)
    final class Endpoint: NSObject {
        @objc let url: String
        @objc let api: iTermAIAPI

        init(url: String, api: iTermAIAPI) {
            self.url = url
            self.api = api
        }
    }

    @objc(endpointForIdentifier:)
    func endpoint(forIdentifier identifier: String?) -> Endpoint? {
        if Self.provider(fromIdentifier: identifier) != nil {
            return nil
        }
        let name = Self.manualModelName(fromIdentifier: identifier)
        if let model = settingsManualModel(named: name) {
            return Endpoint(url: model.url, api: model.api)
        }
        if let configuration = configuration(named: name, in: configurations) {
            let dict = configuration as? [AnyHashable: Any] ?? [:]
            let api = iTermAIAPI(rawValue: UInt(Self.integer(in: dict, forKey: kAIManualModelAPIKey,
                                                            fallback: Int(iTermAIAPI.chatCompletions.rawValue)))) ?? .chatCompletions
            return Endpoint(url: configuration[kAIManualModelURLKey] as? String ?? "", api: api)
        }
        return nil
    }

    // MARK: - Warnings

    /// Someone using one manual model from before they were saved as a list had global custom
    /// headers, which that model keeps; models added afterward start without them, so say so
    /// once.
    @objc func warnAboutLegacyGlobalHeadersIfNeeded() {
        let defaults = iTermUserDefaults.userDefaults()
        let shownKey = "NoSyncAILegacyGlobalHeadersWarningShown"
        guard !defaults.bool(forKey: shownKey),
              iTermPreferences.bool(forKey: kPreferenceKeyAICustomHeadersEnabled),
              let headers = iTermPreferences.object(forKey: kPreferenceKeyAICustomHeaders) as? [Any], !headers.isEmpty else {
            return
        }
        if let configurations = iTermPreferences.object(forKey: kPreferenceKeyAIManualModelConfigurations) as? [Any],
           !configurations.isEmpty {
            // Not the legacy path; the migration handles configured models.
            return
        }
        defaults.set(true, forKey: shownKey)
        iTermWarning.show(withTitle: String(localized: "GeneralPrefs.LegacyHeadersText",
                                            defaultValue: "Your AI custom HTTP headers used to be a single global setting. Your current model keeps them, but models you add here start without them. Add the headers you need in each new model’s “Custom headers” section.",
                                            comment: "Body of alert explaining custom headers moved to per-model settings"),
                          actions: [iTermLocalizedOK()],
                          accessory: nil,
                          identifier: nil,
                          silenceable: .kiTermWarningTypePersistent,
                          heading: String(localized: "GeneralPrefs.LegacyHeadersTitle",
                                          defaultValue: "Custom Headers Are Now Set Per Model",
                                          comment: "Title of alert explaining custom headers moved to per-model settings"),
                          window: nil)
    }
}
