//
//  CloneStateRegistry.swift
//  iTerm2
//

import Foundation

/// Clone Session from the menu. With the user's consent each shell gets a random token in
/// ITERM2_CLONE_TOKEN, a local shell from the session's environment and a shell over SSH
/// Integration through its conductor. At each prompt where something changed, the shell reports
/// its directory and the exported variables it changed since it started, in the form
/// ITERM2_CLONE_STATE takes, with OSC 1337 ; CloneState=TOKEN:KEY:STATE. The token is good for
/// one report, which registers a key the shell made; later reports carry the key and no token.
/// Printed text can't know either, so it can't choose what a clone loads.
///
/// This keeps, for one session, each shell's token, registered key and latest state, in memory
/// only. A shell's state is the encoded STATE as reported, ready to hand to a clone in
/// ITERM2_CLONE_STATE.
@objc(iTermCloneStateRegistry)
final class CloneStateRegistry: NSObject {
    /// Where a shell finds its token.
    @objc static let tokenEnvironmentVariable = "ITERM2_CLONE_TOKEN"

    /// Who a token was given to: the session's own shell, or the login shell of the SSH
    /// Integration connection at a depth (as the parser numbers them: 0 for one made from the
    /// session's own shell).
    enum Issuer: Hashable {
        case local
        case connection(depth: Int32)
    }

    enum Outcome: Equatable {
        /// The first report, which registered a key.
        case registered
        /// A later report, with the registered key.
        case updated
        /// A second registration with the same token and another key: someone else had the token.
        /// Reporting is off for that shell from now on.
        case disabled
        /// Discarded, for the reason given (for the debug log).
        case rejected(String)
    }

    /// How long a token that was never used stays good, for a shell that never shows a prompt
    /// iTerm2 can see.
    static let tokenLifetime: TimeInterval = 5 * 60

    private enum TokenState {
        case unused
        case spent
        case expired
    }

    private struct Entry: Equatable {
        var token: String
        var tokenState = TokenState.unused
        var issued: Date
        var key: String?
        var state: String?
        var disabled = false
    }

    private var entries = [Issuer: Entry]() {
        didSet {
            // Not for a rejected report, which writes back what was there.
            if entries != oldValue {
                didChange?()
            }
        }
    }
    private let now: () -> Date

    /// Called after anything changes, as when a report arrives or a token is issued.
    var didChange: (() -> Void)?

    /// Posted when the user turns tracking off, so every session forgets at once.
    private static let trackingDidTurnOff = Notification.Name("iTermCloneStateTrackingDidTurnOff")

    private static let observeSetting: Void = {
        iTermPreferences.addObserver(forKey: kPreferenceKeyTrackShellStateForCloning) { _, after in
            if !((after as? NSNumber)?.boolValue ?? false) {
                NotificationCenter.default.post(name: trackingDidTurnOff, object: nil)
            }
        }
    }()

    init(now: @escaping () -> Date = { Date() }) {
        self.now = now
        super.init()
        _ = Self.observeSetting
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(revokeAll),
                                               name: Self.trackingDidTurnOff,
                                               object: nil)
    }

    @objc
    override convenience init() {
        self.init(now: { Date() })
    }

    /// A new token for `issuer`, replacing whatever it had before.
    func issueToken(for issuer: Issuer) -> String {
        let token = Self.randomHex()
        entries[issuer] = Entry(token: token, issued: now())
        return token
    }

    /// Handles the payload of a CloneState report, TOKEN:KEY:STATE, from `issuer`'s shell.
    func handleReport(_ payload: String, from issuer: Issuer) -> Outcome {
        let parts = payload.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3 else {
            return .rejected("malformed")
        }
        let token = String(parts[0])
        let key = String(parts[1])
        let state = String(parts[2])
        guard Self.isHex(key), !state.isEmpty, state.allSatisfy(Self.isBase64URL) else {
            return .rejected("malformed")
        }
        guard var entry = entries[issuer] else {
            return .rejected("no token was given to \(issuer)")
        }
        guard !entry.disabled else {
            return .rejected("disabled")
        }
        defer {
            entries[issuer] = entry
        }
        // One too long to give a clone in ITERM2_CLONE_STATE is kept as none: an older state
        // would be wrong.
        let kept = state.utf8.count <= CloneSessionBuiltInFunction.maximumEncodedLength ? state : nil
        if token.isEmpty {
            guard let registered = entry.key, registered == key else {
                return .rejected("unregistered key")
            }
            entry.state = kept
            return .updated
        }
        guard token == entry.token else {
            return .rejected("wrong token")
        }
        if entry.tokenState == .unused && now().timeIntervalSince(entry.issued) > Self.tokenLifetime {
            entry.tokenState = .expired
        }
        switch entry.tokenState {
        case .unused:
            entry.tokenState = .spent
            entry.key = key
            entry.state = kept
            return .registered
        case .spent:
            if entry.key == key {
                // The same shell again.
                entry.state = kept
                return .updated
            }
            // Two shells registered with one token, so another one had it too. Which was first
            // can't be told, so neither is trusted.
            entry.disabled = true
            entry.key = nil
            entry.state = nil
            return .disabled
        case .expired:
            return .rejected("expired token")
        }
    }

    /// The shell showed its first prompt, so its token can no longer be used to register.
    func expireToken(for issuer: Issuer) {
        guard entries[issuer]?.tokenState == .unused else {
            return
        }
        entries[issuer]?.tokenState = .expired
    }

    /// expireToken(for:) for every issuer.
    func expireUnusedTokens() {
        for issuer in entries.keys {
            expireToken(for: issuer)
        }
    }

    /// The latest state `issuer`'s shell reported, if it registered.
    func state(for issuer: Issuer) -> String? {
        return entries[issuer]?.state
    }

    /// Forgets `issuer`'s token, key and state.
    func discard(_ issuer: Issuer) {
        entries[issuer] = nil
    }

    /// The SSH Integration connection at `depth` ended, and so did any nested in it.
    func discardConnections(atOrDeeperThan depth: Int32) {
        entries = entries.filter { issuer, _ in
            if case .connection(let d) = issuer {
                return d < depth
            }
            return true
        }
    }

    /// What a session server keeps so the shells' keys and states survive iTerm2 restarting: each
    /// registered or disabled shell, without tokens, which are good only while a shell starts.
    /// Nil if there is nothing to keep.
    var savedForm: String? {
        let saved = entries.compactMap { issuer, entry -> SavedEntry? in
            guard entry.key != nil || entry.disabled else {
                return nil
            }
            return SavedEntry(issuer: issuer, entry: entry)
        }.sorted { $0.depth ?? -1 < $1.depth ?? -1 }
        guard !saved.isEmpty,
              let data = try? JSONEncoder().encode(saved),
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        return string
    }

    /// Takes back what savedForm gave, after attaching to a shell that outlived an earlier
    /// iTerm2. Anything malformed is left out.
    func restore(savedForm: String) {
        guard let data = savedForm.data(using: .utf8),
              let saved = try? JSONDecoder().decode([SavedEntry].self, from: data) else {
            return
        }
        var restored = [Issuer: Entry]()
        for item in saved {
            if let entry = item.entry(issued: now()) {
                restored[item.issuer] = entry
            }
        }
        entries = restored
    }

    private struct SavedEntry: Codable {
        /// Nil for the local shell.
        var depth: Int32?
        var key: String?
        var state: String?
        var disabled: Bool

        init(issuer: Issuer, entry: Entry) {
            switch issuer {
            case .local:
                depth = nil
            case .connection(let d):
                depth = d
            }
            key = entry.key
            state = entry.state
            disabled = entry.disabled
        }

        var issuer: Issuer {
            return depth.map { .connection(depth: $0) } ?? .local
        }

        /// An entry whose token is spent, so only the key can report.
        func entry(issued: Date) -> Entry? {
            if disabled {
                return Entry(token: "", tokenState: .spent, issued: issued, disabled: true)
            }
            guard let key, CloneStateRegistry.isHex(key) else {
                return nil
            }
            if let state {
                guard !state.isEmpty,
                      state.utf8.count <= CloneSessionBuiltInFunction.maximumEncodedLength,
                      state.allSatisfy(CloneStateRegistry.isBase64URL) else {
                    return nil
                }
            }
            return Entry(token: "", tokenState: .spent, issued: issued, key: key, state: state)
        }
    }

    /// Forgets every token, key and state, as when the user turns Clone Session's tracking off.
    @objc
    func revokeAll() {
        entries.removeAll()
    }

    private static func randomHex() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        it_assert(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func isHex(_ string: String) -> Bool {
        return string.count == 32 && string.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    private static func isBase64URL(_ c: Character) -> Bool {
        return c.isASCII && (c.isLetter || c.isNumber || c == "-" || c == "_")
    }
}
