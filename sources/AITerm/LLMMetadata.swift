//
//  LLMMetadata.swift
//  iTerm2
//
//  Created by George Nachman on 6/6/25.
//

@objc(iTermLLMMetadata)
class LLMMetadata: NSObject {
    private enum ManualModelKey {
        static let identifier = "id"
        static let name = "name"
        static let url = "url"
        static let api = "api"
        static let contextWindowTokens = "contextWindowTokens"
        static let maxResponseTokens = "maxResponseTokens"
        static let hostedCodeInterpreter = "hostedCodeInterpreter"
        static let hostedFileSearch = "hostedFileSearch"
        static let hostedWebSearch = "hostedWebSearch"
        static let functionCalling = "functionCalling"
        static let streaming = "streaming"
        static let vectorStore = "vectorStore"
        static let supportsTemperature = "supportsTemperature"
        static let configurableThinking = "configurableThinking"
        static let vision = "vision"
        static let customHeaders = "customHeaders"
        // AIModelCredential.storedValue. Absent means the configuration
        // predates host-bound Automatic; see credential(configuration:...).
        static let credential = "credential"
        // A dynamic Ollama provider: the entry stores only the endpoint (+ auth
        // headers), and its models are discovered live from /api/tags rather than
        // named/capability-checkboxed by hand.
        static let dynamicModels = "dynamicModels"
        // For a dynamic entry: the single discovered model the user chose from the
        // popup. Empty/absent means expose EVERY discovered model (whole-server).
        static let dynamicSelectedModel = "dynamicSelectedModel"
    }

    @objc(openAIModelIsLegacy:)
    static func openAIModelIsLegacy(model: String) -> Bool {
        // Check if any modern model identifier appears anywhere in the model name.
        // This handles OpenRouter-style names like "openai/gpt-4o" where the
        // provider prefix comes before the model name.
        for identifier in iTermAdvancedSettingsModel.aiModernModelPrefixes().components(separatedBy: " ") {
            if model.contains(identifier) {
                return false
            }
        }
        return true
    }

    // Host tests compare against the normalized host: they pick which
    // vendor's key to send (and, for Azure, which header name), so a host typed
    // in capitals must not fall through to the .openAI default and carry the
    // user's OpenAI key to someone else (issue 13021).
    @objc(hostIsOpenAIAPIForURL:)
    static func hostIsOpenAIAPI(url: URL?) -> Bool {
        return url?.it_normalizedHost == "api.openai.com"
    }

    @objc(hostIsOpenGoogleAPIForURL:)
    static func hostIsGoogleAIAPI(url: URL?) -> Bool {
        return url?.it_normalizedHost == "generativelanguage.googleapis.com"
    }

    @objc(hostIsAzureAPIForURL:)
    static func hostIsAzureAIAPI(url: URL?) -> Bool {
        // The sovereign clouds' AI service hosts speak Azure's request format
        // too (an api-key header).
        return (url?.it_normalizedHost ?? "").hasSuffix(".azure.com") || hostIsAzureAIServiceAPI(url: url)
    }

    // Azure's own AI service endpoints, the only Azure hosts that are OpenAI's
    // own for picking a key. hostIsAzureAIAPI matches any *.azure.com host to
    // choose Azure's request format, but any Azure customer picks the label of
    // a VM's public DNS name (<label>.<region>.cloudapp.azure.com), so a
    // gateway there is a third party and must not get the OpenAI key.
    // Microsoft runs every host listed here: the global cloud's, Azure
    // Government's (.azure.us), Azure China's (.azure.cn), and the serverless
    // model deployments' (*.models.ai.azure.com).
    static func hostIsAzureAIServiceAPI(url: URL?) -> Bool {
        let host = url?.it_normalizedHost ?? ""
        return [".openai.azure.com",
                ".cognitiveservices.azure.com",
                ".services.ai.azure.com",
                ".models.ai.azure.com",
                ".openai.azure.us",
                ".cognitiveservices.azure.us",
                ".openai.azure.cn",
                ".cognitiveservices.azure.cn"].contains { host.hasSuffix($0) }
    }

    @objc(hostIsDeepSeekAIAPIForURL:)
    static func hostIsDeepSeekAIAPI(url: URL?) -> Bool {
        return (url?.it_normalizedHost ?? "").hasSuffix(".deepseek.com")
    }

    @objc(hostIsXAIAIAPIForURL:)
    static func hostIsXAIAIAPI(url: URL?) -> Bool {
        // xAI's regional endpoints (us.api.x.ai, ...) take the same key as
        // api.x.ai, so subdomains of it count too. The bare x.ai is the
        // marketing site, not an API host.
        let host = url?.it_normalizedHost ?? ""
        return host == "api.x.ai" || host.hasSuffix(".api.x.ai")
    }

    @objc(hostIsAnthropicAIAPIForURL:)
    static func hostIsAnthropicAIAPI(url: URL?) -> Bool {
        return (url?.it_normalizedHost ?? "").hasSuffix(".anthropic.com")
    }

    // Whether `url` is the vendor's own API host, which is the only place
    // Automatic sends that vendor's stored key. A gateway (OpenRouter, a company
    // proxy) speaking the vendor's protocol is not, since the key is a secret
    // shared with the vendor alone. nil for a vendor whose key is not tied to a
    // host: Ollama's is a self-hosted server's own token, and Apple Intelligence
    // has none.
    static func endpoint(_ url: String, isOwnHostOf vendor: iTermAIVendor) -> Bool? {
        // The Gemini URL carries a {{MODEL}} template, which is not a legal URL
        // character on every OS version. Only the host matters here.
        let parsedURL = URL(string: url) ?? URL(string: url.replacingOccurrences(of: "{{MODEL}}", with: "model"))
        switch vendor {
        case .openAI:
            return hostIsOpenAIAPI(url: parsedURL) || hostIsAzureAIServiceAPI(url: parsedURL)
        case .anthropic:
            return hostIsAnthropicAIAPI(url: parsedURL)
        case .gemini:
            return hostIsGoogleAIAPI(url: parsedURL)
        case .deepSeek:
            return hostIsDeepSeekAIAPI(url: parsedURL)
        case .xAI:
            return hostIsXAIAIAPI(url: parsedURL)
        case .llama, .apple:
            return nil
        @unknown default:
            return nil
        }
    }

    static var effectiveVendor: iTermAIVendor {
        if iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel) {
            DLog("Use \(String(describing: currentVendor?.rawValue))")
            return currentVendor ?? .openAI
        }
        if let model = model(), let vendor = model.vendor {
            DLog("Use \(vendor)")
            return vendor
        }
        DLog("Fall back to openai")
        return .openAI
    }

    static var currentVendor: iTermAIVendor? {
        iTermAIVendor(rawValue: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor))
    }

    static var alternateModels: [AIMetadata.Model] {
        guard iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel) else {
            return manualModels()
        }
        guard let currentVendor else {
            return []
        }
        return alternateModels(for: currentVendor)
    }

    static func alternateModels(for vendor: iTermAIVendor) -> [AIMetadata.Model] {
        switch vendor {
        case .openAI:
            return AIMetadata.alternateOpenAIModels
        case .deepSeek:
            return AIMetadata.alternateDeepSeekModels
        case .xAI:
            return AIMetadata.alternateXAIModels
        case .gemini:
            return AIMetadata.alternateGeminiModels
        case .llama:
            // Ollama is a dynamic vendor: its models are discovered from the
            // local server, not a static catalog.
            return discoveredOllamaModels()
        case .anthropic:
            return AIMetadata.alternateAnthropicModels
        case .apple:
            return AIMetadata.alternateAppleModels
        @unknown default:
            return []
        }
    }

    static func recommendedModel(for vendor: iTermAIVendor) -> AIMetadata.Model? {
        switch vendor {
        case .openAI:
            return AIMetadata.recommendedOpenAIModel
        case .deepSeek:
            return AIMetadata.recommendedDeepSeekModel
        case .xAI:
            return AIMetadata.recommendedXAIModel
        case .gemini:
            return AIMetadata.recommendedGeminiModel
        case .llama:
            // The Ollama vendor's models are discovered from the local server, so
            // there is no sane automatic choice of a default. The user picks one
            // explicitly (the "Regular model" popup, stored in
            // kPreferenceKeyAIOllamaRegularModel).
            let discovered = discoveredOllamaModels()
            let chosen = iTermPreferences.string(forKey: kPreferenceKeyAIOllamaRegularModel) ?? ""
            if !chosen.isEmpty {
                // A model was explicitly chosen: honor it when installed. If it is
                // transiently missing from discovery (server restarting, the tag being
                // re-pulled, or /api/tags briefly returned a subset), return the
                // pending placeholder rather than silently substituting a DIFFERENT
                // discovered tag - a new chat should wait for discovery, not start on a
                // model the user didn't choose.
                return discovered.first(where: { $0.name == chosen }) ?? pendingOllamaModel()
            }
            // No explicit choice yet: fall back to the lexicographically-first
            // discovered tag for determinism, or the placeholder while discovery is
            // pending so the vendor never crosses to a cloud default.
            return discovered.sorted { $0.name < $1.name }.first ?? pendingOllamaModel()
        case .anthropic:
            return AIMetadata.recommendedAnthropicModel
        case .apple:
            return AIMetadata.recommendedAppleModel
        @unknown default:
            return nil
        }
    }

    static func manualModels() -> [AIMetadata.Model] {
        let configuredModels = manualConfiguredModels()
        if !configuredModels.isEmpty {
            return configuredModels
        }
        if iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel) {
            return []
        }
        if let model = legacyManualModel() {
            return [model]
        }
        return []
    }

    // The RESOLVED manual models for the Settings default-model popup: a dynamic
    // Ollama entry is expanded to the discovered tag(s) it exposes, with the same
    // (disambiguated) names the chat picker uses. Because each name here is exactly
    // what resolves at request time, an item selected as the default always maps
    // back to a real model, so dynamic entries no longer need special-casing.
    @objc static func settingsManualModels() -> [AIModel] {
        return manualModels().map { AIModel($0) }
    }

    // Single source of truth for resolving a pinned/persisted model NAME to a model,
    // so the UI (ChatViewController), request routing (AIConversation.complete), and
    // capability gating (ChatAgent) never disagree about where a turn actually goes.
    // A manual/configured model wins over a built-in catalog entry of the same name
    // (a user proxying a known model reaches their own url/api), and discovered
    // built-in Ollama tags are included so a chat pinned to a LOCAL model routes to
    // the local server rather than silently falling through to the global (possibly
    // cloud) default.
    static func model(named name: String?) -> AIMetadata.Model? {
        guard let name, !name.isEmpty else {
            return nil
        }
        if name == pendingOllamaModelName {
            // A chat that picked the built-in Ollama vendor before discovery landed
            // is pinned to the placeholder. Once a local model is available, the
            // placeholder means "the Ollama vendor's recommended model". Until then
            // it resolves to nothing (see unavailableLocalModelError), never to a
            // model the request path could send anywhere.
            return realOllamaModel(recommendedModel(for: .llama))
        }
        return manualModels().first { $0.name == name }
            ?? AIMetadata.instance.models.first { $0.name == name }
            ?? discoveredOllamaModels().first { $0.name == name }
    }

    private static func realOllamaModel(_ model: AIMetadata.Model?) -> AIMetadata.Model? {
        guard let model, model.name != pendingOllamaModelName else {
            return nil
        }
        return model
    }

    // A pinned model name that belongs to Ollama but resolves to no model (the
    // discovery placeholder while no local model is available, or an Ollama tag
    // that is no longer installed) must not fall through to the global default,
    // which may be a cloud vendor: a user who picked a local model for privacy
    // would otherwise have their messages sent to that vendor. Returns the error
    // to show instead of sending, or nil when the name resolves or is not an
    // Ollama model.
    static func unavailableLocalModelError(forPinnedModelNamed name: String?) -> AIError? {
        guard let name, !name.isEmpty, model(named: name) == nil else {
            return nil
        }
        if name == pendingOllamaModelName {
            return noOllamaModelError()
        }
        guard vendor(forModelName: name) == .llama else {
            return nil
        }
        return modelUnavailableError(name: name)
    }

    private static func noOllamaModelError() -> AIError {
        return AIError(String(localized: "LLMMetadata.NoOllamaModel",
                              defaultValue: "No Ollama model was found. Start Ollama, or start a new chat with a different AI provider.",
                              comment: "Error shown in an AI chat set to a local Ollama model when no Ollama model is available, instead of sending the message to a different AI provider"))
    }

    private static func modelUnavailableError(name: String) -> AIError {
        return AIError(String(localized: "LLMMetadata.ModelUnavailable",
                              defaultValue: "The model “\(name)” is not available. If it is an Ollama model, start Ollama. Otherwise, start a new chat with a different model.",
                              comment: "Error shown in an AI chat whose Llama-family model is no longer available, instead of sending the message to a different AI provider. The placeholder is the model's name."))
    }

    // Not a real vendor: the value stored as a chat's pinned vendor
    // (Chat.modelVendor) when its pin is a manual model on a non-Ollama API that
    // is not at its vendor's own public API host (see inferredVendor). Such a
    // model's own vendor is guessed from its name and host, and an unrecognized
    // host (a local OpenAI-compatible server, a company gateway) counts as OpenAI,
    // so it can't say where the chat may go once the manual model is removed or
    // renamed.
    // A pin with this vendor resolves only among the configured manual models and
    // otherwise fails (see resolvePinnedModel), like an Ollama pin. The raw value is
    // outside iTermAIVendor's range; builds that don't know it find no recommended
    // or alternate model for it, so their routing fails closed too (though a build
    // that stores vendors without knowing this one may clear it at launch).
    // Turning on Use Recommended Model drops the legacy single manual model, so
    // chats pinned to it then fail rather than move to a catalog model.
    static let manualModelPinVendor = iTermAIVendor(rawValue: 1000)!

    // Whether a chat pinned with `vendor` must fail rather than run on a different
    // model when its pinned name doesn't resolve within that vendor.
    static func pinnedVendorFailsClosed(_ vendor: iTermAIVendor?) -> Bool {
        return vendor == .llama || vendor == manualModelPinVendor
    }

    // The vendor a chat pinned to `name` belongs to, as far as can be told now: the
    // vendor of the model the name resolves to, else the built-in Ollama vendor for
    // the discovery placeholder, a Llama-family name, or a name in Ollama's
    // "model:tag" form (cloud vendors' model names have no colon, so an unresolved
    // one is an Ollama tag that is gone; that includes a deleted OpenAI fine-tune
    // "ft:..." name, which then fails closed). nil when the name resolves to nothing
    // and does not look like an Ollama model. A manual model on a non-Ollama API
    // gets manualModelPinVendor rather than its host- or name-guessed vendor, which
    // would send the chat to OpenAI's cloud once the manual model is removed,
    // unless it is at its vendor's own public API host: then the chat can stay
    // with that vendor. Used to
    // stamp a chat's pin with its vendor (Chat.modelVendor) and to backfill chats
    // pinned before the vendor was stored.
    static func inferredVendor(forPinnedModelNamed name: String?) -> iTermAIVendor? {
        guard let name, !name.isEmpty else {
            return nil
        }
        if let resolved = model(named: name) {
            if let manual = manualModels().first(where: { $0.name == name }), manual.api != .llama {
                return publicAPIHostVendor(of: manual) ?? manualModelPinVendor
            }
            return resolved.vendor
        }
        if name == pendingOllamaModelName || vendor(forModelName: name) == .llama || name.contains(":") {
            return .llama
        }
        return nil
    }

    // The vendor whose own public API host `model` is at (api.openai.com, not an
    // Azure deployment or other gateway), nil otherwise. A chat on such a manual
    // model that is later removed may fall back to that vendor's recommended
    // model, which is served from the same host.
    private static func publicAPIHostVendor(of model: AIMetadata.Model) -> iTermAIVendor? {
        guard let vendor = model.vendor else {
            return nil
        }
        let url = URL(string: model.url) ?? URL(string: model.url.replacingOccurrences(of: "{{MODEL}}", with: "model"))
        switch vendor {
        case .openAI:
            return hostIsOpenAIAPI(url: url) ? vendor : nil
        case .anthropic:
            return hostIsAnthropicAIAPI(url: url) ? vendor : nil
        case .gemini:
            return hostIsGoogleAIAPI(url: url) ? vendor : nil
        case .deepSeek:
            return hostIsDeepSeekAIAPI(url: url) ? vendor : nil
        case .xAI:
            return hostIsXAIAIAPI(url: url) ? vendor : nil
        case .llama, .apple:
            return nil
        @unknown default:
            return nil
        }
    }

    // Resolves a chat's pinned model within the vendor the chat is pinned to, so a
    // pin that no longer resolves never falls through to a different vendor (the
    // global default may be a cloud vendor). Success(nil) means "use the global
    // default" and is only possible for a legacy pin with no known vendor.
    //
    // - Ollama (`.llama`): the name must resolve to an Ollama model. A local model
    //   that is gone (removed from Ollama, or a server that is down) fails the
    //   turn, as does a same-named model of another vendor. Messages for a local
    //   model are never sent anywhere else, not even to a different local model.
    // - manualModelPinVendor: the name must be a configured manual model (of any
    //   API, so an edit to its API or URL is honored). A manual model that was
    //   removed or renamed fails the turn, even when a built-in model has its name.
    // - Any other vendor: the model the name resolves to, whatever its vendor, so
    //   an edit to a manual model's API or URL is honored. A name that resolves to
    //   nothing gets the vendor's recommended model, the same rule the chat UI
    //   applies to a model retired from the catalog.
    static func resolvePinnedModel(named name: String,
                                   vendor: iTermAIVendor?) -> Result<AIMetadata.Model?, AIError> {
        guard let vendor else {
            if let error = unavailableLocalModelError(forPinnedModelNamed: name) {
                return .failure(error)
            }
            return .success(model(named: name))
        }
        if vendor == .llama {
            if let local = ollamaModel(named: name) {
                return .success(local)
            }
            return .failure(unavailablePinnedOllamaModelError(name: name))
        }
        if vendor == manualModelPinVendor {
            if let manual = manualModels().first(where: { $0.name == name }) {
                return .success(manual)
            }
            return .failure(unavailablePinnedManualModelError(name: name))
        }
        if let resolved = model(named: name) {
            return .success(resolved)
        }
        if let fallback = recommendedModel(for: vendor) ?? alternateModels(for: vendor).first {
            return .success(fallback)
        }
        return .failure(modelUnavailableError(name: name))
    }

    // `name` resolved among Ollama models only (manual Ollama entries and the
    // built-in server's discovered tags), so a same-named model of another vendor
    // neither shadows a tag that is still installed nor stands in for one that is
    // gone.
    private static func ollamaModel(named name: String) -> AIMetadata.Model? {
        if name == pendingOllamaModelName {
            return realOllamaModel(recommendedModel(for: .llama))
        }
        return manualModels().first { $0.name == name && $0.vendor == .llama }
            ?? discoveredOllamaModels().first { $0.name == name }
    }

    private static func unavailablePinnedOllamaModelError(name: String) -> AIError {
        if name == pendingOllamaModelName {
            return noOllamaModelError()
        }
        return AIError(String(localized: "LLMMetadata.OllamaModelUnavailable",
                              defaultValue: "The Ollama model “\(name)” is not available. Make sure Ollama is running and the model is installed, or choose a different model for this chat.",
                              comment: "Error shown in an AI chat pinned to a local Ollama model that Ollama no longer lists (for example, it was removed), instead of sending the message to a different AI provider. The placeholder is the model's name."))
    }

    private static func unavailablePinnedManualModelError(name: String) -> AIError {
        return AIError(String(localized: "LLMMetadata.ManualModelUnavailableIn",
                              defaultValue: "The model “\(name)” is no longer configured in “\(SettingsPathReference.manageAIModels.pathWithoutLoadingSettings)”. Add it again with the same name, or start a new chat with a different model.",
                              comment: "Error shown in an AI chat that uses a model the user configured manually (for example, one on a local server) after that model was removed or renamed in Settings, instead of sending the message to a different AI provider. The second placeholder (the first is the model’s name) is the path to a setting in Settings, such as “Settings › AI › General › Manage AI Models…”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."))
    }

    // What the chat UI shows for a chat pinned to a manual model that is no longer
    // configured: the pinned name with no vendor and no URL, so the chat doesn't
    // appear to be on OpenAI (the vendor guessed for an unrecognized host) and a
    // turn sent with it fails (resolvePinnedModel). It never resolves to anything.
    static func unavailablePinnedManualModel(named name: String) -> AIMetadata.Model {
        return AIMetadata.Model(name: name,
                                contextWindowTokens: OllamaModelDiscovery.defaultContextWindow,
                                maxResponseTokens: OllamaModelDiscovery.defaultContextWindow,
                                url: "", api: .chatCompletions,
                                features: [], vectorStoreConfig: .disabled,
                                vendor: nil)
    }

    // What the chat UI shows for a chat pinned to an Ollama model that no longer
    // resolves: the pinned name on the Ollama vendor, so the chat stays on Ollama
    // and a turn sent with it fails (resolvePinnedModel) instead of the UI
    // substituting a model from a different vendor or a different local model.
    static func unavailablePinnedOllamaModel(named name: String) -> AIMetadata.Model {
        var model = pendingOllamaModel()
        model.name = name
        return model
    }

    static func model() -> AIMetadata.Model? {
        if iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel),
           let vendor = iTermAIVendor(rawValue: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor)) {
            return recommendedModel(for: vendor)
        }
        let manualModels = manualModels()
        if let name = iTermPreferences.string(forKey: kPreferenceKeyAIModel),
           let model = manualModels.first(where: { $0.name == name }) {
            return model
        }
        if let model = manualModels.first {
            return model
        }
        return nil
    }

    // The economy model to prefer for high-frequency or low-stakes AI work
    // (the screen-watch poller, command safety checks): a cheaper same-vendor
    // model where the primary chat model would be overkill and too expensive to
    // run repeatedly. A user-designated economy model (toggled in Manual AI
    // Models) wins; otherwise the configured catalog model's economy variant
    // (AIMetadata.economyModel(for:)), which preserves the configured model's
    // url/api so a custom base URL is honored and the API key is not leaked to
    // the public vendor host. nil when there is no economy alternative (including
    // any manual model without a designated economy model, or AI
    // unconfigured/unknown), leaving the caller on the configured chat model.
    static func economyModel() -> AIMetadata.Model? {
        // When the built-in Ollama vendor is the default, its own Budget picker wins.
        // This is checked BEFORE the designated economy model because a previously
        // designated economy model (kPreferenceKeyAIEconomyModelName) belongs to a
        // manual vendor configuration and survives the switch to Ollama (manualModels
        // returns configured models regardless of useRecommendedAIModel); consulting
        // it first would silently shadow the user's Budget pick. nil means "same as
        // regular" (empty Budget pref), handled by leaving the caller on the main
        // model.
        if isOllamaVendorDefault {
            return ollamaVendorEconomyModel()
        }
        // A user-designated economy model is a full manual model with its own
        // url/api/auth, so it is used verbatim.
        if let designated = userDesignatedEconomyModel() {
            return designated
        }
        guard let configured = model() else {
            return nil
        }
        return AIMetadata.economyModel(for: configured)
    }

    // The manual model the user marked as the economy model, if any, resolved to
    // a full model. nil if unset or no longer present among the manual models.
    private static func userDesignatedEconomyModel() -> AIMetadata.Model? {
        guard let name = iTermPreferences.string(forKey: kPreferenceKeyAIEconomyModelName),
              !name.isEmpty else {
            return nil
        }
        return manualModels().first { $0.name == name }
    }

    private static func manualConfiguredModels() -> [AIMetadata.Model] {
        guard let raw = iTermPreferences.object(forKey: kPreferenceKeyAIManualModelConfigurations) as? [[String: Any]] else {
            return []
        }
        let models = raw.flatMap { configuration -> [AIMetadata.Model] in
            // A dynamic Ollama entry expands into one model per installed tag,
            // discovered from the server (with capabilities), instead of a single
            // hand-configured model.
            if bool(configuration, key: ManualModelKey.dynamicModels) {
                // Every dynamic entry is expanded, including one pointed at the
                // built-in default endpoint. That does duplicate the built-in Ollama
                // vendor's models, but a model the user explicitly added has to show
                // up where they added it: silently discarding the entry left them
                // with a row in Manage AI Models that appeared nowhere else and no
                // way to find out why. disambiguateDynamicCollisions below qualifies
                // each manual copy with its server and leaves the built-in copy the
                // clean tag, so the duplicate is visibly distinct and neither can
                // shadow the other.
                return dynamicOllamaModels(configuration: configuration)
            }
            return manualModel(configuration: configuration).map { [$0] } ?? []
        }
        // Also disambiguate against the built-in default-endpoint models: those are
        // a SEPARATE list (ChatViewController.builtInModels) merged with these, so a
        // manual dynamic tag that collides with a built-in local tag would otherwise
        // stay bare and, under "manual wins" resolution, shadow the local model,
        // silently routing a local-meant message to the remote server.
        return disambiguateDynamicCollisions(models, builtInNames: builtInOllamaModelNames())
    }

    // The display names of the built-in default-endpoint Ollama models. Read from
    // the discovery cache (synchronous; kicks off a refresh if stale).
    private static func builtInOllamaModelNames() -> Set<String> {
        return Set(discoveredOllamaModels().map { $0.name })
    }

    // Two dynamic Ollama servers can expose the same tag (e.g. both have
    // "llama3.3"), producing models with identical `name` but different url/headers
    // that every name-based resolver would collapse to the first. Qualify the
    // DISPLAY name of each colliding dynamic model with its server so identities
    // are unique (pins/picker resolve to the right transport); effectiveModelName
    // still carries the raw tag for the wire. A dynamic model that doesn't collide
    // keeps its clean tag name. `builtInNames` seeds the collision count with the
    // built-in default-endpoint tags (a separate list these get merged with), so a
    // manual tag clashing only with a built-in one is qualified too; the built-in
    // model keeps its clean name (the local Ollama vendor is the unqualified one).
    private static func disambiguateDynamicCollisions(_ models: [AIMetadata.Model],
                                                      builtInNames: Set<String> = []) -> [AIMetadata.Model] {
        var nameCounts: [String: Int] = [:]
        for name in builtInNames {
            nameCounts[name, default: 0] += 1
        }
        for model in models {
            nameCounts[model.name, default: 0] += 1
        }
        // Pass 1: qualify each colliding dynamic model with its server label.
        let qualified = models.map { model -> AIMetadata.Model in
            // Only dynamic models carry wireModelName; only qualify on a real clash.
            guard model.wireModelName != nil, (nameCounts[model.name] ?? 0) > 1 else {
                return model
            }
            var m = model
            m.name = "\(model.effectiveModelName) (\(OllamaModelDiscovery.serverLabel(forEndpoint: model.url)))"
            return m
        }
        // Pass 2: the server label keeps only scheme://host:port, so two entries on
        // the SAME host:port by different paths (e.g. a server's /api/chat and /v1
        // URLs) still collapse to the same qualified name, and first-match resolution
        // would route a pin to the wrong endpoint. Re-qualify any still-duplicated
        // name with the full endpoint URL, and add an occurrence index if even the
        // URL repeats (same URL, different auth headers), so every identity is unique.
        var qualifiedCounts: [String: Int] = [:]
        for model in qualified {
            qualifiedCounts[model.name, default: 0] += 1
        }
        var urlOccurrences: [String: Int] = [:]
        return qualified.map { model in
            guard model.wireModelName != nil, (qualifiedCounts[model.name] ?? 0) > 1 else {
                return model
            }
            let occurrence = urlOccurrences[model.url, default: 0]
            urlOccurrences[model.url] = occurrence + 1
            var m = model
            m.name = occurrence == 0
                ? "\(model.effectiveModelName) (\(model.url))"
                : "\(model.effectiveModelName) (\(model.url) #\(occurrence + 1))"
            return m
        }
    }

    // Expand a dynamic Ollama provider entry into the models the cache discovered
    // for its endpoint. Empty until the first /api/tags fetch lands; the cache
    // posts OllamaModelCache.didChangeNotification when it does, so the pickers
    // rebuild. Each model inherits the entry's custom auth headers.
    // The built-in "Ollama" vendor discovers its models from this local endpoint.
    // A non-local server is configured as a manual dynamic entry instead.
    @objc static let defaultOllamaEndpoint = "http://localhost:11434/api/chat"

    // The models discovered at the default Ollama endpoint. Triggers a background
    // /api/tags fetch on first read; empty until it lands or if the server is down
    // (persistence restores the last-known set synchronously at launch).
    static func discoveredOllamaModels() -> [AIMetadata.Model] {
        return OllamaModelCache.shared.models(forEndpoint: defaultOllamaEndpoint)
    }

    // The discovered tag names at the default endpoint, sorted for a stable picker
    // order. ObjC-exposed so the preferences UI can populate the Regular/Budget
    // model popups.
    @objc static func discoveredOllamaModelNames() -> [String] {
        return discoveredOllamaModels().map { $0.name }.sorted()
    }

    // Whether the built-in Ollama vendor is the current default for new chats
    // (recommended-model mode with the Llama vendor). The Regular/Budget popups
    // apply only in this case.
    @objc static var isOllamaVendorDefault: Bool {
        return iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel) &&
            iTermAIVendor(rawValue: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor)) == .llama
    }

    // The user's chosen budget/economy model for the Ollama vendor, if set and
    // still installed. nil means "same as regular" (an empty pref) or the chosen
    // tag is gone; callers treat nil as "use the main model". See ScreenWatchPoller.
    static func ollamaVendorEconomyModel() -> AIMetadata.Model? {
        guard let chosen = iTermPreferences.string(forKey: kPreferenceKeyAIOllamaEconomyModel),
              !chosen.isEmpty else {
            return nil
        }
        return discoveredOllamaModels().first { $0.name == chosen }
    }

    // A stand-in shown while discovery is pending (or if the local server is down),
    // so the built-in Ollama vendor keeps its OWN vendor instead of the resolution
    // falling through to a cloud vendor (which would silently route a message meant
    // for local Ollama to, say, OpenAI). Replaced by a real model once /api/tags
    // lands (the change notification rebuilds the pickers). A chat pinned to it
    // resolves to the Ollama vendor's recommended model once one is discovered (see
    // model(named:)); until then a turn fails with unavailableLocalModelError and is
    // sent nowhere.
    @objc static let pendingOllamaModelName = "Ollama (discovering models…)"
    static func pendingOllamaModel() -> AIMetadata.Model {
        return AIMetadata.Model(name: pendingOllamaModelName,
                                contextWindowTokens: OllamaModelDiscovery.defaultContextWindow,
                                maxResponseTokens: OllamaModelDiscovery.defaultContextWindow,
                                url: defaultOllamaEndpoint, api: .llama,
                                features: [.streaming], vectorStoreConfig: .disabled,
                                vendor: .llama)
    }

    // The configured dynamic entries as (url, headers), plus the built-in
    // default endpoint. The discovery cache identifies a bucket by BOTH, since
    // an endpoint reached with an auth header is a different view of the server
    // than the same endpoint without one, so pruning its persisted snapshot by
    // bare URL would either drop a header-bearing entry or keep buckets for
    // header sets no longer configured.
    static func dynamicOllamaConfigurations() -> [(url: String, headers: [[String: String]])] {
        var result: [(url: String, headers: [[String: String]])] = [(defaultOllamaEndpoint, [])]
        guard let raw = iTermPreferences.object(forKey: kPreferenceKeyAIManualModelConfigurations) as? [[String: Any]] else {
            return result
        }
        for configuration in raw where bool(configuration, key: ManualModelKey.dynamicModels) {
            guard let url = configuration[ManualModelKey.url] as? String, !url.isEmpty else {
                continue
            }
            result.append((url, (configuration[ManualModelKey.customHeaders] as? [[String: String]]) ?? []))
        }
        return result
    }

    // The endpoint URLs whose discovered models are currently in use: every
    // configured dynamic entry, plus the built-in default endpoint. The default is
    // ALWAYS included because ChatViewController.builtInModels always surfaces its
    // discovered models (a chat can pin the built-in Ollama vendor even when the
    // global default is a different vendor), so a discovery update for it is always
    // relevant. Used to scope the model-cache change notification (localhost is a
    // single fixed endpoint, so always including it is bounded). Derived from
    // dynamicOllamaConfigurations so the two cannot drift on what counts as a
    // configured entry.
    @objc static func dynamicOllamaEndpoints() -> Set<String> {
        return Set(dynamicOllamaConfigurations().map { $0.url })
    }

    private static func dynamicOllamaModels(configuration: [String: Any]) -> [AIMetadata.Model] {
        guard let url = configuration[ManualModelKey.url] as? String,
              !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        let headers = (configuration[ManualModelKey.customHeaders] as? [[String: String]]) ?? []
        // Pass the headers so the discovery probe authenticates the same way the
        // chat requests do (a header-auth server would otherwise 401 /api/tags).
        let discovered = OllamaModelCache.shared.models(forEndpoint: url, headers: headers).map { model -> AIMetadata.Model in
            var m = model
            m.customHeaders = headers
            // Mark as dynamic and preserve the raw tag: if this tag collides with
            // another server's, disambiguateDynamicCollisions qualifies `name` but
            // effectiveModelName (this) still goes on the wire.
            m.wireModelName = model.name
            return m
        }
        // If the entry names a single discovered model (the user picked one in the
        // editor popup), expose just that one; empty/absent means whole-server (every
        // discovered tag). Kept backward compatible: pre-existing dynamic entries
        // have no selection and still expand to all.
        let selected = (configuration[ManualModelKey.dynamicSelectedModel] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !selected.isEmpty else {
            return discovered
        }
        if let match = discovered.first(where: { $0.name == selected }) {
            return [match]
        }
        // Chosen but not yet in the cache (discovery pending or the tag was removed
        // from the server): construct a stand-in so the pinned selection still
        // resolves synchronously and stays on the Ollama vendor. Include vision and
        // function-calling optimistically: gating them off (streaming-only) would
        // silently DROP an attached image or a tool definition during this transient
        // window (supportsInlineImageBlock keys on .vision), answering as if the user
        // never attached it. If the model genuinely lacks them the request surfaces a
        // visible error, which is better than silent data loss; discovery repopulates
        // the real capabilities shortly.
        var fallback = AIMetadata.Model(name: selected,
                                        contextWindowTokens: OllamaModelDiscovery.defaultContextWindow,
                                        maxResponseTokens: OllamaModelDiscovery.defaultContextWindow,
                                        url: url, api: .llama,
                                        features: [.streaming, .vision, .functionCalling],
                                        vectorStoreConfig: .disabled, vendor: .llama)
        fallback.customHeaders = headers
        fallback.wireModelName = selected
        return [fallback]
    }

    private static func legacyManualModel() -> AIMetadata.Model? {
        var features = Set<AIMetadata.Model.Feature>()
        if iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureFunctionCalling) {
            features.insert(.functionCalling)
        }
        if iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedWebSearch) {
            features.insert(.hostedWebSearch)
        }
        if iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedFileSearch) {
            features.insert(.hostedFileSearch)
        }
        if iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureStreamingResponses) {
            features.insert(.streaming)
        }
        if iTermPreferences.bool(forKey: kPreferenceKeyAIFeatureHostedCodeInterpreter) {
            features.insert(.hostedCodeInterpreter)
        }
        let url = iTermPreferences.string(forKey: kPreferenceKeyAITermURL)
        guard let url, !url.isEmpty else {
            return nil
        }
        let name = iTermPreferences.string(forKey: kPreferenceKeyAIModel) ?? "gpt-4o-mini"
        let api = iTermAIAPI(rawValue: iTermPreferences.unsignedInteger(
            forKey: kPreferenceKeyAITermAPI)) ?? .chatCompletions

        var model = AIMetadata.Model(
            name: name,
            contextWindowTokens: iTermPreferences.integer(
                forKey: kPreferenceKeyAITokenLimit),
            maxResponseTokens: iTermPreferences.integer(
                forKey: kPreferenceKeyAIResponseTokenLimit),
            url: url,
            api: api,
            features: features,
            vectorStoreConfig: .init(rawValue: iTermPreferences.integer(forKey: kPreferenceKeyAIVectorStore)) ?? .disabled,
            vendor: manualVendor(api: api, url: url, modelName: name))
        // Custom headers used to be a single global setting. Now they are
        // per-model. The legacy single manual model inherits that former global
        // pref as its headers so users who configured headers before per-model
        // support keep sending them. Issue 12975.
        if iTermPreferences.bool(forKey: kPreferenceKeyAICustomHeadersEnabled),
           let headers = iTermPreferences.object(forKey: kPreferenceKeyAICustomHeaders) as? [[String: String]] {
            model.customHeaders = headers
        }
        // Only an older build can have set up this model, back when Automatic
        // sent the inferred vendor's key to any host, so it keeps doing that.
        if let credential = grandfatheredCredential(api: api, url: url, modelName: name) {
            model.credential = credential
        }
        return model
    }

    // The explicit credential that keeps a model configured before Automatic
    // became host-bound sending the key it used to send, or nil when Automatic
    // still sends that key (or none was sent).
    static func grandfatheredCredential(api: iTermAIAPI, url: String, modelName: String) -> AIModelCredential? {
        let vendor = objcManualVendor(api: api, url: url, modelName: modelName)
        guard AITermController.apiKeyPolicy(url: url, api: api) == .vendorKey,
              AITermController.apiKeyPolicy(url: url,
                                            api: api,
                                            credential: .automatic,
                                            keyVendor: vendor) == .placeholder(.unrecognizedHost),
              AIModelCredential.selectableVendors.contains(vendor) else {
            return nil
        }
        return .vendorKey(vendor)
    }

    // A configuration's credential. Builds since Automatic became host-bound
    // always store one (Automatic as AIModelCredential.automatic.storedValue),
    // so an absent value means the configuration was saved by an older build,
    // where Automatic sent the inferred vendor's key to any non-local host. A
    // gateway set up that way (say, an OpenRouter key saved as the OpenAI key)
    // relied on that, so it keeps the key it sent. This is decided on every
    // read rather than by a one-time migration so that configurations synced
    // in from a custom prefs folder or another Mac's older build are covered.
    static func credential(configuration: [String: Any],
                           api: iTermAIAPI,
                           url: String,
                           modelName: String) -> AIModelCredential {
        guard let stored = configuration[ManualModelKey.credential] else {
            return grandfatheredCredential(api: api, url: url, modelName: modelName) ?? .automatic
        }
        return AIModelCredential(storedValue: stored)
    }

    // The Settings UI's view of `credential(configuration:api:url:modelName:)`,
    // so the editor shows (and then saves) the key an older configuration
    // actually sends.
    @objc(effectiveCredentialStoredValueForConfiguration:)
    static func effectiveCredentialStoredValue(configuration: [String: Any]) -> String? {
        guard let model = manualModel(configuration: configuration) else {
            return configuration[ManualModelKey.credential] as? String
        }
        return model.credential.storedValue
    }

    private static func manualModel(configuration: [String: Any]) -> AIMetadata.Model? {
        guard let name = configuration[ManualModelKey.name] as? String,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = configuration[ManualModelKey.url] as? String,
              !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let api = iTermAIAPI(rawValue: unsignedInteger(configuration,
                                                       key: ManualModelKey.api,
                                                       fallback: UInt(iTermAIAPI.chatCompletions.rawValue))) ?? .chatCompletions
        var features = Set<AIMetadata.Model.Feature>()
        if bool(configuration, key: ManualModelKey.functionCalling) {
            features.insert(.functionCalling)
        }
        if bool(configuration, key: ManualModelKey.hostedWebSearch) {
            features.insert(.hostedWebSearch)
        }
        if bool(configuration, key: ManualModelKey.hostedFileSearch) {
            features.insert(.hostedFileSearch)
        }
        if bool(configuration, key: ManualModelKey.streaming) {
            features.insert(.streaming)
        }
        if bool(configuration, key: ManualModelKey.hostedCodeInterpreter) {
            features.insert(.hostedCodeInterpreter)
        }
        if bool(configuration, key: ManualModelKey.vision) {
            features.insert(.vision)
        }
        var model = AIMetadata.Model(
            name: name,
            contextWindowTokens: integer(configuration,
                                         key: ManualModelKey.contextWindowTokens,
                                         fallback: 8_192),
            maxResponseTokens: integer(configuration,
                                       key: ManualModelKey.maxResponseTokens,
                                       fallback: 8_192),
            url: url,
            api: api,
            features: features,
            vectorStoreConfig: .init(rawValue: integer(configuration,
                                                       key: ManualModelKey.vectorStore,
                                                       fallback: AIMetadata.Model.VectorStoreConfig.disabled.rawValue)) ?? .disabled,
            vendor: manualVendor(api: api, url: url, modelName: name))
        // A manual model that shares a built-in's name is almost always that
        // built-in behind a custom endpoint (proxy/gateway). Inherit the
        // catalog fields the manual config cannot express so a preset clone
        // keeps the built-in's behavior instead of silently reverting to
        // defaults:
        //   - supportsTemperature: an explicitly stored value wins; else the
        //     twin's value (heals an Opus 4.7+ clone that predates the field, so
        //     it stops sending a temperature the API 400s on), else true.
        //   - configurableThinking: driven by its own checkbox; when the config
        //     omits it (older entries) fall back to the twin so an existing
        //     clone of a reasoning model keeps its thinking toggle.
        //   - reasoning effort / service tier options: these have no UI in the
        //     manual editor, so without this a clone of a reasoning model
        //     (gpt-5.x, o-series, DeepSeek v4) loses its effort/tier pickers.
        let catalogTwin = AIMetadata.instance.models.first { $0.name == name }
        model.supportsTemperature = bool(configuration,
                                         key: ManualModelKey.supportsTemperature,
                                         fallback: catalogTwin?.supportsTemperature ?? true)
        let thinkingFallback = catalogTwin?.features.contains(.configurableThinking) ?? false
        if bool(configuration, key: ManualModelKey.configurableThinking, fallback: thinkingFallback) {
            model.features.insert(.configurableThinking)
        }
        if let catalogTwin {
            model.reasoningEfforts = catalogTwin.reasoningEfforts
            model.serviceTiers = catalogTwin.serviceTiers
            model.thinkingOffEffort = catalogTwin.thinkingOffEffort
            model.thinkingOnEffort = catalogTwin.thinkingOnEffort
        }
        if let headers = configuration[ManualModelKey.customHeaders] as? [[String: String]] {
            model.customHeaders = headers
        }
        model.credential = credential(configuration: configuration, api: api, url: url, modelName: name)
        model.manualConfigurationID = configuration[ManualModelKey.identifier] as? String
        return model
    }

    private static func bool(_ dictionary: [String: Any], key: String) -> Bool {
        return bool(dictionary, key: key, fallback: false)
    }

    private static func bool(_ dictionary: [String: Any], key: String, fallback: Bool) -> Bool {
        if let value = dictionary[key] as? Bool {
            return value
        }
        if let value = dictionary[key] as? NSNumber {
            return value.boolValue
        }
        return fallback
    }

    private static func integer(_ dictionary: [String: Any], key: String, fallback: Int) -> Int {
        if let value = dictionary[key] as? Int {
            return value
        }
        if let value = dictionary[key] as? NSNumber {
            return value.intValue
        }
        return fallback
    }

    private static func unsignedInteger(_ dictionary: [String: Any], key: String, fallback: UInt) -> UInt {
        if let value = dictionary[key] as? UInt {
            return value
        }
        if let value = dictionary[key] as? NSNumber {
            return value.uintValue
        }
        return fallback
    }

    // Single source of truth for classifying a manually-configured model's
    // vendor. The Settings UI (Objective-C) calls this so its label always
    // matches how the model is actually routed at request time.
    @objc(vendorForManualModelWithAPI:url:modelName:)
    static func objcManualVendor(api: iTermAIAPI, url: String, modelName: String) -> iTermAIVendor {
        return manualVendor(api: api, url: url, modelName: modelName) ?? .openAI
    }

    // Best-effort vendor from a model name alone (used both by manual-model
    // classification and to keep a chat on its original provider when the
    // pinned model has been retired from AIMetadata).
    static func vendor(forModelName modelName: String) -> iTermAIVendor? {
        let lowercased = modelName.lowercased()
        if lowercased.contains("claude") {
            return .anthropic
        }
        if lowercased.contains("gemini") {
            return .gemini
        }
        if lowercased.contains("deepseek") {
            return .deepSeek
        }
        if lowercased.contains("llama") {
            return .llama
        }
        if lowercased.contains("grok") {
            return .xAI
        }
        return nil
    }

    private static func manualVendor(api: iTermAIAPI, url: String, modelName: String) -> iTermAIVendor? {
        switch api {
        case .anthropic:
            return .anthropic
        case .deepSeek:
            return .deepSeek
        case .gemini:
            return .gemini
        case .llama:
            return .llama
        case .appleIntelligence:
            return .apple
        case .chatCompletions, .completions, .responses, .earlyO1:
            break
        @unknown default:
            break
        }

        if let byName = vendor(forModelName: modelName) {
            return byName
        }

        let parsedURL = URL(string: url)
        if hostIsAnthropicAIAPI(url: parsedURL) {
            return .anthropic
        }
        if hostIsGoogleAIAPI(url: parsedURL) {
            return .gemini
        }
        if hostIsDeepSeekAIAPI(url: parsedURL) {
            return .deepSeek
        }
        if hostIsXAIAIAPI(url: parsedURL) {
            return .xAI
        }
        if hostIsOpenAIAPI(url: parsedURL) || hostIsAzureAIAPI(url: parsedURL) {
            return .openAI
        }
        return .openAI
    }
}
