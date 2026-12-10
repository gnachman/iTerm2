//
//  PTYSession+GlobalSearch.swift
//  iTerm2SharedARC
//

import Foundation

extension PTYSession {
    // The sessions Global Search should search, given those that are in tabs. A tab holds only the
    // selected member of a workgroup peer group, so this adds the members that aren't selected.
    //
    // While a filter or Instant Replay is showing, the tab holds a stand-in for the live session.
    // Normally the stand-in is searched, since it is what the user sees. But revealing a peer ends
    // the stand-in, which would leave its results pointing at nothing, so when the live session has
    // peers it is searched instead.
    @objc(sessionsToSearchGloballyInTabs:)
    static func sessionsToSearchGlobally(inTabs tabSessions: [PTYSession]) -> [PTYSession] {
        let searchable = tabSessions.map { session in
            let live = session.sessionBeneathStandIns
            return live.hasRealizedPeers ? live : session
        }
        var seen = Set(searchable.map { ObjectIdentifier($0) })
        return searchable.flatMap { session in
            let hiddenPeers = (session.peerPort?.realizedPeerSessions ?? []).filter {
                seen.insert(ObjectIdentifier($0)).inserted
            }
            if !hiddenPeers.isEmpty {
                DLog("Global search adds hidden peers \(hiddenPeers.map { $0.guid }) of \(session.guid)")
            }
            return [session] + hiddenPeers
        }
    }

    private var hasRealizedPeers: Bool {
        return (peerPort?.realizedPeerSessions ?? []).contains { $0 !== self }
    }

    // Reveal a session that has a search result. If a filter or other overlay covers it, end the
    // overlay because the result is in the session underneath.
    @objc
    func revealForGlobalSearch() {
        if let tab = delegate as? PTYTab, tab.sessions().contains(where: { $0.standsIn(for: self) }) {
            // Select the tab first. See selectTabOfPeerStandInBeforeReveal().
            tab.sessionSelectContainingTab()
            tab.endStandIn(covering: self)
        }
        // A tmux workgroup member gets its filter back when its pane returns to the tab. That would
        // cover the result.
        revealingWithoutTmuxFilter {
            reveal()
        }
    }
}
