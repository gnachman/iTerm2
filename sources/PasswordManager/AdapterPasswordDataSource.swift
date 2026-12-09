//
//  AdapterPasswordDataSource.swift
//  iTerm2SharedARC
//
//  Created by Claude Code on 10/21/25.
//

import Foundation
import UniformTypeIdentifiers

/// Translates account names between what iTerm2 uses and what an adapter's backend can store.
/// Most backends store names verbatim, but some reserve characters that iTerm2's names can
/// contain.
struct AdapterAccountNameCodec {
    /// iTerm2's account name to the name sent to the adapter.
    var encode: (String) -> String
    /// A name reported by the adapter back to iTerm2's account name.
    var decode: (String) -> String

    static let identity = AdapterAccountNameCodec(encode: { $0 }, decode: { $0 })

    // keepassxc-cli treats every “/” in an entry path as a group separator and cannot escape
    // one, so a title like “http://example.com (Realm)” (how the browser names remembered
    // basic-auth credentials) can never be created. Store “/” as U+2215 DIVISION SLASH, which
    // looks the same in KeePassXC, and map it back when listing so names still match.
    private static let keePassXCSlash = "\u{2215}"
    static let keePassXC = AdapterAccountNameCodec(
        encode: { $0.replacingOccurrences(of: "/", with: keePassXCSlash) },
        decode: { $0.replacingOccurrences(of: keePassXCSlash, with: "/") })
}

/// A password manager data source that communicates with an external adapter
/// using the generic password manager protocol defined in pwmplugin/Docs/spec.md
class AdapterPasswordDataSource: CommandLinePasswordDataSource {
    enum AdapterError: LocalizedError {
        case runtime(String)
        case loginFailed(String)

        /// The adapter says the session was rejected. Carries its explanation when it gave one.
        case needsAuthentication(String?)
        case badOutput
        case canceledByUser
        case handshakeFailed
        case incompatibleProtocol
        case adapterNotFound
        case invalidToken

        var reason: String? {
            switch self {
            case .runtime(let message):
                return message
            case .loginFailed(let message):
                return String(localized: "AdapterPassword.LoginFailed", defaultValue: "Could not log in: \(message)", comment: "Error shown when login fails; placeholder is the underlying failure message")
            case .needsAuthentication(let message):
                if let message, !message.isEmpty {
                    return message
                }
                return String(localized: "AdapterPassword.NotAuthenticated", defaultValue: "Not authenticated.", comment: "Error shown when the user is not authenticated")
            case .badOutput:
                return String(localized: "AdapterPassword.InvalidOutput", defaultValue: "Invalid output.", comment: "Error shown when the adapter produces invalid output")
            case .canceledByUser:
                return nil
            case .handshakeFailed:
                return String(localized: "AdapterPassword.HandshakeFailed", defaultValue: "Handshake failed.", comment: "Error shown when the initial handshake with the adapter fails")
            case .incompatibleProtocol:
                return String(localized: "AdapterPassword.IncompatibleProtocol", defaultValue: "Incompatible protocol. Please update iTerm2.", comment: "Error shown when the adapter speaks an incompatible protocol version")
            case .adapterNotFound:
                return String(localized: "AdapterPassword.AdapterNotFound", defaultValue: "Adapter not found.", comment: "Error shown when the password manager adapter cannot be found")
            case .invalidToken:
                return String(localized: "AdapterPassword.InvalidToken", defaultValue: "Authentication failed. Log in again.", comment: "Error shown when the stored authentication token is invalid")
            }
        }

        var errorDescription: String? {
            reason ?? String(localized: "AdapterPassword.UnknownError", defaultValue: "Unknown error", comment: "Fallback error description when no reason is available")
        }

        // Classifies an adapter error response. A response flagged needsAuthentication becomes
        // .needsAuthentication so the recipe recovery clears the token and re-logs in; every
        // other response is an ordinary .runtime error. Adapters that never set the flag behave
        // as before (all errors are .runtime).
        static func from(_ response: PasswordManagerProtocol.ErrorResponse) -> AdapterError {
            // Adapter stdout is not logged because it can hold secrets, but error messages don’t.
            DLog("Adapter error: \(response.error) needsAuthentication=\(response.needsAuthentication ?? false)")
            if response.needsAuthentication == true {
                return .needsAuthentication(response.error)
            }
            return .runtime(response.error)
        }

        // Decodes and classifies an adapter error response from raw stdout, or nil when the
        // output is not an error response. Centralizes the preamble every recipe
        // outputTransformer would otherwise repeat, so error classification lives in one place.
        static func decoded(fromAdapterOutput data: Data) -> AdapterError? {
            guard let response = try? JSONDecoder().decode(PasswordManagerProtocol.ErrorResponse.self, from: data) else {
                return nil
            }
            return AdapterError.from(response)
        }
    }

    // Type aliases for protocol types
    private typealias HandshakeRequest = PasswordManagerProtocol.HandshakeRequest
    private typealias HandshakeResponse = PasswordManagerProtocol.HandshakeResponse
    private typealias UserAccount = PasswordManagerProtocol.UserAccount
    private typealias LoginRequest = PasswordManagerProtocol.LoginRequest
    private typealias LoginResponse = PasswordManagerProtocol.LoginResponse
    private typealias ListAccountsRequest = PasswordManagerProtocol.ListAccountsRequest
    private typealias ListAccountsResponse = PasswordManagerProtocol.ListAccountsResponse
    private typealias AccountEntry = PasswordManagerProtocol.Account
    private typealias AccountIdentifierEntry = PasswordManagerProtocol.AccountIdentifier
    private typealias GetPasswordRequest = PasswordManagerProtocol.GetPasswordRequest
    private typealias PasswordResponse = PasswordManagerProtocol.Password
    private typealias SetPasswordRequest = PasswordManagerProtocol.SetPasswordRequest
    private typealias SetPasswordResponse = PasswordManagerProtocol.SetPasswordResponse
    private typealias AddAccountRequest = PasswordManagerProtocol.AddAccountRequest
    private typealias AddAccountResponse = PasswordManagerProtocol.AddAccountResponse
    private typealias DeleteAccountRequest = PasswordManagerProtocol.DeleteAccountRequest
    private typealias DeleteAccountResponse = PasswordManagerProtocol.DeleteAccountResponse
    private typealias CustomCommandRequest = PasswordManagerProtocol.CustomCommandRequest
    private typealias CustomCommandResponse = PasswordManagerProtocol.CustomCommandResponse
    private typealias ErrorResponse = PasswordManagerProtocol.ErrorResponse

    private let browser: Bool
    private let adapterPath: String
    private var handshakeInfo: HandshakeResponse?
    /// The current login session and the rules for recovering when it is rejected.
    private var session = AdapterSession()
    private var authToken: String? { session.token }
    private var userAccountID: String?
    private let iTermVersion: String
    private let identifier: String
    private var pathToDatabase: String?
    private var pathToExecutable: String?
    private var masterPassword: String?
    private let userAccountKey = "NoSyncAdapaterPasswordDataSource_"

    private let accountNameCodec: AdapterAccountNameCodec

    init(browser: Bool,
         adapterPath: String,
         identifier: String,
         accountNameCodec: AdapterAccountNameCodec = .identity) {
        self.browser = browser
        self.adapterPath = adapterPath
        self.identifier = identifier
        self.accountNameCodec = accountNameCodec
        // Get iTerm2 version
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            self.iTermVersion = version
        } else {
            self.iTermVersion = "unknown"
        }
        userAccountID = iTermUserDefaults.userDefaults().string(forKey: userAccountKey + identifier)
    }

    // MARK: - Helper Methods

    // Encodes `request` and builds the adapter command with the user’s shell environment.
    // The environment is cached after the first fetch, so this is usually immediate.
    // `generation` is the session the request’s token belongs to. It travels with the command
    // into its output so a rejection can be matched to the right session (see AdapterSession).
    private func makeCommand<Request: Encodable>(
        _ subcommand: String,
        request: Request,
        generation: Int? = nil,
        completion: @escaping (Result<CommandLinePasswordDataSourceExecutableCommand, Error>) -> ()
    ) {
        guard let inputData = try? JSONEncoder().encode(request) else {
            completion(.failure(AdapterError.badOutput))
            return
        }
        AdapterShellEnvironment.shared.environment { [adapterPath] environment in
            var command = CommandRequestWithInput(command: adapterPath,
                                                  args: [subcommand],
                                                  env: environment,
                                                  input: inputData)
            if let generation {
                command.userData = [Self.generationKey: String(generation)]
            }
            completion(.success(command))
        }
    }

    private static let generationKey = "authGeneration"

    // The session generation a command was built with, or nil if it didn’t record one.
    private static func generation(of output: Output) -> Int? {
        return output.userData?[generationKey].flatMap { Int($0) }
    }

    private func runAdapterCommand<Request: Encodable, Response: Decodable>(
        _ subcommand: String,
        request: Request,
        completion: @escaping (Result<Response, Error>) -> ()
    ) {
        makeCommand(subcommand, request: request) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let command):
                Self.execute(command, completion: completion)
            }
        }
    }

    private static func execute<Response: Decodable>(
        _ command: CommandLinePasswordDataSourceExecutableCommand,
        completion: @escaping (Result<Response, Error>) -> ()
    ) {
        command.execAsync { output, error in
            DispatchQueue.main.async {
                if let error = error {
                    completion(.failure(error))
                    return
                }

                guard let output = output else {
                    completion(.failure(AdapterError.runtime("No output from adapter")))
                    return
                }

                // Try to decode as error response first
                let decoder = JSONDecoder()
                if let error = AdapterError.decoded(fromAdapterOutput: output.stdout) {
                    completion(.failure(error))
                    return
                }

                if output.returnCode != 0 {
                    completion(.failure(AdapterError.runtime("Adapter returned code \(output.returnCode)")))
                    return
                }

                // Try to decode as expected response
                guard let response = try? decoder.decode(Response.self, from: output.stdout) else {
                    completion(.failure(AdapterError.badOutput))
                    // The adapter stdout can contain a login/session token; do not log
                    // its contents into the always-on ring. Log only the byte count.
                    RLog("Failed to decode response from adapter. Output byteCount=\(output.stdout.count)")
                    return
                }

                completion(.success(response))
            }
        }
    }

    private func ensureHandshake(_ completion: @escaping (Error?) -> ()) {
        if handshakeInfo != nil {
            completion(nil)
            return
        }

        let request = HandshakeRequest(
            iTermVersion: iTermVersion,
            minProtocolVersion: 0,
            maxProtocolVersion: 0)

        runAdapterCommand("handshake", request: request) { [weak self] (result: Result<HandshakeResponse, Error>) in
            guard let self = self else { return }

            switch result {
            case .success(let response):
                if response.protocolVersion != 0 {
                    completion(AdapterError.incompatibleProtocol)
                    return
                }
                self.handshakeInfo = response
                completion(nil)
            case .failure(let error):
                completion(error)
            }
        }
    }

    private func requestPathToDatabase(_ handshake: HandshakeResponse) -> Bool {
        if let saved = iTermUserDefaults.userDefaults().string(forKey: "PathToDatabase_\(identifier)") {
            pathToDatabase = saved
            return true
        }

        let kind = handshake.pathToDatabaseKind ?? .file
        switch kind {
        case .file:
            return requestPathToDatabaseViaFilePanel(handshake: handshake)
        case .url:
            return requestPathToDatabaseViaTextField(handshake: handshake)
        }
    }

    private func requestPathToDatabaseViaFilePanel(handshake: HandshakeResponse) -> Bool {
        let openPanel = NSOpenPanel()
        openPanel.canChooseDirectories = false
        openPanel.canChooseFiles = true
        openPanel.allowsMultipleSelection = false
        openPanel.message = handshakeInfo?.pathToDatabasePrompt ?? String(localized: "AdapterPassword.SelectDatabaseFile", defaultValue: "Select a database file for \(identifier)", comment: "Open panel prompt asking the user to select a database file; placeholder is the adapter identifier")

        if let ext = handshake.databaseExtension {
            openPanel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        }

        let response = openPanel.runModal()
        guard response == .OK, let selectedURL = openPanel.url else {
            return false
        }

        pathToDatabase = selectedURL.path
        iTermUserDefaults.userDefaults().set(selectedURL.path, forKey: "PathToDatabase_\(identifier)")
        return true
    }

    private func requestPathToDatabaseViaTextField(handshake: HandshakeResponse) -> Bool {
        let warning = iTermWarning()
        warning.heading = handshake.pathToDatabasePrompt ?? String(localized: "AdapterPassword.EnterDatabaseURL", defaultValue: "Enter database URL for \(identifier)", comment: "Prompt asking the user to enter a database URL; placeholder is the adapter identifier")
        warning.title = ""
        warning.actionLabels = [iTermLocalizedOK(), iTermLocalizedCancel()]
        warning.cancelLabel = iTermLocalizedCancel()
        warning.warningType = .kiTermWarningTypePersistent

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        textField.placeholderString = handshake.pathToDatabasePlaceholder ?? "https://\u{2026}"
        warning.accessory = textField
        warning.remoteInputs = [iTermWarningRemoteInput.textInput(withIdentifier: "database",  // Localization unneeded
                                                                  label: nil,
                                                                  textField: textField)]
        warning.initialFirstResponder = textField

        guard warning.runModal() == .kiTermWarningSelection0 else {
            return false
        }
        let value = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            return false
        }

        pathToDatabase = value
        iTermUserDefaults.userDefaults().set(value, forKey: "PathToDatabase_\(identifier)")
        return true
    }

    private var pathToExecutableKey: String {
        "PathToExecutable_\(identifier)"
    }

    // Finds the adapter’s CLI and sets pathToExecutable, calling back with false if the user
    // canceled. In order: a location the user chose earlier, if it still exists; the first
    // match on the user’s shell PATH, which survives upgrades and needs no questions; and
    // finally an open panel.
    private func locateExecutable(_ name: String, completion: @escaping (Bool) -> ()) {
        if let saved = iTermUserDefaults.userDefaults().string(forKey: pathToExecutableKey) {
            if FileManager.default.isExecutableFile(atPath: saved) {
                pathToExecutable = saved
                completion(true)
                return
            }
            // Uninstalled or upgraded away. Forget it rather than fail with a missing file.
            DLog("Saved \(identifier) CLI at \(saved) is gone")
            iTermUserDefaults.userDefaults().removeObject(forKey: pathToExecutableKey)
        }
        AdapterShellEnvironment.shared.environment { [weak self] environment in
            guard let self else { return }
            if let found = Self.findExecutable(named: name, searchPath: environment["PATH"] ?? "") {
                // Not saved: looking it up each time follows the user to a new install.
                DLog("Found \(self.identifier) CLI on PATH at \(found)")
                self.pathToExecutable = found
                completion(true)
                return
            }
            completion(self.requestPathToExecutable(name))
        }
    }

    // The first executable file named `name` in the colon-separated `searchPath`, or nil.
    static func findExecutable(named name: String,
                               searchPath: String,
                               fileManager: FileManager = .default) -> String? {
        for directory in searchPath.components(separatedBy: ":") where !directory.isEmpty {
            let candidate = (directory as NSString).appendingPathComponent(name)
            var isDirectory = ObjCBool(false)
            if fileManager.fileExists(atPath: candidate, isDirectory: &isDirectory),
               !isDirectory.boolValue,
               fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private func requestPathToExecutable(_ name: String) -> Bool {
        class AdapterCLIFinderOpenPanelDelegate: NSObject, NSOpenSavePanelDelegate {
            private let name: String
            init(name: String) {
                self.name = name
            }
            func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
                if FileManager.default.itemIsDirectory(url.path) {
                    return true
                }
                if url.lastPathComponent == name {
                    return true
                }
                // In case the panel resolves symlinks despite resolvesAliases being off:
                // Homebrew’s ‘bw’ is a chain of symlinks ending at build/bw.js, so accept
                // names like bw.js as well.
                return url.deletingPathExtension().lastPathComponent == name
            }
        }

        let openPanel = NSOpenPanel()
        openPanel.canChooseDirectories = false
        openPanel.canChooseFiles = true
        openPanel.allowsMultipleSelection = false
        // Keep the path the user picked. Resolving a symlink like /opt/homebrew/bin/bw would
        // pin one installed version, which breaks when a package manager upgrades it.
        openPanel.resolvesAliases = false
        openPanel.message = String(localized: "AdapterPassword.LocateCLI", defaultValue: "Locate the CLI for \(identifier) named \(name)", comment: "Open panel prompt to locate a password manager CLI; first placeholder is the adapter identifier, second is the CLI name")

        let delegate = AdapterCLIFinderOpenPanelDelegate(name: name)
        return withExtendedLifetime(delegate) {
            openPanel.delegate = delegate
            let response = openPanel.runModal()
            guard response == .OK, let selectedURL = openPanel.url else {
                return false
            }
            DLog("User chose \(selectedURL.path) for the \(identifier) CLI")
            pathToExecutable = selectedURL.path
            iTermUserDefaults.userDefaults().set(selectedURL.path, forKey: pathToExecutableKey)
            return true
        }
    }

    private var standardHeader: PasswordManagerProtocol.RequestHeader {
        var header = PasswordManagerProtocol.RequestHeader(
            pathToDatabase: pathToDatabase,
            pathToExecutable: pathToExecutable,
            mode: browser ? .browser : .terminal)
        if let fields = handshakeInfo?.settingsFields, !fields.isEmpty {
            var settings = [String: String]()
            for field in fields {
                if let value = storedSettingsValue(forKey: field.key) {
                    settings[field.key] = value
                }
            }
            if !settings.isEmpty {
                header.settings = settings
            }
        }
        return header
    }

    // MARK: - Credential Persistence

    private var keychainCredentialServiceName: String {
        "iTerm2-Adapter-\(identifier)"
    }

    @discardableResult
    private func persistCredentialsToKeychain(_ password: String) -> Bool {
        return SSKeychain.setPassword(password,
                                      forService: keychainCredentialServiceName,
                                      account: identifier)
    }

    private func loadPersistedCredentials() -> String? {
        return try? SSKeychain.password(forService: keychainCredentialServiceName,
                                        account: identifier)
    }

    private func deletePersistedCredentials() {
        _ = SSKeychain.deletePassword(forService: keychainCredentialServiceName,
                                      account: identifier)
    }

    private func hydratePersistedCredentialsIfNeeded() {
        guard handshakeInfo?.persistsCredentials == true else { return }
        // migrateLegacyCredentialsIfNeeded is the single reader of the credential slot: it
        // reads the keychain and copies a persisted value into masterPassword (migrating a
        // legacy entry first if the slot is empty). No second read is needed here.
        migrateLegacyCredentialsIfNeeded()
        if pathToDatabase == nil {
            if let u = iTermUserDefaults.userDefaults().string(forKey: "PathToDatabase_\(identifier)"), !u.isEmpty {
                pathToDatabase = u
            }
        }
    }

    // MARK: - Settings Field Storage

    private func storedSettingsValue(forKey key: String) -> String? {
        guard let fields = handshakeInfo?.settingsFields else { return nil }
        guard let field = fields.first(where: { $0.key == key }) else { return nil }
        if field.persistInKeychain {
            return try? SSKeychain.password(forService: keychainCredentialServiceName, account: key)
        } else {
            return iTermUserDefaults.userDefaults().string(forKey: "AdapterSetting_\(identifier)_\(key)")
        }
    }

    private func storeSettingsValue(_ value: String, forKey key: String) {
        guard let fields = handshakeInfo?.settingsFields else { return }
        guard let field = fields.first(where: { $0.key == key }) else { return }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if field.persistInKeychain {
            if trimmed.isEmpty {
                _ = SSKeychain.deletePassword(forService: keychainCredentialServiceName, account: key)
            } else {
                _ = SSKeychain.setPassword(trimmed, forService: keychainCredentialServiceName, account: key)
            }
        } else {
            if trimmed.isEmpty {
                iTermUserDefaults.userDefaults().removeObject(forKey: "AdapterSetting_\(identifier)_\(key)")
            } else {
                iTermUserDefaults.userDefaults().set(trimmed, forKey: "AdapterSetting_\(identifier)_\(key)")
            }
        }
    }

    private func deleteAllSettingsFieldStorage() {
        if let fields = handshakeInfo?.settingsFields {
            for field in fields {
                if field.persistInKeychain {
                    _ = SSKeychain.deletePassword(forService: keychainCredentialServiceName, account: field.key)
                } else {
                    iTermUserDefaults.userDefaults().removeObject(forKey: "AdapterSetting_\(identifier)_\(field.key)")
                }
            }
        }
        deleteOrphanedLegacyCredentials()
    }

    /// Migrate any adapter-declared legacy credential entries into the master-password
    /// slot once. Adapter-agnostic: the adapter names the legacy keychain account in its
    /// handshake (`legacyCredentialMigrations`), so no adapter specifics live here.
    ///
    /// The keychain slot itself is the check: if it already holds a value, nothing is
    /// copied. Otherwise the first available legacy entry is copied up, and the orphan is
    /// deleted only after the copy is confirmed. A failed or momentarily-locked keychain
    /// read or write can never destroy the only copy, and migration retries on the next
    /// hydrate.
    private func migrateLegacyCredentialsIfNeeded() {
        let current = loadPersistedCredentials()
        if let current, !current.isEmpty {
            if masterPassword == nil || masterPassword!.isEmpty {
                masterPassword = current
            }
            return
        }
        for migration in handshakeInfo?.legacyCredentialMigrations ?? [] {
            let account = migration.fromKeychainAccount
            guard !account.isEmpty,
                  let legacy = try? SSKeychain.password(forService: keychainCredentialServiceName,
                                                        account: account),
                  !legacy.isEmpty else {
                continue
            }
            guard persistCredentialsToKeychain(legacy) else {
                // Keep the legacy entry so migration retries on the next hydrate.
                continue
            }
            if masterPassword == nil || masterPassword!.isEmpty {
                masterPassword = legacy
            }
            _ = SSKeychain.deletePassword(forService: keychainCredentialServiceName, account: account)
            return
        }
    }

    /// Purge orphaned legacy credential entries (reset path). Does not migrate.
    private func deleteOrphanedLegacyCredentials() {
        for migration in handshakeInfo?.legacyCredentialMigrations ?? [] {
            guard !migration.fromKeychainAccount.isEmpty else { continue }
            _ = SSKeychain.deletePassword(forService: keychainCredentialServiceName,
                                          account: migration.fromKeychainAccount)
        }
    }

    private func ensureAuthentication(window: NSWindow?, _ completion: @escaping (Error?) -> ()) {
        ensureHandshake { [weak self] error in
            guard let self = self else { return }

            if let error = error {
                completion(error)
                return
            }

            // Try to restore persisted credentials before prompting.
            self.hydratePersistedCredentialsIfNeeded()

            // If we already have a token, we're done
            if self.authToken != nil {
                completion(nil)
                return
            }

            guard let handshake = self.handshakeInfo else {
                completion(AdapterError.handshakeFailed)
                return
            }

            // Pick database first since the master password depends on which db you're using.
            if handshake.needsPathToDatabase && pathToDatabase == nil {
                if !requestPathToDatabase(handshake) {
                    completion(AdapterError.canceledByUser)
                    return
                }
            }

            guard let executableName = handshake.needsPathToExecutable, self.pathToExecutable == nil else {
                self.continueAuthentication(handshake: handshake, window: window, completion)
                return
            }
            self.locateExecutable(executableName) { [weak self] found in
                guard let self else { return }
                guard found else {
                    completion(AdapterError.canceledByUser)
                    return
                }
                self.continueAuthentication(handshake: handshake, window: window, completion)
            }
        }
    }

    // The rest of ensureAuthentication, once the database and executable are known.
    private func continueAuthentication(handshake: HandshakeResponse,
                                        window: NSWindow?,
                                        _ completion: @escaping (Error?) -> ()) {
        let loginInputs = LoginInputs(window: window,
                                      name: handshake.name,
                                      completion: completion,
                                      requiresMasterPassword: handshake.requiresMasterPassword)
        // If we restored a master password from keychain, auto-login without prompting.
        // When masterPassword is nil (e.g., first launch or requiresMasterPassword is false),
        // this falls through to the normal login() path which prompts the user.
        if handshake.persistsCredentials == true,
           let saved = masterPassword, !saved.isEmpty {
            completeEnsureAuthentication(masterPassword: saved, loginInputs: loginInputs)
            return
        }
        login(loginInputs)
    }

    private func login(_ loginInputs: LoginInputs) {
        // Get master password if required
        if loginInputs.requiresMasterPassword {
            requestPassword(loginInputs)
        } else {
            completeEnsureAuthentication(masterPassword: nil, loginInputs: loginInputs)
        }
    }

    private struct LoginInputs {
        var window: NSWindow?
        var name: String
        var completion: (Error?) -> ()
        var requiresMasterPassword: Bool
    }

    // `problem` explains why the previous attempt failed, such as a mistyped password.
    private func requestPassword(_ loginInputs: LoginInputs, problem: String? = nil) {
        let prompt = if let label = handshakeInfo?.masterPasswordLabel {
            String(localized: "AdapterPassword.EnterLabeledSecret", defaultValue: "Enter \(label) for \(loginInputs.name):", comment: "Prompt for a password manager’s secret; %1$@ is the password manager’s own name for the secret, such as “master password”, and %2$@ is the name of the password manager")
        } else {
            String(localized: "AdapterPassword.EnterMasterPassword", defaultValue: "Enter master password for \(loginInputs.name):", comment: "Prompt for a password manager’s master password; %@ is the name of the password manager")
        }
        let alert = ModalPasswordAlert(prompt)
        alert.detail = problem
        // Use runAsync because macOS 26 is buggy garbage and doesn’t draw an insertion point
        // in an alert’s accessory in a sheet modal.
        alert.runAsync(window: loginInputs.window) { [weak self] masterPassword in
                if let masterPassword {
                    self?.completeEnsureAuthentication(masterPassword: masterPassword,
                                                       loginInputs: loginInputs)
                } else {
                    loginInputs.completion(AdapterError.canceledByUser)
                    return
                }
            }
    }

    // True when a login failure reflects the service being unreachable/slow/wedged rather than a
    // rejected credential, so the caller keeps the saved key instead of discarding it. Until
    // adapters flag auth rejections structurally (ErrorResponse.needsAuthentication), this keys
    // off the adapter's connectivity/timeout/wedged-worker messages.
    private static func errorIsServiceUnavailable(_ error: Error) -> Bool {
        // A structurally-classified auth rejection is definitely NOT a service problem.
        if case AdapterError.needsAuthentication(_) = error { return false }
        let s = ((error as? AdapterError)?.reason ?? error.localizedDescription).lowercased()
        let markers = [
            "timed out", "timeout", "never started processing", "worker appears",
            "restart your keeper commander", "could not connect", "connection refused",
            "cannot connect", "could not reach", "unreachable", "offline",
            "not running", "network connection", "did not complete the request in time",
        ]
        return markers.contains { s.contains($0) }
    }

    private func completeEnsureAuthentication(masterPassword: String?, loginInputs: LoginInputs) {
        // Perform login
        let loginRequest = LoginRequest(
            header: standardHeader,
            userAccountID: self.userAccountID,
            masterPassword: masterPassword)

        self.runAdapterCommand("login", request: loginRequest) { [weak self] (result: Result<LoginResponse, Error>) in
            guard let self = self else { return }

            switch result {
            case .success(let response):
                self.session.loggedIn(token: response.token)
                if self.handshakeInfo?.persistsCredentials == true, let masterPassword {
                    self.masterPassword = masterPassword
                    self.persistCredentialsToKeychain(masterPassword)
                }
                loginInputs.completion(nil)
            case .failure(let error):
                // Only forget the saved key on a genuine auth rejection. A connectivity/timeout/
                // service failure (e.g. Commander wedged, down, or unreachable) leaves the key
                // valid; deleting it would force the user to re-enter it every time the service
                // hiccups. Keep it so auto-login retries once the service recovers.
                if !Self.errorIsServiceUnavailable(error) {
                    self.masterPassword = nil
                    self.deletePersistedCredentials()
                }

                // A login that fails with needsAuthentication means the password manager
                // rejected the credential itself, most likely a typo. Ask again, saying why,
                // rather than showing an error the user has to dismiss first.
                if case let .needsAuthentication(message) = error as? AdapterError,
                   loginInputs.requiresMasterPassword {
                    self.requestPassword(loginInputs, problem: message)
                    return
                }

                if case let .runtime(description) = error as? AdapterError {
                    let loginFailed = AdapterError.loginFailed(description)
                    let selection = iTermWarning.show(withTitle: loginFailed.reason ?? description,
                                                      actions: [String(localized: "AdapterPassword.TryAgain", defaultValue: "Try Again", comment: "Button that retries authentication"), iTermLocalizedCancel()],
                                                      accessory: nil,
                                                      identifier: nil,
                                                      silenceable: .kiTermWarningTypePersistent,
                                                      heading: String(localized: "AdapterPassword.AuthProblemHeading", defaultValue: "Authentication Problem", comment: "Heading of an alert shown when password manager authentication fails"),
                                                      window: loginInputs.window)
                    if selection == .kiTermWarningSelection0 {
                        DispatchQueue.main.async {
                            self.login(loginInputs)
                        }
                        return
                    }
                    loginInputs.completion(AdapterError.canceledByUser)
                    return
                }
                loginInputs.completion(error)
            }
        }
    }

    // MARK: - Recipe Builders

    // Applies the session rules to an error from a recipe command. Any error other than a
    // session rejection proves the command’s session works. A rejection of an older session is
    // retried with the current one. A rejection of the current session drops it and retries,
    // which logs in again, unless the session came straight from a login and never worked: then
    // another login would be rejected the same way, prompting for the master password each
    // time, so the error is shown instead.
    private func classify(_ error: AdapterError, output: Output) -> AdapterError {
        let generation = Self.generation(of: output)
        guard case .needsAuthentication(let message) = error else {
            session.noteAccepted(generation: generation)
            return error
        }
        switch session.noteRejected(generation: generation) {
        case .retry:
            return error
        case .stop:
            let explanation = String(localized: "AdapterPassword.FreshSessionRejected",
                                     defaultValue: "\(identifier) rejected the session it created when you logged in, so iTerm2 stopped trying to log in again.",
                                     comment: "Shown after a password manager rejects a login session it just issued; the placeholder is the password manager’s name, such as Bitwarden")
            if let message, !message.isEmpty {
                return .runtime(message + "\n\n" + explanation)
            }
            return .runtime(explanation)
        }
    }

    // Recovery shared by every recipe. classify has already decided: a rejection that is still
    // flagged needsAuthentication should be retried, and the retry builds the command again
    // with whatever session is current, logging in first if there is none.
    private func recover(from error: Error, completion: @escaping (Error?) -> ()) {
        if case AdapterError.needsAuthentication = error {
            completion(nil)
        } else {
            completion(error)
        }
    }

    private func makeListAccountsRecipe() -> AnyRecipe<Void, [CommandLinePasswordDataSource.Account]> {
        // Per-adapter so silencing one adapter's list warning does not silence every adapter's.
        let listWarningIdentifier = "NoSyncAdapterListWarning_\(identifier)"
        return AnyRecipe(AsyncCommandRecipe<Void, [CommandLinePasswordDataSource.Account]>(
            inputTransformer: { [weak self] context, _, completion in
                guard let self = self else {
                    completion(.failure(AdapterError.runtime("Data source deallocated")))
                    return
                }

                self.ensureAuthentication(window: context.window) { error in
                    if let error = error {
                        completion(.failure(error))
                        return
                    }

                    let request = ListAccountsRequest(
                        header: self.standardHeader,
                        userAccountID: self.userAccountID,
                        token: self.authToken)

                    self.makeCommand("list-accounts", request: request, generation: self.session.generation, completion: completion)
                }
            },
            recovery: { [weak self] error, completion in
                guard let self else {
                    completion(error)
                    return
                }
                self.recover(from: error, completion: completion)
            },
            outputTransformer: { [weak self, accountNameCodec] output, completion in
                let decoder = JSONDecoder()

                // Check for error response
                if let error = AdapterError.decoded(fromAdapterOutput: output.stdout) {
                    completion(.failure(self?.classify(error, output: output) ?? error))
                    return
                }

                guard let response = try? decoder.decode(ListAccountsResponse.self, from: output.stdout) else {
                    completion(.failure(AdapterError.badOutput))
                    return
                }

                let accounts = response.accounts.map { entry in
                    CommandLinePasswordDataSource.Account(
                        identifier: CommandLinePasswordDataSource.AccountIdentifier(value: entry.identifier.accountID,
                                                                                    sourceLabel: entry.sourceLabel),
                        userName: entry.userName,
                        accountName: accountNameCodec.decode(entry.accountName),
                        hasOTP: entry.hasOTP,
                        sendOTP: entry.hasOTP,
                        sourceLabel: entry.sourceLabel)
                }

                if let warning = response.warning?.trimmingCharacters(in: .whitespacesAndNewlines), !warning.isEmpty {
                    DispatchQueue.main.async {
                        iTermWarning.show(withTitle: warning,
                                            actions: [iTermLocalizedOK()],
                                            accessory: nil,
                                            identifier: listWarningIdentifier,
                                            silenceable: .kiTermWarningTypePermanentlySilenceable,
                                            heading: String(localized: "AdapterPassword.PasswordManagerHeading", defaultValue: "Password Manager", comment: "Heading of a password manager warning alert"),
                                            window: nil)
                    }
                }

                self?.session.noteAccepted(generation: AdapterPasswordDataSource.generation(of: output))
                completion(.success(accounts))
            }))
    }

    private func makeGetPasswordRecipe() -> AnyRecipe<CommandLinePasswordDataSource.AccountIdentifier, CommandLinePasswordDataSource.Password> {
        return AnyRecipe(AsyncCommandRecipe<CommandLinePasswordDataSource.AccountIdentifier, CommandLinePasswordDataSource.Password>(
            inputTransformer: { [weak self] context, accountIdentifier, completion in
                guard let self = self else {
                    completion(.failure(AdapterError.runtime("Data source deallocated")))
                    return
                }

                self.ensureAuthentication(window: context.window) { error in
                    if let error = error {
                        completion(.failure(error))
                        return
                    }

                    let request = GetPasswordRequest(
                        header: self.standardHeader,
                        userAccountID: self.userAccountID,
                        token: self.authToken,
                        accountIdentifier: AccountIdentifierEntry(accountID: accountIdentifier.value))

                    self.makeCommand("get-password", request: request, generation: self.session.generation, completion: completion)
                }
            },
            recovery: { [weak self] error, completion in
                guard let self else {
                    completion(error)
                    return
                }
                self.recover(from: error, completion: completion)
            },
            outputTransformer: { [weak self] output, completion in
                let decoder = JSONDecoder()

                if let error = AdapterError.decoded(fromAdapterOutput: output.stdout) {
                    completion(.failure(self?.classify(error, output: output) ?? error))
                    return
                }

                guard let response = try? decoder.decode(PasswordResponse.self, from: output.stdout) else {
                    completion(.failure(AdapterError.badOutput))
                    return
                }

                self?.session.noteAccepted(generation: AdapterPasswordDataSource.generation(of: output))
                completion(.success(CommandLinePasswordDataSource.Password(password: response.password, otp: response.otp)))
            }))
    }

    private func makeSetPasswordRecipe() -> AnyRecipe<CommandLinePasswordDataSource.SetPasswordRequest, Void> {
        return AnyRecipe(AsyncCommandRecipe<CommandLinePasswordDataSource.SetPasswordRequest, Void>(
            inputTransformer: { [weak self] context, setPasswordRequest, completion in
                guard let self = self else {
                    completion(.failure(AdapterError.runtime("Data source deallocated")))
                    return
                }

                self.ensureAuthentication(window: context.window) { error in
                    if let error = error {
                        completion(.failure(error))
                        return
                    }

                    guard let handshake = self.handshakeInfo else {
                        completion(.failure(AdapterError.handshakeFailed))
                        return
                    }

                    if !handshake.canSetPasswords {
                        completion(.failure(CommandLineRecipeError.unsupported(reason: "Adapter does not support setting passwords")))
                        return
                    }

                    let request = SetPasswordRequest(
                        header: self.standardHeader,
                        userAccountID: self.userAccountID,
                        token: self.authToken,
                        accountIdentifier: AccountIdentifierEntry(accountID: setPasswordRequest.accountIdentifier.value),
                        newPassword: setPasswordRequest.newPassword,
                        sourceLabel: setPasswordRequest.accountIdentifier.sourceLabel,
                        newAccountName: setPasswordRequest.newAccountName.map(self.accountNameCodec.encode),
                        newUserName: setPasswordRequest.newUserName)

                    self.makeCommand("set-password", request: request, generation: self.session.generation, completion: completion)
                }
            },
            recovery: { [weak self] error, completion in
                guard let self else {
                    completion(error)
                    return
                }
                self.recover(from: error, completion: completion)
            },
            outputTransformer: { [weak self] output, completion in
                let decoder = JSONDecoder()

                if let error = AdapterError.decoded(fromAdapterOutput: output.stdout) {
                    completion(.failure(self?.classify(error, output: output) ?? error))
                    return
                }

                // Just verify we can decode the response
                guard let _ = try? decoder.decode(SetPasswordResponse.self, from: output.stdout) else {
                    completion(.failure(AdapterError.badOutput))
                    return
                }

                self?.session.noteAccepted(generation: AdapterPasswordDataSource.generation(of: output))
                completion(.success(()))
            }))
    }

    private func makeDeleteRecipe() -> AnyRecipe<CommandLinePasswordDataSource.AccountIdentifier, Void> {
        return AnyRecipe(AsyncCommandRecipe<CommandLinePasswordDataSource.AccountIdentifier, Void>(
            inputTransformer: { [weak self] context, accountIdentifier, completion in
                guard let self = self else {
                    completion(.failure(AdapterError.runtime("Data source deallocated")))
                    return
                }

                self.ensureAuthentication(window: context.window) { error in
                    if let error = error {
                        completion(.failure(error))
                        return
                    }

                    let request = DeleteAccountRequest(
                        header: self.standardHeader,
                        userAccountID: self.userAccountID,
                        token: self.authToken,
                        accountIdentifier: AccountIdentifierEntry(accountID: accountIdentifier.value),
                        sourceLabel: accountIdentifier.sourceLabel)

                    self.makeCommand("delete-account", request: request, generation: self.session.generation, completion: completion)
                }
            },
            recovery: { [weak self] error, completion in
                guard let self else {
                    completion(error)
                    return
                }
                self.recover(from: error, completion: completion)
            },
            outputTransformer: { [weak self] output, completion in
                let decoder = JSONDecoder()

                if let error = AdapterError.decoded(fromAdapterOutput: output.stdout) {
                    completion(.failure(self?.classify(error, output: output) ?? error))
                    return
                }

                guard let _ = try? decoder.decode(DeleteAccountResponse.self, from: output.stdout) else {
                    completion(.failure(AdapterError.badOutput))
                    return
                }

                // The list cache is invalidated by the shared CommandLineProvidedAccount.delete
                // completion, which owns invalidation for every data source.
                self?.session.noteAccepted(generation: AdapterPasswordDataSource.generation(of: output))
                completion(.success(()))
            }))
    }

    private func makeAddAccountRecipe() -> AnyRecipe<CommandLinePasswordDataSource.AddRequest, CommandLinePasswordDataSource.AccountIdentifier> {
        return AnyRecipe(AsyncCommandRecipe<CommandLinePasswordDataSource.AddRequest, CommandLinePasswordDataSource.AccountIdentifier>(
            inputTransformer: { [weak self] context, addRequest, completion in
                guard let self = self else {
                    completion(.failure(AdapterError.runtime("Data source deallocated")))
                    return
                }

                self.ensureAuthentication(window: context.window) { error in
                    if let error = error {
                        completion(.failure(error))
                        return
                    }

                    let request = AddAccountRequest(
                        header: self.standardHeader,
                        userAccountID: self.userAccountID,
                        token: self.authToken,
                        userName: addRequest.userName,
                        accountName: self.accountNameCodec.encode(addRequest.accountName),
                        password: addRequest.password,
                        flags: addRequest.flags.isEmpty ? nil : addRequest.flags)

                    self.makeCommand("add-account", request: request, generation: self.session.generation, completion: completion)
                }
            },
            recovery: { [weak self] error, completion in
                guard let self else {
                    completion(error)
                    return
                }
                self.recover(from: error, completion: completion)
            },
            outputTransformer: { [weak self] output, completion in
                let decoder = JSONDecoder()

                if let error = AdapterError.decoded(fromAdapterOutput: output.stdout) {
                    completion(.failure(self?.classify(error, output: output) ?? error))
                    return
                }

                guard let response = try? decoder.decode(AddAccountResponse.self, from: output.stdout) else {
                    completion(.failure(AdapterError.badOutput))
                    return
                }

                // The list cache is invalidated by standardAdd's completion, which owns
                // invalidation for every data source.
                self?.session.noteAccepted(generation: AdapterPasswordDataSource.generation(of: output))
                completion(.success(CommandLinePasswordDataSource.AccountIdentifier(value: response.accountIdentifier.accountID)))
            }))
    }

    private lazy var _listAccountsRecipe: AnyRecipe<Void, [CommandLinePasswordDataSource.Account]> = {
        // Cache for 30 minutes like OnePasswordDataSource
        return AnyRecipe(CachingVoidRecipe(makeListAccountsRecipe(), maxAge: 30 * 60))
    }()

    fileprivate func invalidateListAccountsCache() {
        _listAccountsRecipe.invalidateRecipe()
    }

    var configuration: Configuration {
        return Configuration(
            listAccountsRecipe: _listAccountsRecipe,
            getPasswordRecipe: makeGetPasswordRecipe(),
            setPasswordRecipe: makeSetPasswordRecipe(),
            deleteRecipe: makeDeleteRecipe(),
            addAccountRecipe: makeAddAccountRecipe())
    }
}

extension AdapterPasswordDataSource {
    static func showError(window: NSWindow?, error: AdapterError) {
        guard let reason = error.reason else {
            return
        }
        DispatchQueue.main.async {
            iTermWarning.show(withTitle: reason,
                              actions: [iTermLocalizedOK()],
                              accessory: nil,
                              identifier: nil,
                              silenceable: .kiTermWarningTypePersistent,
                              heading: String(localized: "AdapterPassword.PasswordManagerErrorHeading", defaultValue: "Password Manager Error", comment: "Heading of an alert reporting a password manager error"),
                              window: window)
        }
    }
}
// MARK: - PasswordManagerDataSource Protocol

@objc extension AdapterPasswordDataSource: PasswordManagerDataSource {
    @objc var name: String {
        identifier
    }
    @objc var canResetConfiguration: Bool { true }

    @objc func resetConfiguration() {
        pathToDatabase = nil
        pathToExecutable = nil
        session.clear()
        masterPassword = nil
        iTermUserDefaults.userDefaults().removeObject(forKey: "PathToDatabase_\(identifier)")
        iTermUserDefaults.userDefaults().removeObject(forKey: pathToExecutableKey)
        deletePersistedCredentials()
        deleteAllSettingsFieldStorage()
        handshakeInfo = nil
    }

    var autogeneratedPasswordsOnly: Bool {
        return false
    }

    func checkAvailability() -> Bool {
        return FileManager.default.fileExists(atPath: adapterPath)
    }

    func fetchAccounts(context: RecipeExecutionContext, completion: @escaping ([PasswordManagerAccount]) -> ()) {
        return standardAccounts(context: context,
                                configuration: configuration) { maybeAccounts, maybeError in
            if let error = maybeError as? AdapterError {
                Self.showError(window: context.window, error: error)
            }
            completion(maybeAccounts ?? [])
        }
    }

    @objc var addAccountToggleDescriptions: [[String: Any]]? {
        handshakeInfo?.addAccountToggles?.map { toggle in
            var dict: [String: Any] = [
                "key": toggle.key,
                "label": toggle.label,
                "defaultValue": toggle.defaultValue
            ]
            if let note = toggle.note { dict["note"] = note }
            return dict
        }
    }

    @objc var supportsInPlaceEdit: Bool {
        handshakeInfo?.canEditInPlace ?? false
    }

    @objc var canEditPassword: Bool {
        handshakeInfo?.canSetPasswords ?? false
    }

    // Each adapter declares this in its handshake. Adapters that store the password verbatim
    // (so a blank field would persist an empty password) return true; those that omit an empty
    // password when adding (e.g. Keeper) leave it false.
    @objc var requiresPasswordForAdd: Bool {
        handshakeInfo?.requiresPasswordForAdd ?? false
    }

    @objc func prepareAvailability(_ completion: @escaping () -> ()) { completion() }

    @objc(addUserName:accountName:password:flags:context:completion:)
    func add(userName: String,
             accountName: String,
             password: String,
             flags: [String: Bool],
             context: RecipeExecutionContext,
             completion: @escaping (PasswordManagerAccount?, Error?) -> ()) {
        standardAdd(configuration,
                    userName: userName,
                    accountName: accountName,
                    password: password,
                    flags: flags,
                    context: context,
                    completion: completion)
    }

    func resetErrors() {
        // Clear the session token to allow retry. When persistsCredentials is true,
        // the saved masterPassword will auto-login without prompting on the next attempt.
        session.clear()
    }

    func reload(_ completion: () -> ()) {
        configuration.listAccountsRecipe.invalidateRecipe()
        completion()
    }

    func consolidateAvailabilityChecks(_ block: () -> ()) {
        // No caching of availability checks needed for adapter
        block()
    }

    func toggleShouldSendOTP(context: RecipeExecutionContext,
                             account: PasswordManagerAccount,
                             completion: @escaping (PasswordManagerAccount?, Error?) -> ()) {
        it_fatalError()
    }

    var supportsMultipleAccounts: Bool {
        handshakeInfo?.userAccounts != nil
    }

    func switchAccount(completion: @escaping () -> ()) {
        let userAccounts = handshakeInfo?.userAccounts ?? []
        let pickedAccountID = AccountPicker.askUserToSelect(from: userAccounts.map {
            AccountPicker.Account(title: $0.name, accountID: $0.identifier)
        })
        userAccountID = pickedAccountID
        iTermUserDefaults.userDefaults().set(pickedAccountID, forKey: userAccountKey + identifier)
        completion()
    }
}

// MARK: - AdapterCapabilities

extension AdapterPasswordDataSource: AdapterCapabilities {
    @objc var hasSettingsFields: Bool {
        !(handshakeInfo?.settingsFields ?? []).isEmpty
    }

    @objc var settingsFieldDescriptions: [[String: Any]]? {
        handshakeInfo?.settingsFields?.map { field in
            var dict: [String: Any] = [
                "key": field.key,
                "label": field.label,
                "isSecret": field.isSecret,
                "persistInKeychain": field.persistInKeychain
            ]
            if let p = field.placeholder { dict["placeholder"] = p }
            if let n = field.note { dict["note"] = n }
            return dict
        }
    }

    @objc var customCommandDescriptions: [[String: String]]? {
        handshakeInfo?.customCommands?.map { cmd in
            var dict: [String: String] = ["name": cmd.name, "label": cmd.label]
            if let icon = cmd.icon { dict["icon"] = icon }
            return dict
        }
    }

    private static let builtInSubcommands: Set<String> = [
        "handshake", "login", "list-accounts", "get-password",
        "set-password", "add-account", "delete-account"
    ]

    @objc func runCustomCommand(_ name: String, window: NSWindow?, completion: @escaping (String?, Error?) -> Void) {
        if Self.builtInSubcommands.contains(name) {
            completion(nil, AdapterError.runtime("Cannot run built-in subcommand \u{201c}\(name)\u{201d} as a custom command"))
            return
        }
        ensureAuthentication(window: window) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                completion(nil, error)
                return
            }
            let request = CustomCommandRequest(
                header: self.standardHeader,
                userAccountID: self.userAccountID,
                token: self.authToken,
                commandName: name)
            self.runAdapterCommand(name, request: request) { [weak self] (result: Result<CustomCommandResponse, Error>) in
                switch result {
                case .success(let response):
                    self?.invalidateListAccountsCache()
                    completion(response.message, nil)
                case .failure(let error):
                    completion(nil, error)
                }
            }
        }
    }

    @objc func settingsValue(forKey key: String) -> String? {
        return storedSettingsValue(forKey: key)
    }

    @objc func setSettingsValue(_ value: String, forKey key: String) {
        guard handshakeInfo?.settingsFields?.contains(where: { $0.key == key }) == true else { return }
        // storeSettingsValue trims before persisting, so storedSettingsValue returns a trimmed
        // string; compare against the trimmed input too, or a re-save that only differs in
        // surrounding whitespace would look like a change.
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = storedSettingsValue(forKey: key)
        storeSettingsValue(value, forKey: key)
        // A changed setting (e.g. service URL) can change reachability; clear the session so it
        // re-logs in. Do this only on an actual change: the settings sheet re-saves every field
        // on OK, and clearing the live token for an unchanged value forces a needless re-login.
        if previous != trimmed {
            session.clear()
        }
    }
}
