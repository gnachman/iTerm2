//
//  ConductorRecovery.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/27/22.
//

import Foundation

@objc(iTermConductorRecovery)
public class ConductorRecovery: NSObject {
    @objc let pid: pid_t
    @objc let dcsID: String
    @objc let tree: NSDictionary
    @objc let sshargs: String
    @objc let boolArgs: String
    @objc let clientUniqueID: String
    @objc let parent: Conductor?
    @objc let version: Int
    /// "1 <clock>" when the framer has flow control on.
    let flow: String?
    /// The framer's panes, still running, whose sessions will reattach.
    let panes: [Int32]
    /// What the recovering conductor kept for panes no session had claimed.
    var unclaimedPanes = [Int32: UnclaimedPane]()
    // it2-over-ssh proxy state carried across recovery from the pre-recovery conductor so
    // the proxy keeps working (and the user is not re-prompted) after reattaching. NOT
    // re-read from the framer: the nonce/socket could be, but the authorization grant is a
    // local trust decision and must never be re-derivable from remote-controlled state, so
    // the whole value travels via this in-process handoff. See Conductor.init(recovery:).
    let it2Proxy: IT2ProxyState
    /// The arguments of the outermost connection being recovered, if it2ssh ran on this Mac
    /// (see Conductor.localOrigin). Like it2Proxy, a local decision carried in process: the
    /// recovered conductor is local only if the framer reports these same arguments.
    let argumentsFromThisMac: Conductor.LocalArguments?

    init(pid: pid_t,
         dcsID: String,
         tree: NSDictionary,
         sshargs: String,
         boolArgs: String,
         clientUniqueID: String,
         version: Int,
         flow: String?,
         panes: [Int32] = [],
         parent: Conductor?,
         it2Proxy: IT2ProxyState,
         argumentsFromThisMac: Conductor.LocalArguments? = nil) {
        self.pid = pid
        self.dcsID = dcsID
        self.tree = tree
        self.sshargs = sshargs
        self.boolArgs = boolArgs
        self.clientUniqueID = clientUniqueID
        self.version = version
        self.flow = flow
        self.panes = panes
        self.parent = parent
        self.it2Proxy = it2Proxy
        self.argumentsFromThisMac = argumentsFromThisMac
    }
}
