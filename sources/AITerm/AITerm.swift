import Foundation

protocol AITermControllerDelegate: AnyObject {
    func aitermControllerWillSendRequest(_ sender: AITermController)
    func aitermController(_ sender: AITermController, offerChoice: String)
    // update will be nil upon completion
    func aitermController(_ sender: AITermController, didStreamUpdate update: String?)
    func aitermController(_ sender: AITermController, didStreamAttachment: LLM.Message.Attachment)
    func aitermController(_ sender: AITermController, didFailWithError: Error)
    func aitermControllerRequestRegistration(_ sender: AITermController,
                                             completion: @escaping (AITermController.Registration) -> ())
    func aitermController(_ sender: AITermController,
                          didCreateVectorStore id: String,
                          withName name: String)
    func aitermController(_ sender: AITermController,
                          didFailToCreateVectorStoreWithError: Error)

    func aitermController(_ sender: AITermController,
                          didUploadFileWithID id: String)
    func aitermController(_ sender: AITermController,
                          didFailToUploadFileWithError: Error)
    func aitermControllerDidAddFilesToVectorStore(_ sender: AITermController)
    func aitermControllerDidFailToAddFilesToVectorStore(_ sender: AITermController, error: Error)
    func aitermController(_ sender: AITermController,
                          willInvokeFunction function: LLM.AnyFunction)
    func aitermControllerDidCancelOutstandingRequest(_ sender: AITermController)
    /// Final accumulated reasoning text from a thinking-enabled response.
    ///
    /// Contract: fires AT MOST ONCE per assistant turn, carrying the full
    /// reasoning text for that turn (not a delta). Fires after the body has
    /// been parsed (non-streaming) or the stream has ended (streaming), and
    /// only when the assistant turn does NOT contain a function call —
    /// function-call paths preserve reasoning internally via
    /// doFunctionCall's `amended.append(message)`. Delegates should treat
    /// each call as authoritative for that turn (replace, not append). The
    /// method has a default empty implementation; delegates that don't care
    /// about reasoning don't have to implement it.
    func aitermController(_ sender: AITermController,
                          didReceiveReasoning reasoning: String)
}

extension AITermControllerDelegate {
    func aitermController(_ sender: AITermController,
                          didReceiveReasoning reasoning: String) {}
}

struct PendingCommandCanceled: Error {}

struct ChatGPTFunctionDeclaration: Codable {
    var name: String
    var description: String
    var parameters: JSONSchema
}

class AITermController {
    typealias Message = LLM.Message
    var representedObject: String?
    private(set) var functions = [LLM.AnyFunction]()
    var shouldThink: Bool?
    var reasoningEffort: ResponsesRequestBody.ReasoningOptions.Effort?
    var serviceTier: ResponsesRequestBody.ServiceTier?

    // Bounds the tool-call failure retry loop. A failing tool result is fed
    // back to the model so the turn can recover, but a tool that fails
    // deterministically (and a model that keeps re-invoking it) would otherwise
    // loop indefinitely, one API round-trip per failure. After this many
    // consecutive failures with no intervening success we surface the error
    // instead of re-requesting. Reset on any successful tool call or final
    // answer.
    private var consecutiveToolFailures = 0
    static let maxConsecutiveToolFailures = 6

    // Total assistant text surfaced to the delegate (via didStreamUpdate
    // deltas) during the current streaming response. Reset at the start of
    // each request round-trip. Used at stream finalization to stream only the
    // un-surfaced tail if the completion callback raced ahead of the last text
    // chunks (see the `final` branch of parseStreamingResponse).
    private var streamedText = ""

    var truncate: (([Message]) -> ([Message]))?

    struct Registration {
        var apiKey: String
        var vendor: iTermAIVendor?

        init?(apiKey: String?, vendor: iTermAIVendor? = nil) {
            guard let apiKey else {
                return nil
            }
            guard !apiKey.trimmingLeadingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            self.apiKey = apiKey
            self.vendor = vendor
        }

        func isValid(for vendor: iTermAIVendor) -> Bool {
            return self.vendor == nil || self.vendor == vendor
        }
    }

    enum Query: Equatable {
        case completion(String)
        case createVectorStore(name: String)
        case fileUpload(name: String, content: Data)
        case addFilesToVectorStore(fileIDs: [String], vectorStoreID: String)
    }

    enum State: Equatable, CustomDebugStringConvertible {
        var debugDescription: String {
            switch self {
            case .ground: return "ground"
            case .initialized(query: let query, stream: let stream): return "initialized(\(query), stream=\(stream)"
            case .initializedMessages(messages: let messages, stream: let stream): return "initializedMessages(\(messages.count) messages, stream=\(stream)"
            case .querySent(_, let sps): return "querySent \(String(describing: sps?.message))"
            case .creatingVectorStore: return "creatingVectorStore"
            case .uploadingFile: return "uploadingFile"
            case .addingFileToVectorStore: return "addingFileToVectorStore"
            }
        }
        case ground
        case initialized(query: Query, stream: Bool)
        case initializedMessages(messages: [Message], stream: Bool)
        // streamParserState is nil if streaming is unsupported, otherwise it will be nonnil but perhaps empty
        case querySent(messages: [Message], streamParserState: StreamParserState?)
        case creatingVectorStore
        case uploadingFile
        case addingFileToVectorStore
    }

    enum Event: CustomDebugStringConvertible {
        var debugDescription: String {
            switch self {
            case .begin: return "begin"
            case .error(reason: let reason): return "error(\(reason))"
            case .pluginError(let error): return "pluginError(\(error.reason))"
            case .webResponse: return "webResponse"
            case .word(let word): return "<stream \(word)>"
            case .cancel: return "Cancel"
            }
        }
        case begin
        case error(any Error)
        case pluginError(PluginError)
        case webResponse(WebResponse)
        case word(String)
        case cancel
    }

    private var state: State {
        didSet {
            DLog("\(oldValue) -> \(state)")
        }
    }

    // Stands in for the vendor key on endpoints that must never receive one.
    // Localization unneeded: it goes on the wire, not on screen.
    static let selfHostedPlaceholderAPIKey = "Placeholder for self-hosted"

    // Why a model authorizes with `selfHostedPlaceholderAPIKey` instead of the
    // vendor's stored key, or that it does not. Every caller derives its answer
    // from this one function: the request path only cares whether a placeholder
    // is used, while the Settings hints have to say which reason applies, and
    // the two must never disagree about the same URL.
    //
    // - .onDevice: Apple Intelligence runs on-device and never builds a request.
    // - .localEndpoint: a stored key (e.g. OpenAI) must not be sent as a Bearer
    //   token to a localhost/private-IP server the user pointed a manual model
    //   at, or it leaks off the intended vendor (issue 12477).
    //   Such an endpoint carries its own auth via the model's custom headers
    //   instead, which the user opts into explicitly.
    // - .noKeySelected: the user chose to send no key (AIModelCredential.none).
    // - .unrecognizedHost: Automatic sends a vendor's stored key only to that
    //   vendor's own host (LLMMetadata.endpoint(_:isOwnHostOf:)). A gateway
    //   such as OpenRouter speaking OpenAI's protocol must not receive the
    //   user's OpenAI key; the user chooses which key to send it instead.
    //
    // .modelKey is a key stored for one manual model (AIModelCredential.modelKey).
    enum APIKeyPolicy: Equatable {
        case vendorKey
        case modelKey
        case placeholder(Reason)

        enum Reason: Equatable {
            case onDevice
            case localEndpoint
            case noKeySelected
            case unrecognizedHost
        }
    }

    // Shared with the Test Connection probe (issue 13021): when the probe
    // resolved the key on its own it sent the real vendor key, so an
    // authenticated local server reported success while real requests 401'd.
    static func apiKeyPolicy(url: String, api: iTermAIAPI) -> APIKeyPolicy {
        if api == .appleIntelligence {
            return .placeholder(.onDevice)
        }
        guard let host = URL(string: url)?.host,
              PrivateIPChecker.isLocalOrPrivate(host) else {
            return .vendorKey
        }
        return .placeholder(.localEndpoint)
    }

    // An explicit credential overrides the inference above. Choosing a vendor's
    // key sends it even to a local endpoint, because the user asked for that.
    // `keyVendor` is the vendor whose stored key Automatic would send
    // (AIMetadata.Model.keyVendor, or the fallback vendor when there is no
    // model); Automatic sends it only to that vendor's own host. Which vendor's
    // protocol the request speaks is decided elsewhere and is unaffected.
    static func apiKeyPolicy(url: String,
                             api: iTermAIAPI,
                             credential: AIModelCredential,
                             keyVendor: iTermAIVendor) -> APIKeyPolicy {
        if api == .appleIntelligence {
            return .placeholder(.onDevice)
        }
        switch credential {
        case .automatic:
            let inferred = apiKeyPolicy(url: url, api: api)
            guard inferred == .vendorKey else {
                return inferred
            }
            // Ollama's key is a self-hosted server's own token with no public
            // host to bind it to, so it still goes to a remote Ollama server.
            // But a model merely named like Llama on another protocol (say,
            // “meta-llama/…” at OpenRouter) is at a gateway, not Ollama.
            let onOwnHost = (keyVendor == .llama && api != .llama)
                ? false
                : LLMMetadata.endpoint(url, isOwnHostOf: keyVendor)
            return onOwnHost == false ? .placeholder(.unrecognizedHost) : .vendorKey
        case .vendorKey:
            return .vendorKey
        case .modelKey:
            return .modelKey
        case .none:
            return .placeholder(.noKeySelected)
        }
    }

    static func usesPlaceholderAPIKey(url: String, api: iTermAIAPI) -> Bool {
        if case .placeholder = apiKeyPolicy(url: url, api: api) {
            return true
        }
        return false
    }

    static func usesPlaceholderAPIKey(url: String,
                                      api: iTermAIAPI,
                                      credential: AIModelCredential,
                                      keyVendor: iTermAIVendor) -> Bool {
        if case .placeholder = apiKeyPolicy(url: url, api: api, credential: credential, keyVendor: keyVendor) {
            return true
        }
        return false
    }

    // The registration `model` authorizes with, or nil when the key it needs is
    // missing. The single rule shared by the controller and by the checks that
    // run before one exists (AITermControllerRegistrationHelper.registration),
    // so they cannot disagree about whether a model can authorize (issue 13105).
    //
    // `vendorRegistration` returns the stored registration for a vendor, if any.
    // `modelKey` returns the key stored for a manual model's configuration ID.
    // A nil model (no AI configured) falls back to `fallbackVendor`'s key.
    static func resolvedRegistration(
        model: AIMetadata.Model?,
        fallbackVendor: iTermAIVendor,
        vendorRegistration: (iTermAIVendor) -> Registration?,
        modelKey: (String) -> String? = { AITermControllerObjC.modelAPIKey(forConfigurationID: $0) }) -> Registration? {
        let keyVendor = model?.keyVendor ?? fallbackVendor
        let stored = vendorRegistration(keyVendor)
        // The App Review key contacts no service at all, so it has to win over
        // every other rule: requestCompletion short-circuits on it and answers
        // locally. Substituting the self-hosted placeholder first would send a
        // real request to whatever endpoint is configured, breaking the promise
        // in reviewPlaceholderResponse that no data leaves the Mac.
        if let stored, stored.apiKey == reviewPlaceholderAPIKey {
            return stored
        }
        guard let model else {
            return stored
        }
        switch apiKeyPolicy(url: model.url, api: model.api, credential: model.credential, keyVendor: keyVendor) {
        case .placeholder:
            return Registration(apiKey: selfHostedPlaceholderAPIKey)
        case .modelKey:
            return Registration(apiKey: model.manualConfigurationID.flatMap(modelKey))
        case .vendorKey:
            return stored
        }
    }

    // Shown when a model set to use its own key has none stored. The
    // registration sheet can't help: it stores a vendor's key.
    static var missingModelAPIKeyMessage: String {
        return String(localized: "AITerm.NoModelAPIKey", defaultValue: "This model is set to use its own API key, but none has been entered. Edit the model in Manage AI Models to enter one.", comment: "Error shown when a manual AI model is configured to use its own API key but none is stored; “Manage AI Models” is the name of a settings window")
    }

    private var _registration: Registration?
    var registration: Registration? {
        let vendorRegistration = { [_registration] (vendor: iTermAIVendor) -> Registration? in
            // The App Review key is honored whichever vendor it was issued for.
            guard let _registration,
                  _registration.apiKey == Self.reviewPlaceholderAPIKey || _registration.isValid(for: vendor) else {
                return nil
            }
            return _registration
        }
        return Self.resolvedRegistration(model: llmProvider?.model,
                                         fallbackVendor: LLMMetadata.effectiveVendor,
                                         vendorRegistration: vendorRegistration)
    }
    weak var delegate: AITermControllerDelegate?

    init(registration: Registration?) {
        iTermMigrationHelper.migrateAISettings()
        state = .ground
        _registration = registration
    }

    var supportsStreaming: Bool {
        return llmProvider?.supportsStreaming ?? false
    }

    var supportsPreviousResponseID: Bool {
        return llmProvider?.supportsPreviousResponseID ?? false
    }

    func request(query: String, stream: Bool = false) {
        streamedText = ""
        state = .initialized(query: .completion(query), stream: stream)
        handle(event: .begin)
    }

    func request(messages: [Message], stream: Bool) {
        streamedText = ""
        state = .initializedMessages(messages: messages, stream: stream)
        handle(event: .begin)
    }

    func request(createVectorStoreNamed name: String) {
        state = .initialized(query: .createVectorStore(name: name), stream: false)
        handle(event: .begin)
    }

    func request(addFiles fileIDs: [String], toVectorStore vectorStoreID: String) {
        state = .initialized(
            query: .addFilesToVectorStore(fileIDs: fileIDs,
                                          vectorStoreID: vectorStoreID),
            stream: false)
        handle(event: .begin)
    }

    func request(uploadFileNamed name: String, content: Data) {
        state = .initialized(query: .fileUpload(name: name, content: content), stream: false)
        handle(event: .begin)
    }

    func removeAllFunctions() {
        functions.removeAll()
    }

    func define<T: Codable>(function decl: ChatGPTFunctionDeclaration, arguments: T.Type, implementation: @escaping LLM.Function<T>.Impl) {
        if llmProvider?.model.features.contains(.functionCalling) != true {
            return
        }
        functions.append(LLM.Function(decl: decl, call: implementation, parameterType: arguments))
    }

    var hostedTools = HostedTools()
    var previousResponseID: String?

    // Volatile per-request context (the orchestration <workgroups> snapshot,
    // the session-bound terminal/screen block) appended after the cache
    // breakpoint by AnthropicRequestBuilder so it never invalidates the cached
    // history prefix. This is a PROVIDER, not a fixed string: it is evaluated
    // fresh for every request (including each tool-loop continuation within a
    // turn) so mid-turn session changes reach the model. A turn-start snapshot
    // frozen for the whole tool loop would go stale — e.g. start_code_review
    // reloads its target session, changing its session_guid, and a stale
    // snapshot would keep pointing the model at the dead guid (infinite retry
    // loop). Evaluated on the main thread at request-build time by ChatAgent's
    // @MainActor closure; nil for non-orchestration turns.
    var trailingVolatileTextProvider: (() -> String?)?

    // Blob-native replay decision for the current turn, set each turn by the chat
    // layer (exactly like trailingVolatileTextProvider, and for the same reason:
    // it is per-turn request-build wiring that lives on the controller, not on the
    // copied-forward AIConversation snapshot). Given the full conversation it
    // returns the REDUCED message list ([system] + the current round only) plus the
    // frozen-history bytes to splice, or nil to fall back to full reconstruction.
    // nil for non-chat callers. AIConversation.complete consults this (never in
    // Responses delta mode) and stamps frozenHistoryElements from the result.
    var blobReplayProvider: (([Message]) -> (messages: [Message], frozen: Data)?)?

    // Blob-native replay: the chat's verbatim frozen-history wire bytes (the
    // comma-joined inner element bytes of the stored blobs, no surrounding
    // brackets) that the per-vendor builder splices into its message array after
    // the system message(s). Set once per turn by the chat layer (AIConversation
    // from ChatAgent's decision) alongside sending the REDUCED message list
    // ([system] + the current round only); the same bytes are re-spliced on every
    // tool-loop sub-request of the turn, since the frozen prefix does not change
    // mid-turn (only the current round's tail grows). nil for the normal path,
    // where `messages` carries the whole conversation.
    var frozenHistoryElements: Data?

    // Blob-native replay escape hatch, set each turn by the chat layer ALONGSIDE
    // blobReplayProvider (same lifecycle). When the chat layer pre-reduces
    // conversation.messages to just the current round for the blob path (skipping
    // the wasted translate of the frozen prefix), it hands this reconstructor of
    // the FULL history so a bail (a protocol switch that needs re-freezing, or an
    // oversized round the codec must elide) never sends a history-less request.
    // nil when the turn was NOT pre-reduced (conversation.messages already holds
    // the whole conversation) or for non-chat callers.
    var fullHistoryProvider: (() -> [Message])?

    // Blob-native pre-reduce: the previous_response_id from the frozen-away history's
    // last assistant turn. Pre-reducing drops the prior assistant messages from
    // conversation.messages, so complete() can no longer read the last one's
    // responseID; this carries it forward so a pre-reduced Responses conversation
    // still enters delta mode (send only the new turn + id) on the turn's first
    // request instead of falling back to a full blob replay. Consulted only when
    // conversation.messages has no assistant message yet. nil when not pre-reduced.
    var reducedHistoryPreviousResponseID: String?

    // The vendor's reported total input (prompt) tokens from the most recent
    // response of the current turn (kept as the last non-nil value across a stream,
    // since usage rides a single event). Read by the chat layer at turn end to derive
    // the new round's real token weight for truncation. nil when no vendor usage was
    // seen this turn. Reset to nil at turn start by AIConversation.complete so a turn
    // whose vendor reports no usage does not read a stale prior-turn value; each
    // request's parse updates it (last non-nil wins, and the turn's final request has
    // the fullest input footprint).
    var lastPromptTokens: Int?

    func define(functions: [LLM.AnyFunction]) {
        if llmProvider?.model.features.contains(.functionCalling) != true {
            return
        }
        self.functions.append(contentsOf: functions)
    }

    func cancel() {
        requestGeneration += 1
        cancellation?.cancel()
        cancellation = nil
        state = .ground
    }

    func cancelOutstandingOperation() {
        requestGeneration += 1
        handle(event: .cancel)
    }

    // Bumped on every cancel. A request captures it when it begins, and its
    // deferred send, streamed words, and final response are dropped once it has
    // changed. Cancelling does not always stop the transfer (or words already
    // queued for the main thread), and the controller is reused for the next
    // turn, so without this a cancelled request's late words and response would
    // be parsed as the NEXT request's reply. Main thread only.
    private var requestGeneration = 0

    // The user-visible error for a provider that answered with one, for every
    // path that makes such a request (chat and the vector-store/file-upload
    // helpers alike). Built in one place so they cannot differ: each appends
    // the parsed reason when there is one, and the withheld-key explanation
    // when the refusal is one that explains (see AIWithheldKeyAdvice).
    //
    // `requestURL` is the URL THIS request went to, which is not always the
    // model's: the vector-store and file-upload helpers post to OpenAI's own
    // endpoints regardless of where the model lives. Advice derived from the
    // model URL would then tell someone whose local model has an OpenAI vector
    // store to add a custom header, about a 401 from api.openai.com that a
    // header on the model could not affect.
    private func providerError(_ error: String,
                               data: Data,
                               provider: String,
                               requestURL: String?) -> AIError {
        var message = String(localized: "AITerm.ErrorFromProvider", defaultValue: "Error from \(provider): \(String(describing: error))", comment: "Error shown when the AI provider returns an error; first placeholder is the provider name, second is the error text")
        if let reason = LLMErrorParser.errorReason(data: data), !reason.isEmpty {
            message += " " + reason
        }
        guard let model = llmProvider?.model, let requestURL else {
            return AIError(message)
        }
        return AIError(AIWithheldKeyAdvice.amended(message: message,
                                                   statusText: error,
                                                   url: requestURL,
                                                   api: model.api,
                                                   credential: model.credential,
                                                   keyVendor: requiredRegistrationVendor,
                                                   customHeaders: model.customHeaders))
    }

    private var apiKeyPolicy: APIKeyPolicy {
        guard let model = llmProvider?.model else {
            return .vendorKey
        }
        return Self.apiKeyPolicy(url: model.url,
                                 api: model.api,
                                 credential: model.credential,
                                 keyVendor: requiredRegistrationVendor)
    }

    var requiredRegistrationVendor: iTermAIVendor {
        return llmProvider?.model.keyVendor ?? LLMMetadata.effectiveVendor
    }

    private func handle(event: Event) {
        DLog("handle(\(event)) in state \(state)")
        switch state {
        case .ground:
            DLog("Ignore \(event) in ground state.")
            break

        case .creatingVectorStore:
            switch event {
            case .cancel:
                // Stop, or deleting the message whose turn is preparing it.
                cancellation?.cancel()
                cancellation = nil
                state = .ground
                delegate?.aitermController(self, didFailToCreateVectorStoreWithError: PendingCommandCanceled())
            case .begin, .pluginError, .word:
                it_fatalError()
            case .webResponse:
                state = .ground
            case .error(let error):
                self.delegate?.aitermController(
                    self,
                    didFailToCreateVectorStoreWithError: error)
            }

        case .uploadingFile:
            switch event {
            case .cancel:
                // Stop, or deleting the message whose attachment is uploading.
                cancellation?.cancel()
                cancellation = nil
                state = .ground
                delegate?.aitermController(self, didFailToUploadFileWithError: PendingCommandCanceled())
            case .begin, .pluginError, .word:
                it_fatalError()
            case .webResponse:
                state = .ground
            case .error(let error):
                self.delegate?.aitermController(
                    self,
                    didFailToUploadFileWithError: error)
            }

        case .addingFileToVectorStore:
            switch event {
            case .cancel:
                cancellation?.cancel()
                cancellation = nil
                state = .ground
                delegate?.aitermControllerDidFailToAddFilesToVectorStore(self, error: PendingCommandCanceled())
            case .begin, .pluginError, .word:
                it_fatalError()
            case .webResponse:
                state = .ground
            case .error(let error):
                self.delegate?.aitermControllerDidFailToAddFilesToVectorStore(self, error: error)
            }

        case .initialized(query: let query, stream: let stream):
            switch event {
            case .begin:
                guard let registration else {
                    requestRegistration(continuation: state)
                    return
                }
                let generation = requestGeneration
                DispatchQueue.main.async { [self] in
                    guard requestGeneration == generation else {
                        DLog("Request was cancelled before it was sent")
                        return
                    }
                    switch query {
                    case .completion(let prompt):
                        requestCompletion(query: prompt,
                                    registration: registration,
                                    stream: stream ? { [weak self] word in
                            // Stream callbacks fire on iTermAIClient's
                            // background executionQueue. handle() drives the
                            // @MainActor chat stack (ChatService -> ChatBroker
                            // -> SQLite), which must run on main; hop there
                            // like the begin path above does.
                            DispatchQueue.main.async {
                                guard let self, self.requestGeneration == generation else {
                                    return
                                }
                                self.handle(event: .word(word))
                            }
                        } : nil)

                    case .createVectorStore(name: let name):
                        requestCreateVectorStore(name: name,
                                                 registration: registration)
                    case let .fileUpload(name: name, content: content):
                        requestFileUpload(name: name,
                                          content: content,
                                          registration: registration)
                    case let .addFilesToVectorStore(fileIDs: fileIDs, vectorStoreID: vectorStoreID):
                        requestAddFilesToVectorStore(fileIDs: fileIDs,
                                                     vectorStoreID: vectorStoreID,
                                                     registration: registration)
                    }
                }
                delegate?.aitermControllerWillSendRequest(self)
            case .error(let error):
                RLog("error: \(error)")
                state = .ground
                switch query {
                case .completion(_):
                    delegate?.aitermController(self, didFailWithError: error)
                case .createVectorStore:
                    delegate?.aitermController(self,
                                               didFailToCreateVectorStoreWithError: error)
                case .fileUpload:
                    delegate?.aitermController(self, didFailToUploadFileWithError: error)
                case .addFilesToVectorStore:
                    delegate?.aitermControllerDidFailToAddFilesToVectorStore(self,
                                                                             error: error)
                }
            case .pluginError(let error):
                RLog("plugin error: \(error.reason)")
                state = .ground
            case .webResponse:
                DLog("Unexpected event \(event) in \(state)")
                state = .ground
            case .cancel:
                DLog("Cancel")
                state = .ground
                // The deferred send is dropped (see requestGeneration), so fail
                // non-chat requests here or their callers wait forever. A chat
                // completion is ended by AIConversation's cancel fallback.
                switch query {
                case .completion:
                    break
                case .createVectorStore:
                    delegate?.aitermController(self, didFailToCreateVectorStoreWithError: PendingCommandCanceled())
                case .fileUpload:
                    delegate?.aitermController(self, didFailToUploadFileWithError: PendingCommandCanceled())
                case .addFilesToVectorStore:
                    delegate?.aitermControllerDidFailToAddFilesToVectorStore(self, error: PendingCommandCanceled())
                }
            case .word:
                DLog("Ignore unexpected word")
                break
            }

        case .initializedMessages(messages: let messages, stream: let stream):
            switch event {
            case .begin:
                guard let registration else {
                    requestRegistration(continuation: state)
                    return
                }
                let generation = requestGeneration
                DispatchQueue.main.async { [self] in
                    guard requestGeneration == generation else {
                        DLog("Request was cancelled before it was sent")
                        return
                    }
                    requestCompletion(messages: messages,
                                registration: registration,
                                stream: stream ? { [weak self] word in
                        // See note above: hop to main so the streaming path
                        // drives the @MainActor chat stack on the main thread.
                        DispatchQueue.main.async {
                            guard let self, self.requestGeneration == generation else {
                                return
                            }
                            self.handle(event: .word(word))
                        }
                    } : nil)
                }
                delegate?.aitermControllerWillSendRequest(self)
            case .pluginError(let error):
                RLog("plugin error: \(error.reason)")
                state = .ground
            case .error(let error):
                RLog("error: \(error)")
                state = .ground
                delegate?.aitermController(self, didFailWithError: error)
                state = .ground
            case .webResponse:
                DLog("Unexpected event \(event) in \(state)")
                state = .ground
            case .cancel:
                DLog("Cancel")
                state = .ground
            case .word:
                DLog("Ignore unexpected word")
                break
            }

        case .querySent(messages: let messages, streamParserState: let streamParserState):
            switch event {
            case .begin:
                it_fatalError()
            case .webResponse(let response):
                if let error = response.error, !error.isEmpty {
                    let provider = llmProvider?.displayName ?? String(localized: "AITerm.DefaultProviderName", defaultValue: "server", comment: "Fallback name for the AI provider when its name is unknown, used in “Error from …”")
                    handle(event: .error(providerError(error,
                                                       data: response.data.lossyData,
                                                       provider: provider,
                                                       requestURL: llmProvider?.model.url)))
                } else if let streamParserState {
                    _ = parseStreamingResponse(data: response.data.data(using: .utf8)!,
                                               final: true,
                                               parserState: streamParserState)
                } else {
                    parseNonStreamingResponse(data: response.data.data(using: .utf8)!)
                }
            case .pluginError(let error):
                handle(event: .error(error))
            case .cancel:
                // Stop the outstanding operation. For HTTP this aborts the
                // request; for the on-device Apple Intelligence task it sets
                // Task.isCancelled so the task returns instead of running to
                // completion and double-firing a delegate callback.
                DLog("Cancel")
                cancellation?.cancel()
                delegate?.aitermControllerDidCancelOutstandingRequest(self)
                state = .ground
            case .error(let error):
                RLog("error: \(error)")
                state = .ground
                if streamParserState != nil && !(error is PendingCommandCanceled) {
                    let details = error.localizedDescription
                        .components(separatedBy: "\n")
                        .map { "    " + $0 }
                        .joined(separator: "\n")
                    delegate?.aitermController(self, didStreamUpdate: String(localized: "AITerm.RequestFailed", defaultValue: "\n\n**Request failed**\n\n\(details)", comment: "Streamed message shown when an AI request fails; placeholder is the error details"))
                }
                delegate?.aitermController(self, didFailWithError: error)
            case .word(let word):
                DLog("stream \(word)")
                let updated = parseStreamingResponse(
                    data: word.data(using: .utf8)!,
                    final: false,
                    parserState: streamParserState ?? StreamParserState(message: LLM.Message(role: nil),
                                                                        buffer: Data()))
                if let updated {
                    state = .querySent(messages: messages, streamParserState: updated)
                }
            }
        }
    }

    private func requestRegistration(continuation: State) {
        // The registration sheet asks for a vendor's key, which is not where a
        // model's own key lives. Point the user at the model editor instead.
        if apiKeyPolicy == .modelKey {
            state = continuation
            handle(event: .error(AIError(Self.missingModelAPIKeyMessage)))
            return
        }
        state = .ground
        delegate?.aitermControllerRequestRegistration(self) { [weak self] registration in
            guard let self else {
                return
            }
            _registration = registration
            state = continuation
            // If the registration we just stored still doesn't satisfy the
            // getter (e.g. it was issued for the wrong vendor), retrying
            // .begin would request registration again and recurse forever.
            // Fail instead of overflowing the stack.
            guard self.registration != nil else {
                handle(event: .error(AIError(String(localized: "AITerm.NoRegistration", defaultValue: "Could not obtain a valid API key registration for this model’s provider.", comment: "Error shown when a valid API key registration cannot be obtained for the model's provider"))))
                return
            }
            handle(event: .begin)
        }
    }


    private func requestCompletion(query: String, registration: Registration, stream: ((String) -> ())?) {
        requestCompletion(messages: [Message(role: .user, content: query)],
                          registration: registration,
                          stream: stream)
    }

    private let client = iTermAIClient()
    private var cancellation: Cancellation?

    // When the configured AI API key is exactly this value, iTerm2 does not
    // contact any AI provider: it returns `reviewPlaceholderResponse` instead.
    // This lets App Store review exercise the AI chat (including through the iOS
    // companion app) with no real key and no cost. No genuine provider key is
    // ever this string.
    // Localization unneeded
    static let reviewPlaceholderAPIKey = "placeholder"
    static let reviewPlaceholderResponse =
        String(localized: "AITerm.ReviewPlaceholderResponseIn", defaultValue: "This is a demonstration response from the iTerm2 AI assistant. iTerm2 is configured with a placeholder key for App Review, so no external AI service is contacted and no data leaves your Mac. To get real answers, set your AI provider’s API key in “\(SettingsPathReference.aiGeneral.path)”.", comment: "Canned AI response shown during App Store review when a placeholder API key is configured. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")

    static var provider: LLMProvider? {
        if let model = LLMMetadata.model() {
            return LLMProvider(model: model)
        }
        return nil
    }

    static var allProvidersForCurrentVendor: [LLMProvider] {
        return LLMMetadata.alternateModels.map { LLMProvider(model: $0) }
    }

    private var llmProvider: LLMProvider? {
        providerOverride ?? Self.provider
    }

    var providerOverride: LLMProvider?

    private func requestCompletion(messages: [Message], registration: Registration, stream: ((String) -> ())?) {
        guard let llmProvider else {
            handle(event: .error(AIError(String(localized: "AITerm.NoModelConfigured", defaultValue: "No AI model configured in settings.", comment: "Error shown when no AI model is configured in settings"))))
            return
        }
        if llmProvider.model.api == .appleIntelligence {
            requestAppleIntelligenceCompletion(messages: messages)
            return
        }
        if registration.apiKey == Self.reviewPlaceholderAPIKey {
            respondWithReviewPlaceholder(messages: messages)
            return
        }
        var builder = LLMRequestBuilder(provider: llmProvider,
                                        apiKey: registration.apiKey,
                                        messages: messages,
                                        functions: functions,
                                        hostedTools: hostedTools,
                                        // Only reference server-side stored state when the provider
                                        // actually supports it. This is nil for non-Responses APIs and,
                                        // crucially, for Zero Data Retention orgs (supportsPreviousResponseID
                                        // returns false there), keeping the request a full stateless replay.
                                        previousResponseID: llmProvider.supportsPreviousResponseID ? previousResponseID : nil,
                                        shouldThink: llmProvider.model.features.contains(.configurableThinking) ? shouldThink : nil,
                                        reasoningEffort: llmProvider.model.supports(reasoningEffort: reasoningEffort) ? reasoningEffort : nil,
                                        serviceTier: llmProvider.model.supports(serviceTier: serviceTier) ? serviceTier : nil,
                                        trailingVolatileText: trailingVolatileTextProvider?())
        builder.frozenHistoryElements = frozenHistoryElements
        builder.stream = stream != nil
        guard llmProvider.urlIsValid else {
            handle(event: .error(AIError(String(localized: "AITerm.InvalidProviderURL", defaultValue: "Invalid URL for AI provider of \(iTermPreferences.string(forKey: kPreferenceKeyAITermURL) ?? "(nil)")", comment: "Error shown when the configured AI provider URL is invalid; placeholder is the configured URL"))))
            return
        }
        let request: WebRequest
        do {
            request = try builder.webRequest()
        } catch {
            handle(event: .error(error))
            return
        }
        let generation = requestGeneration
        cancellation = client.request(webRequest: request, stream: stream) { [weak self] result in
            guard let self, self.requestGeneration == generation else {
                DLog("Dropping the response to a cancelled request")
                return
            }
            switch result {
            case .success(let response):
                self.handle(event: .webResponse(response))
            case .failure(let error):
                self.handle(event: .pluginError(error))
            }
        }
        state = .querySent(messages: messages,
                           streamParserState: stream == nil ? nil : StreamParserState(message: LLM.Message(role: nil),
                                                                                      buffer: Data()))
    }

    private func requestCreateVectorStore(name: String,
                                          registration: Registration) {
        guard let llmProvider else {
            handle(event: .error(AIError(String(localized: "AITerm.NoModelConfigured", defaultValue: "No AI model configured in settings.", comment: "Error shown when no AI model is configured in settings"))))
            return
        }
        let builder = LLMVectorStoreCreator(name: name,
                                            provider: llmProvider,
                                            apiKey: registration.apiKey)
        let request: WebRequest
        do {
            request = try builder.webRequest()
        } catch {
            handle(event: .error(error))
            return
        }
        state = .creatingVectorStore
        let generation = requestGeneration
        cancellation = client.request(webRequest: request, stream: nil, completion: { [weak self] result in
            guard let self else { return }
            guard requestGeneration == generation else {
                DLog("Dropping the response to a cancelled request")
                return
            }
            do {
                switch result {
                case .success(let webResponse):
                    if let error = webResponse.error, !error.isEmpty {
                        handle(event: .error(providerError(error,
                                                           data: webResponse.data.lossyData,
                                                           provider: llmProvider.displayName,
                                                           requestURL: request.url)))
                        return
                    }
                    let id = try builder.idFromResponse(webResponse.data.lossyData)
                    handle(event: .webResponse(webResponse))
                    self.delegate?.aitermController(
                        self,
                        didCreateVectorStore: id,
                        withName: name)
                case .failure(let error):
                    handle(event: .error(error))
                }
            } catch {
                handle(event: .error(error))
            }
        })
    }

    private func requestAddFilesToVectorStore(fileIDs: [String],
                                             vectorStoreID: String,
                                             registration: Registration) {
        guard let llmProvider else {
            handle(event: .error(AIError(String(localized: "AITerm.NoModelConfigured", defaultValue: "No AI model configured in settings.", comment: "Error shown when no AI model is configured in settings"))))
            return
        }
        guard let builder = LLMVectorStoreAdder(provider: llmProvider,
                                                apiKey: registration.apiKey,
                                                fileIDs: fileIDs,
                                                vectorStoreID: vectorStoreID) else {
            handle(event: .error(AIError(String(localized: "AITerm.VectorStoresUnsupported", defaultValue: "Vector stores are not supported with this LLM vendor", comment: "Error shown when the selected AI vendor does not support vector stores"))))
            return
        }
        let request: WebRequest
        do {
            request = try builder.webRequest()
        } catch {
            handle(event: .error(error))
            return
        }
        state = .addingFileToVectorStore
        let generation = requestGeneration
        cancellation = client.request(webRequest: request, stream: nil, completion: { [weak self] result in
            guard let self else { return }
            guard requestGeneration == generation else {
                DLog("Dropping the response to a cancelled request")
                return
            }
            do {
                switch result {
                case .success(let webResponse):
                    if let error = webResponse.error, !error.isEmpty {
                        handle(event: .error(providerError(error,
                                                           data: webResponse.data.lossyData,
                                                           provider: llmProvider.displayName,
                                                           requestURL: request.url)))
                        return
                    }

                    let status = try builder.statusFromResponse(webResponse.data.lossyData)
                    switch status {
                    case .completed:
                        state = .ground
                        delegate?.aitermControllerDidAddFilesToVectorStore(self)
                    case .inProgress:
                        state = .ground
                        scheduleVectorStorePoll(vectorStoreID: vectorStoreID,
                                                batchID: try builder.batchIDFromResponse(webResponse.data.lossyData),
                                                registration: registration)
                    case .cancelled, .failed:
                        handle(event: .error(AIError(String(localized: "AITerm.AddFileFailed", defaultValue: "Adding file to vector store failed", comment: "Error shown when adding a file to a vector store fails"))))
                    }
                case .failure(let error):
                    handle(event: .error(error))
                }
            } catch {
                handle(event: .error(error))
            }
        })
    }

    private func scheduleVectorStorePoll(vectorStoreID: String, batchID: String, registration: Registration) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: { [weak self] in
            self?.checkVectorStoreReadiness(vectorStoreID: vectorStoreID,
                                            batchID: batchID,
                                            registration: registration)
        })
    }

    private func checkVectorStoreReadiness(vectorStoreID: String,
                                           batchID: String,
                                           registration: Registration) {
        guard let llmProvider else {
            handle(event: .error(AIError(String(localized: "AITerm.NoModelConfigured", defaultValue: "No AI model configured in settings.", comment: "Error shown when no AI model is configured in settings"))))
            return
        }
        guard let builder = LLMVectorStoreBatchStatusChecker(provider: llmProvider,
                                                             apiKey: registration.apiKey,
                                                             batchID: batchID,
                                                             vectorStoreID: vectorStoreID) else {
            handle(event: .error(AIError(String(localized: "AITerm.VectorStoresUnsupported", defaultValue: "Vector stores are not supported with this LLM vendor", comment: "Error shown when the selected AI vendor does not support vector stores"))))
            return
        }
        let request: WebRequest
        do {
            request = try builder.webRequest()
        } catch {
            handle(event: .error(error))
            return
        }
        _ = client.request(webRequest: request, stream: nil) { [weak self] result in
            guard let self else { return }
            do {
                switch result {
                case .success(let webResponse):
                    if let error = webResponse.error, !error.isEmpty {
                        handle(event: .error(providerError(error,
                                                           data: webResponse.data.lossyData,
                                                           provider: llmProvider.displayName,
                                                           requestURL: request.url)))
                        return
                    }

                    let status = try builder.statusFromResponse(webResponse.data.lossyData)
                    switch status {
                    case .cancelled, .failed:
                        state = .ground
                        handle(event: .error(AIError(String(localized: "AITerm.IngestError", defaultValue: "An error occurred while ingesting files to vector storage", comment: "Error shown when ingesting files into vector storage fails"))))
                        delegate?.aitermControllerDidFailToAddFilesToVectorStore(self, error: AIError(String(localized: "AITerm.FileNotWellFormed", defaultValue: "The file may not be well formed.", comment: "Explanation shown when a file fails to be ingested into vector storage")))
                    case .completed:
                        delegate?.aitermControllerDidAddFilesToVectorStore(self)
                        state = .ground
                    case .inProgress:
                        scheduleVectorStorePoll(vectorStoreID: vectorStoreID, batchID: batchID, registration: registration)
                    }
                case .failure(let error):
                    state = .ground
                    handle(event: .error(error))
                    delegate?.aitermControllerDidFailToAddFilesToVectorStore(self, error: error)
                }
            } catch {
                state = .ground
                handle(event: .error(error))
                delegate?.aitermControllerDidFailToAddFilesToVectorStore(self, error: error)
            }
        }
    }

    private func requestFileUpload(name: String,
                                   content: Data,
                                   registration: Registration) {
        guard let llmProvider else {
            handle(event: .error(AIError(String(localized: "AITerm.NoModelConfigured", defaultValue: "No AI model configured in settings.", comment: "Error shown when no AI model is configured in settings"))))
            return
        }
        guard let builder = LLMFileUploader(provider: llmProvider,
                                            apiKey: registration.apiKey,
                                            fileName: name,
                                            content: content) else {
            handle(event: .error(AIError(String(localized: "AITerm.FileUploadUnsupported", defaultValue: "File upload not supported with this LLM vendor", comment: "Error shown when the selected AI vendor does not support file upload"))))
            return
        }
        let request: WebRequest
        do {
            request = try builder.webRequest()
        } catch {
            handle(event: .error(error))
            return
        }
        state = .uploadingFile
        let generation = requestGeneration
        cancellation = client.request(webRequest: request, stream: nil, completion: { [weak self] result in
            guard let self else { return }
            guard requestGeneration == generation else {
                DLog("Dropping the response to a cancelled request")
                return
            }
            do {
                switch result {
                case .success(let webResponse):
                    if let error = webResponse.error, !error.isEmpty {
                        handle(event: .error(providerError(error,
                                                           data: webResponse.data.lossyData,
                                                           provider: llmProvider.displayName,
                                                           requestURL: request.url)))
                        return
                    }

                    let id = try builder.idFromResponse(webResponse.data.lossyData)
                    handle(event: .webResponse(webResponse))
                    delegate?.aitermController(self, didUploadFileWithID: id)
                case .failure(let error):
                    handle(event: .error(error))
                    state = .ground
                }
            } catch {
                handle(event: .error(error))
                state = .ground
            }
        })
    }

    struct StreamParserState: Equatable {
        var message: LLM.Message
        var buffer: Data
    }

    private func parseStreamingResponse(data: Data, final: Bool, parserState: StreamParserState) -> StreamParserState? {
        guard let llmProvider else {
            handle(event: .error(AIError(String(localized: "AITerm.NoModelConfigured", defaultValue: "No AI model configured in settings.", comment: "Error shown when no AI model is configured in settings"))))
            return nil
        }
        var accumulatingMessage = parserState.message
        if final {
            // The incremental `.word` channel can race the completion
            // callback: the AI plugin may deliver the final WebResponse
            // before the last stream chunks have been consumed, leaving
            // `accumulatingMessage` missing trailing events. The most
            // damaging case is a tool_use block whose `input_json_delta`
            // argument fragments arrive only in that tail — the call would
            // then dispatch with empty `{}` arguments and the tool rejects it
            // as malformed. `data` here is the COMPLETE response body, so
            // reparse it and prefer whichever message carries the more
            // complete tool call before dispatching.
            let authoritative = finalMessageByReparsingCompleteBody(data)
            let incrementalCall = accumulatingMessage.function_call
            let authoritativeCall = authoritative?.function_call
            let preferAuthoritativeCall: Bool
            if let authoritativeCall {
                if let incrementalCall {
                    // Same call; the incremental args may be truncated by the
                    // race, so take the body's copy when it is longer.
                    preferAuthoritativeCall =
                        (authoritativeCall.arguments?.count ?? 0) > (incrementalCall.arguments?.count ?? 0)
                } else {
                    // The completion beat the tool_use block entirely: the
                    // incremental accumulator has no call at all and would
                    // otherwise finalize as a (truncated) text turn, ending
                    // the conversation. The body has the real call.
                    preferAuthoritativeCall = true
                }
            } else {
                preferAuthoritativeCall = false
            }

            if preferAuthoritativeCall, let authoritative, let functionCall = authoritative.function_call {
                doFunctionCall(authoritative, call: functionCall)
            } else if let functionCall = incrementalCall {
                doFunctionCall(accumulatingMessage, call: functionCall)
            } else {
                // For streaming non-tool-call replies, the accumulator has
                // gathered the full reasoning scalar across deltas. Surface
                // it BEFORE the end-of-stream signal so AIConversation can
                // attach it to the persisted assistant Message. Tool-call
                // paths preserve reasoning via doFunctionCall (its
                // `amended.append(message)` keeps reasoningContent intact)
                // so they don't need this hook. Prefer the authoritative
                // reasoning from the full body in case the tail was raced.
                if let reasoning = authoritative?.reasoningContent ?? accumulatingMessage.reasoningContent,
                   !reasoning.isEmpty {
                    delegate?.aitermController(self, didReceiveReasoning: reasoning)
                }
                // If the completion raced ahead of the streamed text deltas,
                // the UI bubble is missing the tail (in the worst case it is
                // empty). Surface whatever text was not yet streamed live.
                //
                // KNOWN BUG: dropFirst(streamedText.count) assumes streamedText
                // is a character-count PREFIX of fullText. That holds for the
                // common race, but when the incremental stream and the reparsed
                // body diverge (ordering, whitespace, or across multiple text
                // content-blocks) this splices an overlapping fragment onto the
                // end of the bubble, garbling/duplicating the finalized message.
                // AIStreamingTailSpliceTests pins both behaviors. A fix to
                // reconcile against the authoritative body (rather than blindly
                // appending a count-based tail) is being handled separately.
                if let fullText = authoritative?.body.maybeContent, fullText.count > streamedText.count {
                    let tail = String(fullText.dropFirst(streamedText.count))
                    if !tail.isEmpty {
                        streamedText += tail
                        delegate?.aitermController(self, didStreamUpdate: tail)
                    }
                }
                consecutiveToolFailures = 0
                delegate?.aitermController(self, didStreamUpdate: nil)
            }
            state = .ground
            return nil
        }
        DLog("------- parse new stream response of length \(data.count) -------------")
        let string = String(data: parserState.buffer + data, encoding: .utf8) ?? ""
        guard let parser = llmProvider.streamingResponseParser(stream: true) else {
            handle(event: .error(AIError(String(localized: "AITerm.StreamingUnsupportedIn", defaultValue: "Streaming is not supported by this language model in iTerm2. You can turn off streaming in “\(SettingsPathReference.manageAIModels.path)”.", comment: "Error shown when the selected AI model does not support streaming. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."))))
            return nil
        }
        var (first, rest) = parser.splitFirstJSONEvent(from: string)

        let drain = {
            switch accumulatingMessage.body {
            case .uninitialized:
                break
            case .text(let string):
                if !string.isEmpty {
                    DLog("drain sending \(string). Accumulating message is: \(accumulatingMessage)")
                    self.streamedText += string
                    self.delegate?.aitermController(self, didStreamUpdate: string)
                }
                DLog("Reset accumulating message to uninitialized")
                accumulatingMessage.body = .uninitialized
            case .attachment(let attachment):
                DLog("drain attachment \(attachment)")
                self.delegate?.aitermController(self, didStreamAttachment: attachment)
            case .functionCall(let call, _):
                DLog("calling doFunctionCall")
                self.doFunctionCall(accumulatingMessage, call: call)
                accumulatingMessage.body = .uninitialized
            case .functionOutput:
                it_fatalError("Server should not send function output")
            case .multipart:
                it_fatalError("Should not accumulate multipart")
            }
            accumulatingMessage.body = .uninitialized
        }
        do {
            defer {
                switch accumulatingMessage.body {
                case .uninitialized, .functionCall, .functionOutput, .multipart:
                    break
                case .text, .attachment:
                    drain()
                }
            }
            while first != nil {
                if let first, let firstData = first.data(using: .utf8) {
                    if first == "[DONE]" {
                        break
                    }
                    do {
                        guard var parser = llmProvider.streamingResponseParser(stream: true) else {
                            handle(event: .error(AIError(String(localized: "AITerm.StreamingUnsupportedIn", defaultValue: "Streaming is not supported by this language model in iTerm2. You can turn off streaming in “\(SettingsPathReference.manageAIModels.path)”.", comment: "Error shown when the selected AI model does not support streaming. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."))))
                            return nil
                        }
                        let response = try parser.parse(data: firstData)
                        guard let response else {
                            DLog("Stream finished")
                            break
                        }
                        // Capture usage even on an "ignore" event (e.g. Anthropic's
                        // message_start carries input usage but no content).
                        if let promptTokens = response.promptTokens {
                            lastPromptTokens = promptTokens
                        }
                        if !response.ignore {
                            if let id = response.newlyCreatedResponseID {
                                previousResponseID = id
                            }
                            // The Responses API can have choiceless messages, such as type=response.created.
                            // Iterate over every choice (not just .first) so parsers that surface multiple
                            // messages from a single delta — e.g. DeepSeek streaming a delta with both
                            // reasoning_content and tool_calls — get all of them applied to the accumulator
                            // in order, instead of silently dropping the trailing messages.
                            for choice in response.choiceMessages {
                                if let role = choice.role {
                                    accumulatingMessage.role = role
                                }
                                // Reasoning is a sibling scalar, not a Body
                                // part, so Body.tryAppend doesn't see it.
                                // Concatenate deltas across chunks here so
                                // the final assistant turn carries the full
                                // reasoning text for round-trip on the next
                                // request (required by DeepSeek's API).
                                if let reasoning = choice.reasoningContent, !reasoning.isEmpty {
                                    accumulatingMessage.reasoningContent =
                                        (accumulatingMessage.reasoningContent ?? "") + reasoning
                                }
                                // Reasoning items are sibling state like
                                // reasoningContent: accumulate them on the
                                // turn so they ride into doFunctionCall (and
                                // from there into the persisted tool-call
                                // message) and the final assistant message.
                                if let items = choice.reasoningItems, !items.isEmpty {
                                    accumulatingMessage.reasoningItems =
                                        (accumulatingMessage.reasoningItems ?? []) + items
                                }
                                if !accumulatingMessage.tryAppend(choice.body) {
                                    DLog("Failed to append \(choice.body) to \(accumulatingMessage). Drain and start a new message.")
                                    // drain() resets accumulatingMessage.body but does not
                                    // touch reasoningContent, so it's safe to read directly
                                    // from accumulatingMessage after the call.
                                    drain()
                                    accumulatingMessage = LLM.Message(
                                        responseID: previousResponseID,
                                        role: choice.role,
                                        body: choice.body,
                                        reasoningContent: accumulatingMessage.reasoningContent,
                                        reasoningItems: accumulatingMessage.reasoningItems)
                                    DLog("accumulating message is now\n\(accumulatingMessage)")
                                } else {
                                    DLog("Appended \(choice.body). accumulating message is now\n\(accumulatingMessage)")
                                }
                            }
                        }
                    } catch {
                        drain()
                    }
                }
                guard let parser = llmProvider.streamingResponseParser(stream: true) else {
                    handle(event: .error(AIError(String(localized: "AITerm.StreamingUnsupportedIn", defaultValue: "Streaming is not supported by this language model in iTerm2. You can turn off streaming in “\(SettingsPathReference.manageAIModels.path)”.", comment: "Error shown when the selected AI model does not support streaming. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."))))
                    return nil
                }

                (first, rest) = parser.splitFirstJSONEvent(from: rest)
            }
        }

        DLog("parseStreamingResponse will return updated state with accumulating message:\n\(accumulatingMessage)")
        return StreamParserState(message: accumulatingMessage, buffer: rest.data(using: .utf8)!)
    }

    // Reparse a COMPLETE streamed response body (every SSE event) into the
    // single logical assistant message it represents, with no delegate side
    // effects. Used only at stream finalization to recover content the
    // incremental `.word` channel may have missed when the completion
    // callback raced ahead of the last chunks. Mirrors the accumulation in
    // parseStreamingResponse: append each parsed choice, and on a
    // non-mergeable part (e.g. a text preamble followed by a tool_use block)
    // start a fresh message — the earlier part was already surfaced live, so
    // only the final logical part is authoritative here. Returns nil if the
    // provider has no streaming parser or the body yields nothing.
    private func finalMessageByReparsingCompleteBody(_ data: Data) -> LLM.Message? {
        guard let llmProvider,
              let splitter = llmProvider.streamingResponseParser(stream: true) else {
            return nil
        }
        let string = String(data: data, encoding: .utf8) ?? ""
        var (first, rest) = splitter.splitFirstJSONEvent(from: string)
        var message = LLM.Message(role: nil)
        var started = false
        while let event = first {
            if event == "[DONE]" {
                break
            }
            if let eventData = event.data(using: .utf8),
               var parser = llmProvider.streamingResponseParser(stream: true),
               let response = try? parser.parse(data: eventData),
               !response.ignore {
                for choice in response.choiceMessages {
                    if let role = choice.role {
                        message.role = role
                    }
                    if let reasoning = choice.reasoningContent, !reasoning.isEmpty {
                        message.reasoningContent = (message.reasoningContent ?? "") + reasoning
                    }
                    if let items = choice.reasoningItems, !items.isEmpty {
                        message.reasoningItems = (message.reasoningItems ?? []) + items
                    }
                    if !started {
                        message.body = choice.body
                        started = true
                    } else if !message.tryAppend(choice.body) {
                        message = LLM.Message(
                            responseID: previousResponseID,
                            role: choice.role,
                            body: choice.body,
                            reasoningContent: message.reasoningContent,
                            reasoningItems: message.reasoningItems)
                    }
                }
            }
            guard let parser = llmProvider.streamingResponseParser(stream: true) else {
                break
            }
            (first, rest) = parser.splitFirstJSONEvent(from: rest)
        }
        return started ? message : nil
    }

    private func parseNonStreamingResponse(data: Data) {
        guard let llmProvider else {
            handle(event: .error(AIError(String(localized: "AITerm.NoModelConfigured", defaultValue: "No AI model configured in settings.", comment: "Error shown when no AI model is configured in settings"))))
            return
        }
        do {
            var parser = llmProvider.responseParser()
            guard let response = try parser.parse(data: data) else {
                delegate?.aitermController(self, didFailWithError: AIError(String(localized: "AITerm.UnexpectedEOF", defaultValue: "Unexpected end of file from server", comment: "Error shown when the AI provider response ends unexpectedly")))
                return
            }
            if let id = response.newlyCreatedResponseID {
                previousResponseID = id
            }
            if let promptTokens = response.promptTokens {
                lastPromptTokens = promptTokens
            }
            // Parsers now guarantee at most one Message per response: a single
            // assistant turn whose body is `.text`, `.functionCall`, or a
            // `.multipart` of both (for vendors that split a turn into multiple
            // content blocks: Anthropic content array, Responses output items,
            // Gemini parts, modern chat-completions text+tool_calls). Detect a
            // function call in the body (multipart-aware via Message.function_call)
            // and dispatch it; otherwise offer the text.
            guard let messageToDispatch = response.choiceMessages.first else {
                delegate?.aitermController(self, didFailWithError: AIError(String(localized: "AITerm.EmptyResponse", defaultValue: "Empty response from server", comment: "Error shown when the AI provider returns an empty response")))
                return
            }
            if let functionCall = messageToDispatch.function_call {
                doFunctionCall(messageToDispatch, call: functionCall)
                return
            }
            guard let choice = messageToDispatch.trimmedString else {
                delegate?.aitermController(self, didFailWithError: AIError(String(localized: "AITerm.EmptyResponse", defaultValue: "Empty response from server", comment: "Error shown when the AI provider returns an empty response")))
                return
            }
            // Surface the reasoning scalar BEFORE offerChoice so the delegate
            // can stash it and attach it to the persisted assistant Message
            // it builds when offerChoice fires. Without this, DeepSeek's
            // required round-trip of reasoning_content on the next user turn
            // breaks for plain-text replies (issue 12858 follow-up).
            if let reasoning = messageToDispatch.reasoningContent, !reasoning.isEmpty {
                delegate?.aitermController(self, didReceiveReasoning: reasoning)
            }
            consecutiveToolFailures = 0
            state = .ground
            delegate?.aitermController(self, offerChoice: choice)
        } catch {
            if let reason = LLMErrorParser.errorReason(data: data) {
                handle(event: .error(AIError(String(localized: "AITerm.CouldNotDecode", defaultValue: "Could not decode response: \(reason)", comment: "Error shown when the AI response cannot be decoded; %@ is the reason"))))
            } else {
                handle(event: .error(AIError(String(localized: "AITerm.FailedToDecode", defaultValue: "Failed to decode API response: \(String(describing: error)). Data is: \(data.stringOrHex)", comment: "Error shown when the AI API response cannot be decoded"))))
            }
        }
    }

    // Bypass for the on-device Apple Intelligence backend. It has no HTTP wire
    // format, so instead of building a WebRequest we flatten the messages into
    // instructions + a single prompt, run the on-device model, and deliver the
    // text through the same offerChoice path as a parsed non-streaming
    // response. Text only: function calls and attachments are out of scope.
    private func requestAppleIntelligenceCompletion(messages: [Message]) {
        guard #available(macOS 26, *) else {
            handle(event: .error(AIError(String(localized: "AITerm.AppleIntelligenceRequiresOS", defaultValue: "Apple Intelligence requires macOS 26 or later.", comment: "Error shown when Apple Intelligence is used on an older macOS version"))))
            return
        }
        // The administrator lockout (GenerativeAIAllowed). HTTP providers are
        // refused in iTermAIClient.request, which this path never reaches. The
        // runner also refuses, but failing here reports the lockout plainly
        // instead of as an Apple Intelligence error.
        guard iTermAdvancedSettingsModel.generativeAIAllowed() else {
            handle(event: .error(AIError(AppleIntelligenceRunnerError.disallowedByAdministrator.localizedDescription)))
            return
        }
        let system = messages
            .filter { $0.role == .system }
            .compactMap { $0.content }
            .joined(separator: "\n\n")
        let prompt = messages
            .filter { $0.role != .system }
            .compactMap { $0.content }
            .joined(separator: "\n\n")
        let maxTokens = llmProvider?.model.maxResponseTokens ?? 1024

        let cancellation = Cancellation()
        self.cancellation = cancellation
        state = .querySent(messages: messages, streamParserState: nil)

        let task = Task { [weak self] in
            let result: Result<String, Error>
            do {
                let text = try await AppleIntelligenceRunner.complete(
                    system: system.isEmpty ? nil : system,
                    user: prompt,
                    maxTokens: maxTokens)
                result = .success(text)
            } catch {
                result = .failure(error)
            }
            if Task.isCancelled {
                return
            }
            // self is weak and AITermController is non-Sendable, but it's only
            // ever touched on main, so hop across the @Sendable boundary
            // explicitly. (result is Sendable and captures directly.)
            nonisolated(unsafe) let unsafeSelf = self
            DispatchQueue.main.async {
                guard let self = unsafeSelf else {
                    return
                }
                // Drop the result if the request is no longer outstanding. A
                // cancel (handle(.cancel)) moves state off .querySent and has
                // already delivered a terminal callback; without this guard the
                // on-device task would fire a second delegate callback, which
                // is fatal for callers bridging through a checked continuation.
                // This mirrors the HTTP path, where a .webResponse arriving in
                // .ground is ignored by the state machine.
                guard case .querySent = self.state else {
                    return
                }
                switch result {
                case .success(let text):
                    self.consecutiveToolFailures = 0
                    self.state = .ground
                    self.delegate?.aitermController(self, offerChoice: text)
                case .failure(let error):
                    self.handle(event: .error(AIError(String(localized: "AITerm.AppleIntelligenceError", defaultValue: "Apple Intelligence error: \(error.localizedDescription)", comment: "Error shown when the on-device Apple Intelligence model fails"))))
                }
            }
        }
        cancellation.impl = { task.cancel() }
    }

    // The reviewer-only shortcut for `reviewPlaceholderAPIKey`. Like
    // requestAppleIntelligenceCompletion it has no wire format: it delivers a
    // canned reply on the main queue through the same offerChoice path, guarded
    // on still-outstanding state so a cancel can't double-fire a callback.
    private func respondWithReviewPlaceholder(messages: [Message]) {
        let text = Self.reviewPlaceholderResponse
        let cancellation = Cancellation()
        self.cancellation = cancellation
        state = .querySent(messages: messages, streamParserState: nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, case .querySent = self.state else {
                return
            }
            self.consecutiveToolFailures = 0
            self.state = .ground
            self.delegate?.aitermController(self, offerChoice: text)
        }
    }

    private func doFunctionCall(_ message: Message, call functionCall: LLM.FunctionCall) {
        guard llmProvider != nil else {
            handle(event: .error(AIError(String(localized: "AITerm.NoModelConfigured", defaultValue: "No AI model configured in settings.", comment: "Error shown when no AI model is configured in settings"))))
            return
        }
        switch state {
        case .ground, .initialized, .initializedMessages, .creatingVectorStore,
                .uploadingFile, .addingFileToVectorStore:
            DLog("Unexpected function call in state \(state)")
            return
        case .querySent(let messages, let streamParserState):
            let shouldStream = streamParserState != nil
            var amended = messages
            var messageForCall = message
            if messageForCall.responseID == nil {
                messageForCall.responseID = previousResponseID
            }
            // The full `message` (including its reasoningContent scalar) is
            // appended here so the on-the-wire follow-up echoes
            // reasoning_content back to the vendor — which DeepSeek requires
            // when thinking mode is enabled. Note: didReceiveReasoning is
            // intentionally NOT fired for this intermediate tool-call assistant
            // turn (it only fires on the FINAL non-tool-call turn). That's
            // fine for AIConversation.messages today because only the final
            // turn is persisted, but if a future contributor adds a path that
            // persists intermediate tool-call assistant turns to chat history,
            // they'll need to also surface reasoning via didReceiveReasoning
            // (or otherwise propagate `message.reasoningContent`) from here.
            amended.append(messageForCall)
            if let impl = functions.first(where: { $0.decl.name == functionCall.name }) {
                let functionName = functionCall.name ?? "?"
                // Arguments can carry a shell command or other user data; keep them out
                // of the ring while the opt-in debug log still gets them.
                RLog("Invoke function \(functionName) with arguments \(redacted: functionCall.arguments ?? "")")
                delegate?.aitermController(self, willInvokeFunction: impl)
                let generation = requestGeneration
                impl.invoke(message: messageForCall,
                            json: (functionCall.arguments ?? "").data(using: .utf8)!) { [weak self] result in
                    // The result is terminal content fed back to the model; keep it out
                    // of the ring while the opt-in debug log still gets it.
                    let outcome: String
                    switch result {
                    case .success: outcome = "success"
                    case .failure: outcome = "failure"
                    }
                    RLog("function call \(functionName) completed: \(outcome). Result: \(redacted: result)")
                    guard let self else {
                        DLog("I have been released")
                        return
                    }
                    // A tool that finishes after its turn was cancelled must not
                    // send a follow-up request: it would take over whatever
                    // request is now outstanding.
                    guard requestGeneration == generation else {
                        DLog("Dropping the result of \(functionName): its request was cancelled")
                        return
                    }
                    switch result {
                    case .success(let response):
                        consecutiveToolFailures = 0
                        DLog("Response to function call with arguments \(functionCall.arguments ?? ""): \(response)")
                        // Defensive: every current parser that sets an inner
                        // FunctionCall.id also sets the outer FunctionCallID
                        // wrapper (modern OpenAI tool_calls, DeepSeek,
                        // Responses, Anthropic). The parsers that don't
                        // populate the wrapper also don't populate the inner
                        // id — legacy chat-completions `function_call` has no
                        // id at all, and Gemini's function-call parts have no
                        // id either — so this fallback can't recover anything
                        // for them. Kept so a future parser that populates
                        // only the inner id still round-trips through
                        // providers that require a tool_use_id reference.
                        let outputCallID = messageForCall.functionCallID
                            ?? functionCall.id.map {
                                LLM.Message.FunctionCallID(callID: $0, itemID: $0)
                            }
                        amended.append(Message(role: .function,
                                               content: response,
                                               name: functionCall.name,
                                               functionCallID: outputCallID))
                        DLog("Set state to querySent with accumulting message:\n\(message)")
                        if let truncate {
                            amended = truncate(amended)
                        }
                        DLog("Will send request with function call output, stream=\(shouldStream)")
                        request(messages: amended, stream: shouldStream)
                        return
                    case .failure(let error):
                        DLog("Trouble invoking a ChatGPT function: \(error.localizedDescription)")
                        if error is PendingCommandCanceled {
                            previousResponseID = nil
                            consecutiveToolFailures = 0
                            handle(event: .error(error))
                            return
                        }
                        consecutiveToolFailures += 1
                        if consecutiveToolFailures >= Self.maxConsecutiveToolFailures {
                            DLog("Giving up after \(consecutiveToolFailures) consecutive tool failures")
                            consecutiveToolFailures = 0
                            previousResponseID = nil
                            handle(event: .error(error))
                            return
                        }
                        let outputCallID = messageForCall.functionCallID
                            ?? functionCall.id.map {
                                LLM.Message.FunctionCallID(callID: $0, itemID: $0)
                            }
                        amended.append(Message(role: .function,
                                               // Localization unneeded
                                               content: "Tool call failed: \(error.localizedDescription)",
                                               name: functionCall.name,
                                               functionCallID: outputCallID))
                        if let truncate {
                            amended = truncate(amended)
                        }
                        DLog("Will send failed function call output, stream=\(shouldStream)")
                        request(messages: amended, stream: shouldStream)
                        return
                    }
                }
                return
            }
            // Localization unneeded
            let missingFunction = "There is no registered function by that name. Try again."
            // A model that keeps emitting an unknown/hallucinated tool name is
            // the same runaway the real-tool failure branch guards against, so
            // it shares the bound. Successful tool calls and final answers reset
            // the counter, so a transient bad name still self-heals.
            consecutiveToolFailures += 1
            if consecutiveToolFailures >= Self.maxConsecutiveToolFailures {
                DLog("Giving up after \(consecutiveToolFailures) consecutive unknown-function calls")
                consecutiveToolFailures = 0
                previousResponseID = nil
                handle(event: .error(AIError(missingFunction)))
                return
            }
            if let outputCallID = messageForCall.functionCallID
                ?? functionCall.id.map({ LLM.Message.FunctionCallID(callID: $0, itemID: $0) }) {
                amended.append(Message(role: .function,
                                       content: missingFunction,
                                       name: functionCall.name,
                                       functionCallID: outputCallID))
            } else {
                amended.append(Message(role: .user,
                                       content: missingFunction))
            }
            request(messages: amended, stream: shouldStream)
        }
    }
}

extension LLM {
    enum StreamingUpdate {
        case append(String)
        case appendAttachment(LLM.Message.Attachment)
        case willInvoke(LLM.AnyFunction)
    }
}

func truncate(messages: [AITermController.Message], maxTokens: Int) -> [AITermController.Message] {
    var tokens = messages.map { $0.approximateTokenCount }.reduce(0, +)

    var messagesToSend = messages
    var j = 0
    for i in 0..<messagesToSend.count {
        defer {
            j += 1
        }
        if tokens < maxTokens {
            break
        }
        if messages[i].role == .system {
            continue
        }
        if i == messages.count - 1 {
            var (head, tail) = (messagesToSend[j].content ?? "").halved

            while tokens >= maxTokens {
                (head, _) = head.halved
                (_, tail) = tail.halved
                tokens -= messagesToSend[j].approximateTokenCount
                switch messagesToSend[j].body {
                case .text, .attachment, .multipart:
                    // Localization unneeded
                    messagesToSend[j].body = .text(head + "…[truncated]…" + tail)
                case .functionOutput(name: let name, output: _, id: let id):
                    // Localization unneeded
                    messagesToSend[j].body = .functionOutput(name: name, output: head + "…[truncated]…" + tail, id: id)
                case .uninitialized, .functionCall:
                    break
                }
                tokens += messagesToSend[j].approximateTokenCount
            }
        } else {
            tokens -= messages[i].approximateTokenCount
            messagesToSend.remove(at: j)
            j -= 1
        }
    }
    return messagesToSend
}
