//
//  iTermBroadcastInputHelper.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/4/18.
//

import AppKit

/// Decides which sessions of a window receive broadcast input. The window
/// controller owns one and answers its questions about tabs and sessions
/// through the delegate. Sessions are named by their GUIDs.
@objc(iTermBroadcastInputHelper)
final class iTermBroadcastInputHelper: NSObject {
    @objc weak var delegate: iTermBroadcastInputHelperDelegate?

    /// GUIDs of broadcast sources. If nonnil, typing into other sessions won't broadcast.
    /// If nil, typing into any session broadcasts to others in its domain. This is a set because
    /// you could have multiple domains.
    @objc var sources: Set<String>? = []

    /// The mode last chosen. While it is all panes, the mode reads as off in a tab that is not
    /// broadcasting.
    private var storedMode = BroadcastMode.BROADCAST_OFF

    /// Only relevant when the mode is custom. The domains are disjoint.
    private var storedDomains = Set<Set<String>>()

    override init() {
        super.init()
    }

    /// How input should be broadcast (or not).
    @objc var broadcastMode: BroadcastMode {
        get {
            if storedMode == .BROADCAST_TO_ALL_PANES {
                if delegate?.broadcastInputHelperCurrentTabIsBroadcasting(self) ?? false {
                    return .BROADCAST_TO_ALL_PANES
                }
                return .BROADCAST_OFF
            }
            return storedMode
        }
        set(mode) {
            DLog("setBroadcastMode:\(mode.rawValue) delegate=\(delegate.map { "\($0)" } ?? "(null)")")

            if mode != .BROADCAST_CUSTOM && mode == broadcastMode {
                DLog("Toggle current mode")
                // Toggle current mode.
                if mode == .BROADCAST_TO_ALL_PANES {
                    DLog("Toggle just this tab")
                    // Toggle just this tab.
                    let tabBroadcasting = delegate?.broadcastInputHelperCurrentTabIsBroadcasting(self) ?? false
                    DLog("tabBroadcasting=\(tabBroadcasting ? 1 : 0)")
                    delegate?.broadcastInputHelper(self, setCurrentTabBroadcasting: !tabBroadcasting)
                }
            } else {
                // Mode is changing or being set to custom.
                DLog("Mode is changing or being set to custom")
                if mode != .BROADCAST_OFF && broadcastMode == .BROADCAST_OFF {
                    // off -> !off
                    DLog("off -> !off")
                    let window = delegate?.broadcastInputHelperWindow(forWarnings: self)
                    DLog("Warn…")
                    let selection = iTermWarning.show(withTitle: warningTitle(for: mode),
                                                      actions: [iTermLocalizedOK(), iTermLocalizedCancel()],
                                                      identifier: "NoSyncSuppressBroadcastInputWarning",
                                                      silenceable: .kiTermWarningTypePermanentlySilenceable,
                                                      window: window)
                    if selection == .kiTermWarningSelection1 {
                        RLog("User declined")
                        return
                    }
                    RLog("user accepted")
                }
                if mode == .BROADCAST_TO_ALL_PANES {
                    // Enable just this tab
                    DLog("Enable just this tab")
                    delegate?.broadcastInputHelper(self, setCurrentTabBroadcasting: true)
                } else {
                    // Disable broadcasting to this tab because it's irrelevant for this mode.
                    DLog("Disable broadcasting to this tab because it's irrelevant for this mode.")
                    delegate?.broadcastInputHelper(self, setCurrentTabBroadcasting: false)
                }
                storedMode = mode
            }
            delegate?.broadcastInputHelperDidUpdate(self)
            NotificationCenter.default.post(name: .iTermBroadcastDomainsDidChange, object: nil)
        }
    }

    /// Setting this sanitizes the domains: unknown sessions and domains of fewer than two
    /// sessions are dropped, and overlapping domains are made disjoint.
    @objc var broadcastDomains: Set<Set<String>> {
        get {
            storedDomains
        }
        set {
            let domains = sanitizedDomains(newValue)
            if domains.isEmpty && storedMode == .BROADCAST_OFF {
                return
            }
            delegate?.broadcastInputHelperSetNoTabBroadcasting(self)
            if !domains.isEmpty {
                storedMode = .BROADCAST_CUSTOM
                storedDomains = domains
            } else {
                storedDomains = []
                storedMode = .BROADCAST_OFF
            }
            delegate?.broadcastInputHelperDidUpdate(self)
            NotificationCenter.default.post(name: .iTermBroadcastDomainsDidChange, object: nil)
        }
    }

    @objc(toggleSession:)
    func toggleSession(_ sessionID: String) {
        switch broadcastMode {
        case .BROADCAST_TO_ALL_PANES:
            delegate?.broadcastInputHelper(self, setCurrentTabBroadcasting: false)
            let sessionIDs = delegate?.broadcastInputHelperSessions(inCurrentTab: self, includeExited: true) ?? []
            storedDomains = [Set(sessionIDs)]
        case .BROADCAST_TO_ALL_TABS:
            let sessionIDs = delegate?.broadcastInputHelperSessions(inAllTabs: self, includeExited: true) ?? []
            storedDomains = [Set(sessionIDs)]
        case .BROADCAST_OFF:
            storedDomains = []
        case .BROADCAST_CUSTOM:
            break
        @unknown default:
            break
        }
        storedMode = .BROADCAST_CUSTOM

        // If the session belongs to any domain, remove it.
        var removed = false
        storedDomains = Set(storedDomains.map { domain in
            var domain = domain
            if domain.remove(sessionID) != nil {
                removed = true
            }
            return domain
        })
        if removed {
            // Remove domains with a single session. Note that we do this on remove but not on add
            // because focus-follows-mouse users can't toggle any but the current session so they
            // need to be able to exist at least temporarily in a world with a domain that has a
            // single session in it.
            storedDomains = storedDomains.filter { $0.count > 1 }
        } else if storedDomains.isEmpty {
            // No domains. Add this and the current session, if there is one.
            let currentSession = delegate?.broadcastInputHelperCurrentSession(self)
            storedDomains = [Set([sessionID, currentSession].compactMap { $0 })]
        } else if storedDomains.count == 1 {
            // If there is exactly one domain, add it to that domain.
            storedDomains = Set(storedDomains.map { $0.union([sessionID]) })
        } else {
            // Add to the domain with the current session; if none exists, pick one at random.
            let currentSession = delegate?.broadcastInputHelperCurrentSession(self)
            let domainToAddTo = storedDomains.first { domain in
                currentSession.map { domain.contains($0) } ?? false
            } ?? storedDomains.first
            storedDomains = Set(storedDomains.map { domain in
                domain == domainToAddTo ? domain.union([sessionID]) : domain
            })
        }
        if storedDomains.isEmpty {
            storedMode = .BROADCAST_OFF
        }
        delegate?.broadcastInputHelperDidUpdate(self)
        NotificationCenter.default.post(name: .iTermBroadcastDomainsDidChange, object: nil)
    }

    /// The sessions that receive what is typed into the current session, leaving out exited
    /// ones. Nil in custom mode when the current session is in no domain.
    @objc private func broadcastSessionIDs() -> Set<String>? {
        switch broadcastMode {
        case .BROADCAST_OFF:
            return []
        case .BROADCAST_TO_ALL_PANES:
            return Set(delegate?.broadcastInputHelperSessions(inCurrentTab: self, includeExited: false) ?? [])
        case .BROADCAST_TO_ALL_TABS:
            return Set(delegate?.broadcastInputHelperSessions(inAllTabs: self, includeExited: false) ?? [])
        case .BROADCAST_CUSTOM:
            let domain = domainContainingCurrentSession()
            let candidates = Set(delegate?.broadcastInputHelperSessions(inAllTabs: self, includeExited: false) ?? [])
            return domain?.intersection(candidates)
        @unknown default:
            return []
        }
    }

    /// Every session in the window, including exited ones.
    @objc private func allSessions() -> Set<String> {
        Set(delegate?.broadcastInputHelperSessions(inAllTabs: self, includeExited: true) ?? [])
    }

    /// The custom domain that holds the current session, if any.
    private func domainContainingCurrentSession() -> Set<String>? {
        guard let currentSession = delegate?.broadcastInputHelperCurrentSession(self) else {
            return nil
        }
        return storedDomains.first { $0.contains(currentSession) }
    }

    /// Converts a set of broadcast domains that might contain bogus GUIDs, single-element
    /// domains, and overlapping domains into a disjoint set of 2+-count sets of all valid GUIDs.
    @objc(sanitizedDomains:)
    private func sanitizedDomains(_ broadcastDomains: Set<Set<String>>) -> Set<Set<String>> {
        let validIDs = allSessions()
        // Number the domains and give each session the number of the last domain that holds it,
        // so that each session ends up in exactly one domain.
        var sessionToIndex = [String: Int]()
        for (index, domain) in broadcastDomains.enumerated() {
            for sessionID in domain {
                sessionToIndex[sessionID] = index
            }
        }

        // Group sessions with the same domain number.
        var indexToSessions = [Int: Set<String>]()
        for (sessionID, index) in sessionToIndex {
            indexToSessions[index, default: []].insert(sessionID)
        }

        // Remove invalid session IDs and domains without at least two sessions.
        return Set(indexToSessions.values.map { $0.intersection(validIDs) }.filter { $0.count > 1 })
    }

    /// Returns a complete localized warning sentence per broadcast mode. The destination phrase
    /// is not injected into a frame, since word order and grammar differ by language. The
    /// count-based variants are pluralized by the String Catalog, which needs the count passed
    /// to a format with `%ld`.
    @objc(warningTitleForMode:)
    private func warningTitle(for mode: BroadcastMode) -> String {
        switch mode {
        case .BROADCAST_OFF:
            return NSLocalizedString("BroadcastInput.WarningNoSessions",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Keyboard input will be sent to no sessions.",
                                     comment: "Broadcast input warning when there are no destination sessions")
        case .BROADCAST_TO_ALL_TABS:
            let count = allSessions().count
            if count < 2 {
                return NSLocalizedString("BroadcastInput.WarningAllTabsSingle",
                                         tableName: nil,
                                         bundle: .main,
                                         value: "Keyboard input will be sent to all panes in all tabs in this window.",
                                         comment: "Broadcast input warning when broadcasting to all panes in all tabs")
            }
            return String.localizedStringWithFormat(
                NSLocalizedString("BroadcastInput.WarningAllTabsMany",
                                  tableName: nil,
                                  bundle: .main,
                                  value: "Keyboard input will be sent to %ld panes across all tabs in this window.",
                                  comment: "Broadcast input warning when broadcasting to multiple panes across all tabs; %ld is the count"),
                count)
        case .BROADCAST_TO_ALL_PANES:
            // Just this tab
            let count = delegate?.broadcastInputHelperSessions(inCurrentTab: self, includeExited: false).count ?? 0
            if count < 2 {
                return NSLocalizedString("BroadcastInput.WarningCurrentTabSingle",
                                         tableName: nil,
                                         bundle: .main,
                                         value: "Keyboard input will be sent to all panes in the current tab.",
                                         comment: "Broadcast input warning when broadcasting to all panes in the current tab")
            }
            return String.localizedStringWithFormat(
                NSLocalizedString("BroadcastInput.WarningCurrentTabMany",
                                  tableName: nil,
                                  bundle: .main,
                                  value: "Keyboard input will be sent to %ld panes in the current tab.",
                                  comment: "Broadcast input warning when broadcasting to multiple panes in the current tab; %ld is the count"),
                count)
        case .BROADCAST_CUSTOM:
            return multipleSessionsWarningTitle
        @unknown default:
            // Callers pass only the four modes above.
            return multipleSessionsWarningTitle
        }
    }

    private var multipleSessionsWarningTitle: String {
        NSLocalizedString("BroadcastInput.WarningMultipleSessions",
                          tableName: nil,
                          bundle: .main,
                          value: "Keyboard input will be sent to multiple sessions.",
                          comment: "Broadcast input warning when broadcasting to a custom set of sessions")
    }

    /// If sender is nil then assume it can broadcast. Otherwise this will return false if
    /// sessionID has a broadcast source that isn't sender.
    @objc(shouldBroadcastToSessionWithID:fromSessionWithGUID:)
    func shouldBroadcastToSession(withID sessionID: String, fromSessionWithGUID sender: String?) -> Bool {
        if let domain = domainContainingSession(sessionID),
           let sources,
           !sources.isDisjoint(with: domain),
           let sender {
            // This domain has a broadcast source.
            if !sources.contains(sender) {
                // This sender is not the broadcast source.
                return false
            }
        }
        DLog("shouldBroadcastToSessionWithID:\(sessionID)")
        switch storedMode {
        case .BROADCAST_OFF:
            DLog("BROADCAST_OFF: NO")
            return false
        case .BROADCAST_TO_ALL_TABS:
            DLog("BROADCAST_TO_ALL_TABS: YES")
            return true
        case .BROADCAST_TO_ALL_PANES:
            DLog("BROADCAST_TO_ALL_PANES: Maybe…")
            return delegate?.broadcastInputHelper(self, tabWithSessionIsBroadcasting: sessionID) ?? false
        case .BROADCAST_CUSTOM:
            DLog("BROADCAST_CUSTOM: Maybe…")
            return storedDomains.contains { domain in
                DLog("Consider domain \(domain)")
                return domain.contains(sessionID)
            }
        @unknown default:
            // Callers pass only the four modes above.
            return false
        }
    }

    /// The custom domain holding the current session; in the other modes, the sessions the
    /// mode broadcasts to (empty when off, or when the current tab is not broadcasting to all
    /// of its panes). Nil in custom mode when the current session is in no domain.
    @objc func currentDomain() -> Set<String>? {
        switch storedMode {
        case .BROADCAST_OFF:
            return []
        case .BROADCAST_TO_ALL_TABS:
            return allSessions()
        case .BROADCAST_TO_ALL_PANES:
            if !(delegate?.broadcastInputHelperCurrentTabIsBroadcasting(self) ?? false) {
                return []
            }
            return Set(delegate?.broadcastInputHelperSessions(inCurrentTab: self, includeExited: true) ?? [])
        case .BROADCAST_CUSTOM:
            return domainContainingCurrentSession()
        @unknown default:
            return []
        }
    }

    /// The sessions that share a broadcast domain with the session, or nil if it is in none.
    @objc(domainContainingSession:)
    func domainContainingSession(_ session: String) -> Set<String>? {
        switch storedMode {
        case .BROADCAST_OFF:
            return nil
        case .BROADCAST_TO_ALL_TABS:
            return allSessions()
        case .BROADCAST_TO_ALL_PANES:
            if !(delegate?.broadcastInputHelper(self, tabWithSessionIsBroadcasting: session) ?? false) {
                return nil
            }
            return Set(delegate?.broadcastInputHelper(self, sessionsInTabWithSession: session, includeExited: true) ?? [])
        case .BROADCAST_CUSTOM:
            return storedDomains.first { $0.contains(session) }
        @unknown default:
            it_fatalError("Unknown broadcast mode \(storedMode.rawValue)")
        }
    }
}
