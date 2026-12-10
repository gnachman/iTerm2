//
//  PTYTab+PeerStandIn.swift
//  iTerm2SharedARC
//

import Foundation

// While a filter, Instant Replay, or another overlay is showing, the tab holds a synthetic stand-in
// rather than the live session. Stand-ins can be stacked, as when you make a screenshot of a
// filtered session: each one's `live` is then the stand-in beneath it.
extension PTYSession {
    /// The real session at the bottom of a stack of stand-ins, or self if this isn't a stand-in.
    var sessionBeneathStandIns: PTYSession {
        var session = self
        while let live = session.live {
            session = live
        }
        return session
    }

    /// Whether this is a stand-in for `session`, directly or through other stand-ins.
    func standsIn(for session: PTYSession) -> Bool {
        var next = live
        while let candidate = next {
            if candidate === session {
                return true
            }
            next = candidate.live
        }
        return false
    }

    /// Show this session in the pane it shares with its workgroup peers because something happened
    /// in the workgroup, not because the user asked for it. Switching would end a filter, Instant
    /// Replay, or a screenshot in progress, so don't if one of those is showing. The check comes
    /// before activation so the port stays in step with the pane.
    func revealAsPeerAutomatically() {
        if let port = peerPort, port.isCoveredByStandIn {
            RLog("Not switching automatically to \(self) because an overlay is showing in its pane")
            return
        }
        revealAsPeerWithoutActivatingWindow()
    }

    /// Call before activating this session in its peer port because the user asked to see it. If
    /// that will end a stand-in in a background tab, select the tab first. Otherwise ending the
    /// stand-in would be treated as happening out of the user's sight, and leaving Instant Replay
    /// would not put the window's frame back.
    @objc func selectTabOfPeerStandInBeforeReveal() {
        guard let peerPort,
              let tab = peerPort.sessionDelegate as? PTYTab,
              tab.memberCoveredByStandIn(in: peerPort, whenActivating: self) != nil else {
            return
        }
        tab.sessionSelectContainingTab()
    }
}

extension PTYSessionPeerPort {
    /// Whether the pane these peers share is showing a stand-in for one of them.
    var isCoveredByStandIn: Bool {
        guard let tab = sessionDelegate as? PTYTab else {
            return false
        }
        return tab.sessions().contains { $0.live != nil && contains(session: $0.sessionBeneathStandIns) }
    }
}

extension PTYTab {
    // If stand-ins cover a member of `peerPort`, end them so the live session is back in the tab,
    // where `sessionToActivate` can be swapped into its place.
    @objc(endStandInForPeerInPort:beforeActivatingSession:)
    func endStandIn(forPeerIn peerPort: PTYSessionPeerPort,
                    beforeActivating sessionToActivate: PTYSession) {
        if let member = memberCoveredByStandIn(in: peerPort, whenActivating: sessionToActivate) {
            endStandIn(covering: member)
        }
    }

    // The member of `peerPort` that must be uncovered for `sessionToActivate` to take its place, or
    // nil if there is none or the swap will be refused.
    fileprivate func memberCoveredByStandIn(in peerPort: PTYSessionPeerPort,
                                            whenActivating sessionToActivate: PTYSession) -> PTYSession? {
        let members = sessions().filter { $0.live != nil }.map { $0.sessionBeneathStandIns }
        guard let member = members.first(where: {
            $0 !== sessionToActivate && $0.belongs(toPeers: peerPort)
        }) else {
            return nil
        }
        // -swapSession:withBuriedSession: refuses in these cases. Don't end the stand-in for nothing.
        guard lockedSession == nil, !member.isTmuxClient, !sessionToActivate.isTmuxClient else {
            RLog("Not ending the stand-in for \(member) because the peer swap will be refused")
            return nil
        }
        return member
    }

    // End the stand-ins that cover `session`, outermost first, so it is back in the tab.
    func endStandIn(covering session: PTYSession) {
        while let standIn = sessions().first(where: { $0.standsIn(for: session) }) {
            end(standIn: standIn)
            if standIn.live != nil {
                RLog("Failed to end stand-in \(standIn)")
                return
            }
        }
    }

    private func end(standIn: PTYSession) {
        RLog("End stand-in \(standIn) for \(standIn.live.d)")
        let terminal = realParentWindow()
        let isCurrentTab = terminal?.currentTab() === self
        let wasInstantReplay = standIn.dvr != nil

        if !isCurrentTab {
            // Leaving Instant Replay puts the window back where it was when the replay began. Don't
            // move the window while the user is working in another tab.
            standIn.savedWindowFrameForInstantReplay = nil
        }
        if standIn.filter != nil {
            standIn.stopFiltering()
        } else {
            delegate?.tabEndSyntheticSession(standIn)
        }
        if isCurrentTab && wasInstantReplay {
            // -setActiveSession: closes the panel when leaving a replay, but it can't tell that a
            // replay that is already over was showing.
            terminal?.closeInstantReplay(self, orTerminateSession: false)
        }
    }
}
