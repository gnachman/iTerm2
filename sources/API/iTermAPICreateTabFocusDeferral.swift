//
//  iTermAPICreateTabFocusDeferral.swift
//  iTerm2
//
//  WORKAROUND (not a general design). Scope: iterm2 Python library < 2.23.
//
//  The problem it papers over lives in the client library, but is easiest to
//  neutralize on the server:
//
//  A Python script that does
//
//      window = await iterm2.Window.async_create(...)
//      tab = window.current_tab            // -> None
//      session = tab.current_session       // -> None
//
//  gets None for current_tab / current_session on library versions in
//  [2.21, 2.23). Those versions only learn a window's selected tab / active
//  session from FocusChanged notifications, and their recovery path
//  (async_refresh) is swallowed by a re-entrancy guard (first shipped in 2.21)
//  when a selected_tab / session notification arrives before the client knows the
//  new window exists. Because iTerm2 selects the new tab synchronously while
//  creating it, those notifications go out BEFORE the CreateTab response, so the
//  affected connection is guaranteed to be in exactly that state. Versions 2.20
//  and earlier predate the guard and reconcile correctly, so they are NOT
//  affected.
//
//  Fix in the library (>= 2.23): the selected tab id and per-tab active session
//  id are carried in ListSessionsResponse, so current_tab / current_session are
//  correct straight out of the refresh CreateTab already performs, with no
//  dependence on notification timing. For those clients this workaround does
//  nothing.
//
//  What this object does for older clients: it is scoped to the *connection*
//  doing the create, which is the unit the bug actually lives in. While an
//  affected connection has a create in flight, its selected_tab / active-session
//  FocusChanged notifications are held (the connection is "holding"); every other
//  connection keeps receiving focus notifications live. After the create's
//  response has been sent, it replays its OWN selection to that one connection
//  using the ids it just produced, so the value lands on a window the connection
//  now knows about. Replaying per-create by known id, to the originating
//  connection only, means concurrent creates -- across connections or within one
//  -- never interfere.
//
//  Concurrency note: the API server dispatches all handlers on the main thread, so
//  this object is only ever touched from there. It is not thread-safe and does not
//  need to be; it only has to survive asynchronously interleaved begin/end pairs
//  (a create's selection fires, and its response is sent, long after it begins).
//  Connections are tracked in a counted set so overlapping creates on the same
//  connection balance correctly.
//
//  When every supported client is >= 2.23 this whole file can be deleted.
//

import Foundation

// Opaque per-create handle returned by
// beginCreateTab(forConnectionGuid:libraryVersion:). Nil means the create is
// unaffected and the workaround does nothing for it.
@objc(iTermAPICreateTabFocusDeferralToken)
class iTermAPICreateTabFocusDeferralToken: NSObject {
    // The connection this create belongs to. Used to stop holding when it ends.
    @objc fileprivate var connectionGuid: String?
}

@objc(iTermAPICreateTabFocusDeferral)
class iTermAPICreateTabFocusDeferral: NSObject {
    // The affected iterm2 Python library range is [firstAffected, fixed):
    //  - 2.21 first shipped the async_refresh re-entrancy guard that swallows the
    //    recovery refresh; 2.20 and earlier have no guard and reconcile correctly,
    //    so they are NOT affected.
    //  - 2.23 carries the selected tab / active session in ListSessionsResponse, so
    //    current_tab / current_session no longer depend on a focus notification.
    // Only versions in between (2.21, 2.22) exhibit the bug and need the deferral.
    private static let firstAffectedPythonVersion = "2.21"
    private static let fixedPythonVersion = "2.23"

    // Guids of connections with an affected create in flight. A notification is
    // held only if its destination connection is in here. Counted so overlapping
    // creates on one connection balance correctly. The set compares guids with
    // isEqual:, unit by unit.
    private let holdingConnectionGuids = NSCountedSet()

    // Whether a client advertising `libraryVersion` (the raw x-iterm2-library-version
    // header, e.g. "python 2.22") predates the library-side fix and therefore needs
    // the deferral workaround. Exposed for testing; callers use the instance methods.
    @objc(libraryVersionIsAffected:)
    class func libraryVersionIsAffected(_ libraryVersion: String?) -> Bool {
        guard let libraryVersion, !libraryVersion.isEmpty else {
            // No header (e.g. the in-process runtime): that runtime ships the
            // current, fixed library, so treat it as unaffected.
            return false
        }
        let parts = libraryVersion.components(separatedBy: " ")
        guard parts.count == 2, parts[0] == "python" else {
            return false
        }
        // NSString's numeric comparison is kept so that versions compare exactly
        // as they always have, including components too large for 64 bits.
        let version = parts[1] as NSString
        // Only compare well-formed dotted-numeric versions; anything else is treated
        // as unaffected rather than risking a bogus comparison.
        let allowed = CharacterSet(charactersIn: "0123456789.")
        if version.length == 0 || version.rangeOfCharacter(from: allowed.inverted).location != NSNotFound {
            return false
        }
        // Affected iff firstAffected <= version < fixed. A numeric search orders each
        // dotted component numerically, so "2.9" < "2.21" (a plain decimal or lexical
        // compare would get this backwards now that the minor exceeds 9).
        let atLeastFirstAffected =
            version.compare(firstAffectedPythonVersion, options: .numeric) != .orderedAscending
        let beforeFixed =
            version.compare(fixedPythonVersion, options: .numeric) == .orderedAscending
        return atLeastFirstAffected && beforeFixed
    }

    // Call when an API CreateTab begins. `connectionGuid` identifies the requesting
    // connection (the same guid its focus subscription is keyed under). Returns a
    // token when this create is affected (nil otherwise). While the token is
    // outstanding the connection is "holding": see shouldHoldFocusNotification
    // below. Pass the token to endCreateTab when the create finishes.
    @objc(beginCreateTabForConnectionGuid:libraryVersion:)
    func beginCreateTab(forConnectionGuid connectionGuid: String?,
                        libraryVersion: String?) -> iTermAPICreateTabFocusDeferralToken? {
        guard type(of: self).libraryVersionIsAffected(libraryVersion) else {
            return nil
        }
        guard let connectionGuid, !connectionGuid.isEmpty else {
            return nil
        }
        let token = iTermAPICreateTabFocusDeferralToken()
        token.connectionGuid = connectionGuid
        holdingConnectionGuids.add(connectionGuid)
        DLog("Holding focus notifications for connection \(connectionGuid) (library “\(libraryVersion ?? "")”)")
        return token
    }

    // Whether selected_tab / active-session FocusChanged notifications destined for
    // the given connection should be held right now. True only for a connection with
    // an affected CreateTab in flight -- during that window such a notification could
    // reference a window the connection does not know about yet and trip the bug.
    // Every other connection keeps receiving focus notifications normally.
    @objc(shouldHoldFocusNotificationForConnectionGuid:)
    func shouldHoldFocusNotification(forConnectionGuid connectionGuid: String?) -> Bool {
        guard let connectionGuid, !connectionGuid.isEmpty else {
            return false
        }
        return holdingConnectionGuids.count(for: connectionGuid) > 0
    }

    // Balances beginCreateTab. Call once the CreateTab response has been sent.
    // Stops holding for this connection and replays this create's own focus state
    // to that connection (only), so it lands after the connection knows the new
    // window: `selectedTabId` (nil if the new tab did not become current, e.g. a
    // background tab) then `activeSessionId` (nil if unknown). Does nothing for a
    // nil token.
    @objc(endCreateTabWithToken:selectedTabId:activeSessionId:replay:)
    func endCreateTab(withToken token: iTermAPICreateTabFocusDeferralToken?,
                      selectedTabId: String?,
                      activeSessionId: String?,
                      replay: @escaping (ITMFocusChangedNotification, String?) -> Void) {
        guard let token else {
            return
        }
        let connectionGuid = token.connectionGuid
        if let connectionGuid, !connectionGuid.isEmpty {
            holdingConnectionGuids.remove(connectionGuid)
        }

        if let selectedTabId {
            DLog("Replaying selected_tab=\(selectedTabId) to connection \(connectionGuid ?? "") after CreateTab response")
            let notification = ITMFocusChangedNotification()
            notification.selectedTab = selectedTabId
            replay(notification, connectionGuid)
        }
        if let activeSessionId {
            DLog("Replaying active session=\(activeSessionId) to connection \(connectionGuid ?? "") after CreateTab response")
            let notification = ITMFocusChangedNotification()
            notification.session = activeSessionId
            replay(notification, connectionGuid)
        }
    }
}
