//
//  iTermWorkgroupInstance.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/23/26.
//

import AppKit
import Foundation

// Runtime counterpart of an iTermWorkgroup config. One instance per
// active workgroup on a main session; owned by iTermWorkgroupController
// and referenced weakly from the main session.
//
// Sessions in the workgroup come in two flavors:
//   - Peer-group members: the main (root) plus its peer children.
//     These are wired up by iTermWorkgroupPeerPort, which knows how
//     to swap the visible toolbar between peers via PTYTab.
//   - Non-peer children: split panes and new tabs spawned at entry
//     time. They have their own toolbar (built fresh from config)
//     and don't participate in the peer-swap mechanism.
@objc(iTermWorkgroupInstance)
final class iTermWorkgroupInstance: NSObject {
    @objc let workgroupUniqueIdentifier: String

    // Stable identifier for this *entry* of the workgroup, distinct
    // from workgroupUniqueIdentifier (which is the config's UUID and
    // is the same across re-entries), so two runs of the same
    // workgroup config can be told apart.
    @objc let instanceUniqueIdentifier: String

    @objc weak var mainSession: PTYSession?

    // How this instance came to exist, e.g. "A trigger in session
    // <guid> entered this workgroup". Set once by the controller right
    // after entry/adoption and surfaced to orchestrator agents in the
    // <workgroups> snapshot, so a chat that sees an unfamiliar
    // workgroup appear can tell what created it instead of guessing.
    @objc var provenance: String?

    // How the controller entered this instance, so restarting it can say the
    // same. nil for one restored from an arrangement or adopted from tmux.
    var entryMechanism: iTermWorkgroupEntryMechanism?

    // Config snapshot at entry time.
    let workgroup: iTermWorkgroup

    // The peer port wired to the main session's SessionView.
    @objc let peerPort: iTermWorkgroupPeerPort

    // Seam for creating peers, splits, and tabs. Production uses
    // DefaultWorkgroupSessionSpawner (which calls into PTYSession,
    // PseudoTerminal, and iTermSessionFactory). Tests inject a fake
    // that returns synthetic PTYSessions without touching windows.
    let spawner: WorkgroupSessionSpawner

    // The instance's state on the tmux server when its leader is a tmux
    // Integration pane; nil otherwise. See TmuxWorkgroupBinding.
    var tmuxBinding: TmuxWorkgroupBinding?

    // Set when another client ended this instance on the tmux server: tear
    // it down here without touching the server again.
    var tmuxInstanceEndedElsewhere = false

    // Per-session bundle of state for a non-peer (split/tab) child:
    // the live PTYSession and its toolbar item views.
    private struct NonPeerEntry {
        let session: PTYSession
        var items: [SessionToolbarGenericView]
    }

    // Non-peer entries keyed by workgroup-config UUID. We hold a
    // strong reference to the session so it can't dealloc between
    // spawn and teardown, and so we can find the session even after
    // PTYSession.replaceTerminatedShellWithNewInstance reassigns its
    // GUID on restart — keying by configID (stable) instead of GUID
    // (rotates) makes toolbar/lookup robust to those rotations.
    private var nonPeerEntriesByConfigID: [String: NonPeerEntry] = [:]

    // Insertion order so teardown terminates in spawn order.
    private var nonPeerOrderedConfigIDs: [String] = []

    // The leader's tab-title profile keys (KEY_NAME, KEY_TITLE_COMPONENTS)
    // captured just before entry renamed it, so teardown can restore the
    // user's pre-workgroup session. Only the leader needs restoring: spawned
    // split/tab members are closed on exit, so their renames go away with
    // them. nil when the root had no configured name (nothing was changed).
    private var leaderTitleRestoreValues: [AnyHashable: Any]?

    // The leader tab's group membership (opaque snapshot from PseudoTerminal)
    // captured just before entry grouped the entry tab with the spawned tabs,
    // so teardown can put it back: rejoin its prior group, or clear the
    // workgroup group so no stray one-member chip is left. Enter-only, like the
    // title snapshot; nil on adopt (the restored leader already carries the
    // workgroup group in its saved arrangement, so there is no original state).
    // Kept only when entry grouping actually changed the leader's group.
    private var leaderGroupRestoreSnapshot: [AnyHashable: Any]?

    // The entry tab whose group the snapshot above belongs to. Weak and keyed
    // on the tab (not the session) so teardown can revert the group even when
    // the leader SESSION terminated but its TAB lives on via another split, and
    // so a tab that fully closed is simply skipped (weak goes nil).
    private weak var leaderGroupRestoreTab: PTYTab?

    // Whether teardown() started, used as a reentrancy guard:
    // peerPort.invalidate() synchronously terminates fulfilled peers,
    // and terminate() synchronously posts iTermSessionWillTerminate,
    // whose observer (below) can route right back into teardown()
    // while the first pass is mid-flight. Readable outside this file
    // so deferred callbacks (e.g. the nested-peer back-pointer fan-out
    // in WorkgroupChildSpawning) can refuse to act on a dead instance.
    private(set) var didTeardown = false

    // Non-peer sessions tracked for sessionWillTerminate matching but
    // not owned by us (e.g. peer children of a nested host — the
    // nested peer port already owns the lifecycle, but we want to
    // notice if any of them terminates so we can tear down the
    // workgroup). Stored as ObjectIdentifier so we can compare by
    // reference in the notification handler.
    private var trackedSessionIdentities: Set<ObjectIdentifier> = []

    // Members whose configured URL names user variables, keyed by session.
    // See WorkgroupBrowserURLBinding.
    private var browserURLBindings: [ObjectIdentifier: WorkgroupBrowserURLBinding] = [:]
    // The config uniqueIdentifier of each bound member, keyed like
    // browserURLBindings, which is what WorkgroupBrowserMemory files pages under.
    private var browserURLBindingMemberIDs: [ObjectIdentifier: String] = [:]

    // Nested peer ports for non-peer hosts that themselves host a peer
    // group (e.g. a split whose config declares peer children). Each
    // port needs to be invalidated at teardown, and toolbarItems(for:)
    // consults them when the main port doesn't own the session.
    private var nestedPeerPorts: [iTermWorkgroupPeerPort] = []

    // Read-only view of every peer port in this instance, top-level
    // first then any nested ports in registration order. Callers that
    // need to walk every peer (e.g. to enumerate inactive members)
    // can iterate this without having to know about the nested-port
    // distinction.
    // @objc so iTermController's session-lookup registry pass can walk
    // the ports; it consumes them as the PTYSessionPeerPort base.
    @objc var allPeerPorts: [iTermWorkgroupPeerPort] {
        return [peerPort] + nestedPeerPorts
    }

    // Human-readable workgroup name for user-facing messages, with the
    // same empty-name fallback the Workgroups menu uses.
    @objc var workgroupDisplayName: String {
        return workgroup.name.isEmpty ? String(localized: "Workgroup.Untitled", defaultValue: "Untitled", comment: "Shown in place of the name of a workgroup that has no name") : workgroup.name
    }

    // Every live session teardown would terminate: the main session,
    // every realized peer (main + nested ports), and every non-peer
    // split/tab child. Deduped by identity (the main session and each
    // nested host appear in both a peer port and, for hosts, the
    // non-peer entries) and excludes already-exited sessions. Used to
    // warn the user how much closing one member will take down with it.
    @objc var liveMemberSessions: [PTYSession] {
        var seen = Set<ObjectIdentifier>()
        var result: [PTYSession] = []
        func add(_ session: PTYSession?) {
            guard let session, !session.exited else { return }
            if seen.insert(ObjectIdentifier(session)).inserted {
                result.append(session)
            }
        }
        add(mainSession)
        for port in allPeerPorts {
            for session in port.realizedPeerSessions {
                add(session)
            }
        }
        for entry in nonPeerEntriesByConfigID.values {
            add(entry.session)
        }
        return result
    }

    // The name its config gives a live member, or nil if it has none.
    private func configuredName(of session: PTYSession) -> String? {
        guard let configID = configID(forSession: session),
              let name = config(forConfigID: configID)?.displayName,
              !name.isEmpty else {
            return nil
        }
        return name
    }

    // Live members whose configured name matches `name`, ignoring case.
    // Names should be unique, but workgroups saved before that was enforced
    // may repeat one, so this returns every match.
    func liveMembers(named name: String) -> [PTYSession] {
        return liveMemberSessions.filter { session in
            configuredName(of: session)?.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    // Config IDs of members named `name` that will have a session but don't
    // yet: a peer whose spawn is in flight (its promise is pending), or, in
    // tmux, a split or tab whose pane doesn't exist yet (a tmux peer isn't
    // created until first shown, and its promise stays pending until then).
    // Not one whose spawn failed, and not a local split or tab without a
    // session: those join as they're created, so one that hasn't never will.
    // Nor a peer of a nested group whose host never came up, which has no port.
    func startingMemberIDs(named name: String) -> [String] {
        return workgroup.sessions.compactMap { config in
            let id = config.uniqueIdentifier
            guard config.displayName.caseInsensitiveCompare(name) == .orderedSame,
                  id != workgroup.root?.uniqueIdentifier,
                  liveSession(forConfigID: id) == nil else {
                return nil
            }
            if let port = allPeerPorts.first(where: { $0.ownsIdentifier(id) }) {
                guard let promise = port.promise(forIdentifier: id),
                      !promise.hasValue,
                      promise.maybeError == nil else {
                    return nil
                }
                return id
            }
            return tmuxBinding != nil && config.kind != .peer ? id : nil
        }
    }

    struct MemberVariableResult {
        // Members that got the value now.
        var set = 0
        // Members that refused it.
        var failed = 0
        // Members that will get it when they start.
        var pending = 0
        // Why a browser member would ignore the value, in which case
        // nothing was set or queued.
        var rejection: String?
    }

    // Sets a variable on the members named `name`, for
    // iterm2.set_workgroup_member_variable. Each one that hasn't started yet
    // gets the value when it joins (see applyPendingVariables): an agent
    // may name a member before it exists, and a tmux peer may not exist until
    // the user first shows it. Waiting would hold up the agent, and dropping
    // the value would leave the member blank when it appears.
    // A value a browser member would ignore is refused before anything is
    // set, so the caller isn't told it worked when the page didn't change.
    // `isBrowser` says whether a member that hasn't started will be a
    // browser; a test replaces it.
    func setVariable(_ variable: String,
                     value: Any?,
                     onMembersNamed name: String,
                     isBrowser: (iTermWorkgroupSessionConfig) -> Bool = { $0.resolvedProfileIsBrowser }) -> MemberVariableResult {
        var result = MemberVariableResult()
        let live = liveMembers(named: name)
        let starting = startingMemberIDs(named: name)
        // A live member is judged by the binding it has, if any; one that is
        // starting, by the URL it will be bound to.
        let templates = live.compactMap { browserURLBindings[ObjectIdentifier($0)]?.urlString } +
            starting.compactMap { config(forConfigID: $0) }.filter(isBrowser).map(\.urlString)
        if let rejection = WorkgroupBrowserNavigation.rejection(ofValue: value,
                                                                for: variable,
                                                                urlTemplates: templates) {
            result.rejection = rejection
            return result
        }
        for session in live {
            if session.genericScope.setValue(value, forVariableNamed: variable) {
                result.set += 1
            } else {
                result.failed += 1
            }
        }
        // Also when some matched: another member with the name may still be
        // starting (startingMemberIDs leaves out the live ones).
        for id in starting {
            if pendingVariables[id] == nil {
                forgetPendingVariablesIfSpawnFails(memberID: id)
            }
            var pending = pendingVariables[id] ?? []
            pending.removeAll { $0.name == variable }
            pending.append((name: variable, value: value))
            pendingVariables[id] = pending
            result.pending += 1
        }
        if result.pending > 0 {
            DLog("iTermWorkgroupInstance: \(variable) waits for \(result.pending) member(s) named \(name) to start")
        }
        return result
    }

    // Variables set by name on members that hadn't started, by config ID, in
    // the order they were set. Forgotten if the member's spawn fails, and at
    // teardown, which also covers a tmux member never shown.
    private var pendingVariables = [String: [(name: String, value: Any?)]]()

    private func forgetPendingVariablesIfSpawnFails(memberID id: String) {
        guard let promise = allPeerPorts.first(where: { $0.ownsIdentifier(id) })?.promise(forIdentifier: id) else {
            return
        }
        promise.catchError { [weak self] _ in
            guard let self, self.pendingVariables.removeValue(forKey: id) != nil else {
                return
            }
            RLog("iTermWorkgroupInstance: member \(id) failed to start; dropping the variables set for it")
        }
    }

    // Gives a member that just joined the variables set for it before it
    // existed, all at once if its URL follows them. Returns whether there
    // were any.
    private func applyPendingVariables(to session: PTYSession,
                                       memberID: String,
                                       binding: WorkgroupBrowserURLBinding?) -> Bool {
        guard let pending = pendingVariables.removeValue(forKey: memberID), !pending.isEmpty else {
            return false
        }
        RLog("iTermWorkgroupInstance: member \(memberID) started; setting the \(pending.count) variable(s) set for it earlier")
        func apply() {
            for (name, value) in pending {
                session.genericScope.setValue(value, forVariableNamed: name)
            }
        }
        if let binding {
            binding.changingTogether(apply)
        } else {
            apply()
        }
        return true
    }

    // Distinct configured names of live members, for error messages.
    var liveMemberNames: [String] {
        var seen = Set<String>()
        return liveMemberSessions.compactMap { configuredName(of: $0) }.filter {
            seen.insert($0).inserted
        }
    }

    // Warning text to append to a close confirmation when closing
    // `closingSessions` would tear a workgroup down and take other
    // sessions with it. Any workgroup member's termination drives the
    // whole instance through teardown (see sessionWillTerminate), so if
    // a closing session belongs to a workgroup that has live members
    // beyond the ones already closing, tell the user those will close
    // too. Returns nil when nothing extra would close (e.g. the closing
    // set already covers the whole workgroup, or no member is a
    // workgroup session).
    @objc(closeCascadeWarningForSessions:)
    static func closeCascadeWarning(forSessions sessionsToClose: [PTYSession]) -> String? {
        // A filter or Instant Replay shows a member through a stand-in; closing it closes the member.
        let closingSessions = sessionsToClose.map { $0.live ?? $0 }
        let closingIDs = Set(closingSessions.map { ObjectIdentifier($0) })
        var instancesByID: [ObjectIdentifier: iTermWorkgroupInstance] = [:]
        for session in closingSessions {
            if let instance = session.workgroupInstance {
                instancesByID[ObjectIdentifier(instance)] = instance
            }
        }
        guard !instancesByID.isEmpty else { return nil }
        var names: [String] = []
        var extraCount = 0
        for instance in instancesByID.values {
            let extras = instance.liveMemberSessions.filter {
                !closingIDs.contains(ObjectIdentifier($0))
            }
            guard !extras.isEmpty else { continue }
            extraCount += extras.count
            names.append(instance.workgroupDisplayName)
        }
        guard extraCount > 0 else { return nil }
        if names.count == 1 {
            return String(localized: "Workgroup.ExitOneWorkgroupCloseSessions", defaultValue: "This will also exit the workgroup “\(names[0])” and close \(extraCount) other sessions.", comment: "Confirmation; first placeholder is the workgroup name, second is the number of other sessions that will close")
        }
        return String(localized: "Workgroup.ExitWorkgroupsCloseSessions", defaultValue: "This will also exit \(names.count) workgroups and close \(extraCount) other sessions.", comment: "Confirmation; first placeholder is the number of workgroups, second is the number of other sessions that will close")
    }

    // Workgroup-wide git poller, shared across every gitStatus and
    // changedFileSelector view in every peer group AND every non-peer
    // host. Built once at instance creation if any session in the
    // tree (peer or otherwise) declares an item that needs it; nil
    // otherwise. Owning it here (vs on the main peer port) means
    // workgroups whose only git-aware items live on splits or tabs
    // still get a poller, and updates fan out to all toolbars.
    @objc let gitPoller: iTermGitPoller?

    // Holds onto the leader's PWD/host observers that drive the
    // poller's currentDirectory and enabled state. Normally a
    // CCGitSessionToolbarItem (the gitStatus item) creates one of
    // these and the poller tracks the leader. But a workgroup can
    // have a changedFileSelector without any gitStatus item — in
    // that case nothing else would set up the observer chain, the
    // poller's currentDirectory stays nil, and the selector
    // dropdown is permanently empty. Always holding one here keeps
    // the poller productive whenever it exists.
    private var gitDirectoryTracker: iTermAutoGitString?

    // What WorkgroupGitPollPolicy remembers between ticks: the members on
    // screen at the last tick, the leader's status at the last tick and
    // when it last changed to idle or waiting, and what the last poll was
    // for.
    private var gitPollVisibleMembers = Set<ObjectIdentifier>()
    private var gitPollLeaderState: SessionState?
    private var gitPollLeaderQuietSince: Date?
    private var gitPollLastContext: String?
    // Set by requestFreshGitState so the policy doesn't decline the poll.
    private var gitPollRequested = false
    // When an agent in a member last reported a tool call that may have
    // changed files. See memberReportedTreeChange.
    private var gitPollLastTreeChangeReport: Date?
    // When the leader's own agent last reported a tree change, so its
    // tool calls trigger polls and the policy can slow the working tick.
    // A report from another member says nothing about the leader. Cleared
    // when the leader stops working, so whatever works in it next, which
    // may be another agent or one that doesn't report, has to show that
    // it reports before the tick slows again.
    private var gitPollLeaderLastTreeChangeReport: Date?
    // Whether the poller's state is current enough to launch a diff.
    private var gitStateFreshness = WorkgroupGitStateFreshness()

    // Workgroup-wide git base ref. Single source of truth — every
    // peer port mirrors this via applyGitBase, and every
    // resolvedCommand / resolvedPerFileCommand caller reads it
    // here so per-port copies can't drift. Updated by
    // gitBaseChanged whenever any gitBaseSelector commits.
    @objc fileprivate(set) var currentGitBase: String = CCGitBaseSelectorItem.defaultBase

    // Workgroup-wide model for code-review sessions, read when a review's
    // command is resolved (PTYSession.resolvedCodeReviewCommand), so a
    // change applies to the next review rather than restarting one in
    // progress. Set through applyCodeReviewModel so every model selector
    // stays in sync. Starts at the user's default; restoration replaces it
    // with the saved pick.
    private(set) var currentCodeReviewModel = WorkgroupCodeReviewModelSelectorItem.defaultModelForNewWorkgroups

    init(workgroup: iTermWorkgroup,
         instanceUniqueIdentifier: String,
         mainSession: PTYSession,
         peerPort: iTermWorkgroupPeerPort,
         gitPoller: iTermGitPoller?,
         spawner: WorkgroupSessionSpawner) {
        self.workgroupUniqueIdentifier = workgroup.uniqueIdentifier
        self.instanceUniqueIdentifier = instanceUniqueIdentifier
        self.workgroup = workgroup
        self.mainSession = mainSession
        // The agent usually reports its conversation when it starts, before
        // a trigger enters the workgroup, so take it from the memory's map
        // now: this copy is the one that outlives the map at termination.
        WorkgroupBrowserMemory.shared.jobChanged(forSessionGUID: mainSession.guid,
                                                 to: Self.jobPID(of: mainSession))
        let report = WorkgroupBrowserMemory.shared.report(forSessionGUID: mainSession.guid)
        self.leaderConversationID = report?.conversation
        self.leaderReportJobPID = report?.jobPID
        self.peerPort = peerPort
        self.gitPoller = gitPoller
        self.spawner = spawner
        super.init()
        gitPoller?.delegate = self
        observeLeaderJob(mainSession)
        // When any of our tracked sessions terminates (leader, peer,
        // or non-peer child), exit the workgroup so the leader's
        // workgroupInstance is cleared and re-entering produces a
        // fresh setup. Without this, closing a child pane left the
        // workgroup half-alive — the controller's dict still pointed
        // at this instance, so enter() returned early as a no-op.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionWillTerminate(_:)),
            name: NSNotification.Name.iTermSessionWillTerminate,
            object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc
    private func sessionWillTerminate(_ notification: Notification) {
        guard let session = notification.object as? PTYSession else { return }
        // teardown() synchronously terminates fulfilled peers, and each
        // terminate() synchronously posts this notification. Re-routing
        // into the controller mid-teardown is at best redundant and at
        // worst fires the orphan-recovery diagnostic spuriously: the
        // dict entry is already removed but the leader's back-pointer
        // isn't cleared until teardown ends, which reads exactly like
        // the leader-death case that diagnostic exists to catch.
        guard !didTeardown else { return }
        let isMine: Bool = {
            if mainSession === session { return true }
            if peerPort.contains(session: session) { return true }
            for port in nestedPeerPorts where port.contains(session: session) {
                return true
            }
            // Reference-equality check — non-peer sessions can rotate
            // their GUID across restarts (replaceTerminatedShellWithNewInstance),
            // so a GUID-based contains here would miss a recently-restarted
            // session. The PTYSession object identity stays stable.
            if trackedSessionIdentities.contains(ObjectIdentifier(session)) {
                return true
            }
            return false
        }()
        guard isMine else { return }
        // Bindings are keyed by object identity, which a new session could reuse.
        removeBrowserURLBinding(for: session)
        // isTmuxClient is already false here: terminate() clears it before saying so.
        if let tmuxBinding, tmuxBinding.isConnected, session !== mainSession,
           session.tmuxPaneIfClient != nil,
           let configID = configID(forSession: session),
           let position = tmuxBinding.position(ofConfigID: configID) {
            // A member on a tmux server ends when its pane does. But its pane may have been
            // replaced (a relaunch before tmux 3.8), and then the new pane's session is on its way
            // to take its place. Only a position with no pane on the server means it ended.
            tmuxBinding.positionIsOccupied(position) { [weak self] occupied in
                guard let self, !self.didTeardown else { return }
                if occupied {
                    RLog("iTermWorkgroupInstance: member \(session.guid) ended because its pane was replaced; carrying on")
                    return
                }
                self.exitBecauseMemberTerminated(session)
            }
            return
        }
        exitBecauseMemberTerminated(session)
    }

    private func exitBecauseMemberTerminated(_ session: PTYSession) {
        // Tear down through the controller so the registration is
        // removed first. exit(instance:) is keyed by the stable
        // instanceUniqueIdentifier, so this works no matter which
        // member is terminating or whether the leader still exists.
        let leader = mainSession
        iTermWorkgroupController.instance.exit(instance: self,
                                               becauseSessionTerminated: session)
        // The leader usually survives (e.g. the user closed a child
        // pane); refresh its toolbar so the workgroup items disappear.
        if let leader {
            leader.delegate?.sessionDidChangeDesiredToolbarItems(leader)
        }
    }

    // The toolbar items to show on a specific session's SessionView.
    //
    // For peer-group sessions: each peer has its own ordered list of
    // NSView instances built fresh from its config; the same view
    // objects are retained in the port's per-peer dict across
    // activations, so anything held on a peer's view (e.g. its
    // changed-file selector's last selection) persists across peer
    // swaps. Cross-peer consistency is coordinated externally: every
    // gitStatus / changedFileSelector view reads from a single shared
    // poller, and the active-peer segment on every modeSwitcher is
    // synced on activate.
    //
    // For non-peer sessions (splits/tabs): items were built once when
    // the session was spawned and live in nonPeerToolbarItems.
    @objc
    func toolbarItems(for session: PTYSession) -> [SessionToolbarGenericView] {
        // Peer ports first. A non-peer host that itself runs a peer
        // group (e.g. a split with peer children) is registered
        // BOTH as a non-peer entry (with an empty items list, for
        // teardown tracking) AND as the leader of a nested peer
        // port. Its real toolbar is the port's per-peer list, so
        // the port lookup must win — otherwise the empty items
        // list shadows it and the host's toolbar disappears.
        if let id = peerPort.identifier(for: session) {
            return peerPort.toolbarItems(forPeerID: id)
        }
        for port in nestedPeerPorts {
            if let id = port.identifier(for: session) {
                return port.toolbarItems(forPeerID: id)
            }
        }
        // Leaf non-peer (no peer children). Lookup by reference
        // equality — GUIDs rotate on restart.
        for entry in nonPeerEntriesByConfigID.values where entry.session === session {
            return entry.items
        }
        return []
    }

    // Register a peer port owned by a non-peer host (e.g. a split or
    // tab whose config itself declares peer children). The host
    // session is registered as a non-peer entry (its toolbar comes
    // from the port, so we store an empty items list). The port's
    // own non-leader peers are tracked by reference identity for the
    // sessionWillTerminate observer.
    func registerNestedPeerPort(_ port: iTermWorkgroupPeerPort,
                                hostSession: PTYSession,
                                hostConfig: iTermWorkgroupSessionConfig,
                                peerChildrenPromises: [iTermPromise<PTYSession>]) {
        // Backstop for a teardown that lands while the caller was
        // spawning this port's peers: appending to a dead instance
        // would leak the port (teardown already ran its invalidate
        // loop), and invalidate() is the only thing that terminates a
        // port's born-buried peers. Kill them now instead.
        guard !didTeardown else {
            RLog("iTermWorkgroupInstance.registerNestedPeerPort: instance torn down mid-spawn; invalidating port for \(hostConfig.uniqueIdentifier)")
            port.invalidate()
            // invalidate() deliberately spares the port's leader —
            // which is the host pane, already installed in the window
            // with the (now invalidated) port assigned by the caller.
            // It was never registered anywhere, so no teardown sweep
            // can reach it: unwind the port assignment and close it
            // like any other stray spawn.
            hostSession.peerPort = nil
            closeStraySpawn(hostSession)
            return
        }
        nestedPeerPorts.append(port)
        // Same back-ref as the main port (set in enter) so a peer-
        // side gitBaseSelector inside the nested group can fan out
        // to non-peer entries.
        port.workgroupInstance = self
        // Its toolbars were built showing the default model.
        port.applyCodeReviewModel(currentCodeReviewModel)
        nonPeerOrderedConfigIDs.append(hostConfig.uniqueIdentifier)
        nonPeerEntriesByConfigID[hostConfig.uniqueIdentifier] =
            NonPeerEntry(session: hostSession, items: [])
        trackedSessionIdentities.insert(ObjectIdentifier(hostSession))
        for promise in peerChildrenPromises {
            promise.then { [weak self] peerSession in
                guard let self else { return }
                self.trackedSessionIdentities.insert(ObjectIdentifier(peerSession))
            }
        }
    }

    // Register a freshly-spawned non-peer session (split or tab) with
    // its config-built toolbar items, and wire the workgroup back-
    // pointer so its desiredToolbarItems can find us.
    func registerNonPeer(session: PTYSession,
                        config: iTermWorkgroupSessionConfig) {
        // The sessionWillTerminate observer is live throughout the
        // spawn loop, so a member dying mid-spawn can tear the
        // instance down before the loop finishes; don't point further
        // children at the corpse (same invariant as
        // attachBackPointers).
        guard !didTeardown else {
            RLog("iTermWorkgroupInstance.registerNonPeer: ignoring \(config.uniqueIdentifier); instance already torn down")
            return
        }
        let items = buildNonPeerToolbarItems(for: config)
        nonPeerOrderedConfigIDs.append(config.uniqueIdentifier)
        nonPeerEntriesByConfigID[config.uniqueIdentifier] =
            NonPeerEntry(session: session, items: items)
        trackedSessionIdentities.insert(ObjectIdentifier(session))
        session.workgroupInstance = self
        installBrowserURLBinding(for: session, config: config)
        // Pin the default end action so this member can't auto-close on
        // program exit (fresh spawns are already flagged by the spawner;
        // this also covers the restore/adopt path). See
        // PTYSession.forceDefaultEndAction.
        session.forceDefaultEndAction = true
        // Give the member the name its config assigns so the tab title is
        // recognizable instead of the default shell title (issue 12967:
        // several spawned tabs otherwise all read "-zsh"). This is the
        // shared registration point for both fresh entry and restore, so
        // it also names members of workgroups saved before naming existed.
        // Peers go through the peer port instead and are intentionally left
        // unnamed: their names already show in the peer switcher, so
        // repeating them in the tab titlebar would be redundant.
        applyConfiguredName(config: config, to: session)
        // Refresh the new session's toolbar view to pick up its items.
        session.delegate?.sessionDidChangeDesiredToolbarItems(session)
    }

    /// A split or tab on a tmux server whose pane was replaced (see
    /// TmuxWorkgroupCommands.RelaunchMethod): its new session takes its place, toolbar and all.
    func replaceNonPeer(configID: String, with session: PTYSession) {
        guard !didTeardown,
              let entry = nonPeerEntriesByConfigID[configID],
              entry.session !== session,
              let config = config(forConfigID: configID) else {
            return
        }
        RLog("iTermWorkgroupInstance.replaceNonPeer: \(configID) is now \(session.guid), replacing \(entry.session.guid)")
        trackedSessionIdentities.remove(ObjectIdentifier(entry.session))
        removeBrowserURLBinding(for: entry.session)
        nonPeerEntriesByConfigID[configID] = NonPeerEntry(session: session, items: entry.items)
        trackedSessionIdentities.insert(ObjectIdentifier(session))
        session.workgroupInstance = self
        installBrowserURLBinding(for: session, config: config)
        session.forceDefaultEndAction = true
        applyConfiguredName(config: config, to: session)
        session.delegate?.sessionDidChangeDesiredToolbarItems(session)
    }

    // Route through the window controller's rename path (the same one the
    // Edit Session menu uses), so the name is a durable KEY_NAME override
    // that survives the async launch's name reset, profile syncs, and
    // terminal title escapes. Resolving the window controller from the
    // session's delegate means synthetic test sessions (no window) no-op,
    // exactly like the tab-grouping seam.
    private func applyConfiguredName(config: iTermWorkgroupSessionConfig,
                                     to session: PTYSession) {
        let name = config.displayName
        guard !name.isEmpty else { return }
        guard let windowController =
                session.delegate?.realParentWindow() as? PseudoTerminal else {
            return
        }
        windowController.setName(name, for: session)
        // Setting KEY_NAME isn't enough on its own: if the profile's title
        // shows only the job/process (a common setup), the assigned name is
        // computed but never rendered. Turn on the session-name title
        // component the same way a trigger-set title does, so the workgroup
        // name actually appears in the tab bar.
        session.enableNameTitleComponentIfPossible()
    }

    // Snapshot the leader's tab-title profile keys before entry renames it,
    // so teardown can put the user's pre-workgroup session back. Captures
    // only the keys actually present on the session; a key absent here was
    // never set, so it is left out of the restore (nothing to put back, and
    // the change we make to it goes away when we clear the whole override).
    // Skips synthetic test sessions (no real profile), same as the rename.
    private func captureLeaderTitleState(_ session: PTYSession) {
        guard session.delegate?.realParentWindow() is PseudoTerminal else { return }
        var values: [AnyHashable: Any] = [:]
        if let profile = session.profile {
            for (key, value) in SubstitutedProfileName.nameValues(in: profile) {
                values[key] = value
            }
            if let currentComponents = profile[KEY_TITLE_COMPONENTS] {
                values[KEY_TITLE_COMPONENTS] = currentComponents
            }
        }
        leaderTitleRestoreValues = values.isEmpty ? nil : values
    }

    // Put the leader's tab title back the way it was before entry (see
    // captureLeaderTitleState). Called from teardown. No-op unless the
    // leader survives: if the leader itself terminated, it is going away
    // and there is nothing to restore.
    private func restoreLeaderTitleState(terminating terminatingSession: PTYSession?) {
        defer { leaderTitleRestoreValues = nil }
        guard let restore = leaderTitleRestoreValues,
              let session = mainSession,
              session !== terminatingSession,
              !session.exited else {
            return
        }
        session.setSessionSpecificProfileValues(restore)
    }

    // Snapshot the leader tab's group membership before entry groups it, so
    // teardown can revert it. Skips synthetic test sessions (no window), same
    // as the rename and the grouping itself.
    private func captureLeaderGroupState() {
        guard let session = mainSession,
              let windowController =
                session.delegate?.realParentWindow() as? PseudoTerminal,
              let tab = windowController.tab(for: session) else {
            return
        }
        leaderGroupRestoreSnapshot = windowController.tabGroupSnapshot(for: tab)
        leaderGroupRestoreTab = tab
    }

    // Drop the snapshot if entry grouping was a no-op (e.g. a splits-only or
    // peers-only workgroup adds no new tab, so groupTabs' <2-distinct-tabs guard
    // leaves the leader's group untouched). Without this, teardown would
    // "restore" the leader's original group and clobber any rename/recolor/
    // collapse/pin the user made to it while the workgroup was open. Called
    // right after groupTabs; compares the leader tab's group id to the snapshot.
    private func discardLeaderGroupSnapshotIfGroupingWasNoOp() {
        guard let snapshot = leaderGroupRestoreSnapshot,
              let tab = leaderGroupRestoreTab,
              let windowController = tab.realParentWindow() as? PseudoTerminal else {
            leaderGroupRestoreSnapshot = nil
            leaderGroupRestoreTab = nil
            return
        }
        // Ask the window controller (which owns the snapshot's shape) whether the
        // leader's group is unchanged. If so, grouping didn't touch it and there
        // is nothing to revert; keeping the snapshot would let teardown clobber
        // any edits the user later made to that group.
        if windowController.tabGroupSnapshot(snapshot, describesCurrentGroupOf: tab) {
            leaderGroupRestoreSnapshot = nil
            leaderGroupRestoreTab = nil
        }
    }

    private func buildNonPeerToolbarItems(for config: iTermWorkgroupSessionConfig) -> [SessionToolbarGenericView] {
        let context = WorkgroupToolbarContext(
            peerPort: nil,
            gitPoller: gitPoller,
            scope: mainSession?.genericScope ?? iTermVariableScope(),
            peerGroupMembers: [],
            activePeerIdentifier: "",
            navigationDelegate: self,
            diffSelectorDelegate: self,
            gitBaseSelectorDelegate: self,
            displayName: config.displayName,
            codeReviewModelSelectorDelegate: self,
            codeReviewModel: currentCodeReviewModel)
        // modeSwitcher only makes sense in a peer group; strip it
        // before injection so .name lands at index 0 on non-peers.
        let configured = config.toolbarItems.filter {
            if case .modeSwitcher = $0 { return false }
            return true
        }
        let augmented = WorkgroupToolbarBuilder.injectAutoItems(into: configured)
        var built: [SessionToolbarGenericView] = []
        for item in augmented {
            if let view = WorkgroupToolbarBuilder.build(
                item: item,
                context: context,
                ownerPeerID: config.uniqueIdentifier) {
                built.append(view)
            }
        }
        return built
    }

    // Activate a peer by ⌥⇧⌘digit shortcut, scoped to whichever peer
    // port owns `session`. Returns true if a peer was activated.
    // Hooked from iTermApplication.handleKeypressInTerminalWindow:
    // — only fires when the active session belongs to a workgroup
    // peer group.
    @objc
    @discardableResult
    func activatePeer(byShortcutDigit digit: Int,
                      fromSession session: PTYSession) -> Bool {
        let owningPort: iTermWorkgroupPeerPort?
        if peerPort.contains(session: session) {
            owningPort = peerPort
        } else {
            owningPort = nestedPeerPorts.first { $0.contains(session: session) }
        }
        guard let owningPort else { return false }
        return owningPort.activatePeer(byShortcutDigit: digit)
    }

    // Walk every session in the workgroup config and pair each with its
    // live PTYSession (when one exists). Returns triples sufficient for
    // the cockpit orchestrator to describe the workgroup to the LLM:
    //   - roleID:      the workgroup-config UUID for this session slot
    //   - displayName: the human-readable role name
    //   - session:     the live PTYSession (peer, nested peer, or
    //                  non-peer host); nil if the session hasn't been
    //                  realized yet or has already terminated
    struct ResolvedMember {
        let roleID: String
        let displayName: String
        let session: PTYSession?
    }

    // Leaf non-peer (split/tab) children paired with their config UUID,
    // in spawn order. Excludes nested-peer-port hosts (those have a
    // non-nil peerPort and encode themselves as their own peer-group
    // anchor at save time). Used by the restoration encoder to record
    // which split/tab children to re-find by GUID and re-wire on
    // relaunch.
    var leafNonPeerChildren: [(configID: String, session: PTYSession)] {
        return nonPeerOrderedConfigIDs.compactMap { id in
            guard let entry = nonPeerEntriesByConfigID[id] else { return nil }
            guard entry.session.peerPort == nil else { return nil }
            return (id, entry.session)
        }
    }

    // Every non-peer (split or tab) session spawned at entry, in spawn
    // order. Splits share their parent's tab; tabs get their own. Used by
    // enter() to gather the entry-time tabs into one tab group.
    var nonPeerSessions: [PTYSession] {
        return nonPeerOrderedConfigIDs.compactMap {
            nonPeerEntriesByConfigID[$0]?.session
        }
    }

    func resolvedMembers() -> [ResolvedMember] {
        return workgroup.sessions.map { config in
            ResolvedMember(
                roleID: config.uniqueIdentifier,
                displayName: config.displayName,
                session: liveSession(forConfigID: config.uniqueIdentifier))
        }
    }

    // Look up the live PTY session for a workgroup config UUID. Used
    // by toolbar callbacks (button taps, file picks) that come in
    // tagged with the config UUID; resolves it to whatever live
    // session that config currently corresponds to (peer in main
    // port, peer in a nested port, or non-peer host).
    func liveSession(forConfigID configID: String) -> PTYSession? {
        if let s = peerPort.session(forIdentifier: configID) { return s }
        for port in nestedPeerPorts {
            if let s = port.session(forIdentifier: configID) { return s }
        }
        return nonPeerEntriesByConfigID[configID]?.session
    }

    fileprivate func config(forConfigID configID: String) -> iTermWorkgroupSessionConfig? {
        return workgroup.sessions.first(where: {
            $0.uniqueIdentifier == configID
        })
    }

    // Configs of every code-review-mode session in the workgroup.
    private var codeReviewSessionConfigs: [iTermWorkgroupSessionConfig] {
        return workgroup.sessions.filter { $0.mode == .codeReview }
    }

    // Run a code review on the workgroup's sole code-review session, if there
    // is exactly one. Called by the main session's auto-request-review toggle
    // when the main session goes idle. Returns true if a review was started.
    // No-op (returns false) when there isn't exactly one review session or it
    // isn't live, which mirrors the toggle's disabled state.
    @discardableResult
    func requestCodeReviewFromSoleReviewSession() -> Bool {
        let reviews = codeReviewSessionConfigs
        guard reviews.count == 1,
              let session = liveSession(forConfigID: reviews[0].uniqueIdentifier) else {
            return false
        }
        guard session.autoRequestCodeReview() else { return false }
        // Switch the peer switcher to the code-review session so focus follows
        // the active side within the shared pane. This only swaps the peer view
        // in (visible when that tab is already frontmost); it deliberately does
        // NOT order the window front, activate the app, or change the selected
        // tab, so the auto-request doesn't yank the user's window/tab focus away
        // from whatever they're doing. For the same reason it doesn't switch
        // while a filter, Instant Replay, or a screenshot is showing.
        session.revealAsPeerAutomatically()
        return true
    }

    // Tear down peers, terminate non-peer children, and release
    // references. Leaves the main session in a clean state so a later
    // enter() can install a fresh port — PTYSession.set(peerPort:)
    // asserts the previous port is gone.
    @objc
    // `terminatingSession`, when non-nil, is the member whose
    // iTermSessionWillTerminate drove this teardown. It's used to leave
    // the leader-restore below alone for the peer group whose own pane
    // is the one going away (see restoreMainLeaderToPaneIfNeeded).
    func teardown(becauseSessionTerminated terminatingSession: PTYSession? = nil) {
        if didTeardown {
            RLog("iTermWorkgroupInstance.teardown: reentered for instance=\(instanceUniqueIdentifier); ignoring")
            return
        }
        didTeardown = true
        pendingVariables.removeAll()
        // The scope holds references weakly; invalidate() would report a change.
        leaderJobReference?.onChangeBlock = nil
        leaderJobReference = nil
        RLog("iTermWorkgroupInstance.teardown: workgroup=\(workgroupUniqueIdentifier) instance=\(instanceUniqueIdentifier) mainSession=\((mainSession?.guid).d) peerPort members=[\(peerPort.membersDebugDescription)] nestedPorts=\(nestedPeerPorts.count) nonPeerConfigIDs=\(nonPeerOrderedConfigIDs)")
        // Do this before invalidate() terminates the non-leader peers:
        // if the shared pane is currently showing a doomed non-leader
        // peer, swap the surviving leader back in so the tab isn't left
        // rendering a terminated peer's empty view (issue 12967).
        restoreMainLeaderToPaneIfNeeded(terminating: terminatingSession)
        // Captured before invalidate() empties the ports. Their
        // back-pointers are cleared at the end of teardown so a peer
        // that outlives the workgroup (terminated peers aren't
        // deallocated synchronously) can't keep pointing at a
        // torn-down instance.
        let peerSessions = allPeerPorts.flatMap { $0.realizedPeerSessions }
        let keepPeersInTabs = Self.keepsPeersInTabsOnTeardown(hasTmuxBinding: tmuxBinding != nil)
        peerPort.invalidate(keepingPeersInTabs: keepPeersInTabs)
        for port in nestedPeerPorts {
            port.invalidate(keepingPeersInTabs: keepPeersInTabs)
        }
        nestedPeerPorts.removeAll()
        for configID in nonPeerOrderedConfigIDs {
            guard let entry = nonPeerEntriesByConfigID[configID] else { continue }
            entry.session.workgroupInstance = nil
            entry.session.peerPort = nil
            // A member on a tmux server stays (see below), even one that ended, as at a detach:
            // it is an ordinary pane now, with no workgroup toolbar (QA finding F-831).
            if tmuxBinding != nil, let delegate = entry.session.delegate {
                delegate.sessionDidChangeDesiredToolbarItems(entry.session)
            }
            // Skip sessions that have already exited.
            // iTermSessionWillTerminate fires before `exited` is set,
            // so this guard does NOT skip the session that triggered
            // teardown — only ones that exited earlier.
            guard !entry.session.exited else { continue }
            // A member in a tmux tab is a pane on the server. Closing its
            // session would kill the pane even when only this Mac's
            // session is going away (a hidden window). The server side is
            // handled below, from what tmux reports; the session stays an
            // ordinary pane until then.
            guard tmuxBinding == nil else { continue }
            // Defer the actual close to the next runloop. Reason:
            // when teardown is triggered by the leader's
            // iTermSessionWillTerminate notification, the leader is
            // still mid-terminate — its view hasn't been removed
            // from the tab yet. PseudoTerminal.closeSession only
            // closes the tab when sessions.count == 1, and at this
            // moment the count is 2 (the leader plus our child).
            // Dispatching to the next runloop tick lets the leader's
            // removeSession complete first, so when our close runs
            // the child is the only session left and the tab/window
            // closes naturally.
            Self.deferredClose(entry.session)
        }
        nonPeerOrderedConfigIDs.removeAll()
        nonPeerEntriesByConfigID.removeAll()
        trackedSessionIdentities.removeAll()
        for binding in browserURLBindings.values {
            binding.invalidate()
        }
        browserURLBindings.removeAll()
        browserURLBindingMemberIDs.removeAll()
        if let tmuxBinding, !tmuxInstanceEndedElsewhere {
            // isTmuxClient is already false for a terminating session (terminate() clears it
            // before saying so), so it is recognized by the pane it showed.
            if let terminatingSession, let paneID = terminatingSession.tmuxPaneIfClient {
                tmuxBinding.removeFromServerIfPaneIsGone(paneID)
            } else if terminatingSession == nil {
                // Exit Workgroup.
                tmuxBinding.removeFromServer()
            }
        }
        for session in peerSessions {
            session.workgroupInstance = nil
            // Also drop the (weak) port reference: set(peerPort:)
            // asserts the old port is gone, and a surviving peer that
            // is later joined to a new port could trip it while a
            // lingering reference keeps the invalidated port alive.
            session.peerPort = nil
            // A peer kept in its tab (keepsPeersInTabsOnTeardown) is an
            // ordinary pane now, with no workgroup toolbar.
            if keepPeersInTabs, let delegate = session.delegate {
                delegate.sessionDidChangeDesiredToolbarItems(session)
            }
        }
        // Put the leader's tab title back to its pre-workgroup state. The
        // spawned tabs are closed above, so only the surviving leader needs
        // reverting.
        restoreLeaderTitleState(terminating: terminatingSession)

        // Revert the entry tab's group membership (rejoin its prior group, or
        // clear the workgroup group so no one-member chip is left). Deferred so
        // it lands after the spawned tabs' deferredClose above have removed
        // them: reverting on a clean tab set avoids a transient mixed-group
        // state. Keyed on the TAB, not the session: the group lives on the tab,
        // which can outlive the leader session that drove teardown (it may host
        // another split). Captured weakly so a tab that fully closed with its
        // session is simply skipped, and the block runs regardless of this
        // instance's lifetime.
        let groupSnapshot = leaderGroupRestoreSnapshot
        let groupTab = leaderGroupRestoreTab
        leaderGroupRestoreSnapshot = nil
        leaderGroupRestoreTab = nil
        if let groupSnapshot, groupTab != nil {
            DispatchQueue.main.async { [weak groupTab] in
                guard let groupTab,
                      let windowController =
                        groupTab.realParentWindow() as? PseudoTerminal else {
                    return
                }
                windowController.restoreTabGroupSnapshot(groupSnapshot,
                                                         for: groupTab)
            }
        }

        mainSession?.workgroupInstance = nil
        mainSession?.peerPort = nil
    }

    /// Whether ending the instance leaves its peers that are in tabs where they are, rather than
    /// closing them. On a tmux server, tmux is the source of truth for members, as for its
    /// non-peer members (see teardown): ending the instance there swaps the leader back in through
    /// tmux and kills the members' panes, and tabs follow tmux's layout. Closing the peers in view
    /// here as well could empty the leader's tab before its pane came back to it, and closing a
    /// tmux tab's last session hides its window (QA finding F-614). After a detach or a lost
    /// connection, the tmux windows outlive the connection, so a peer in view stays in its window
    /// like any other pane (QA finding F-652).
    static func keepsPeersInTabsOnTeardown(hasTmuxBinding: Bool) -> Bool {
        return hasTmuxBinding
    }

    // The main peer group shares a single tab pane among the leader
    // (the main session) and its peers; only the active member's view
    // occupies the pane at a time, the rest are buried. teardown()
    // terminates every non-leader peer via peerPort.invalidate(). If a
    // non-leader peer happened to be the one showing in the pane, that
    // terminated peer's empty view would be left in the tab — the
    // blank-pane symptom in issue 12967, reachable both by closing a
    // sibling tab (any member's termination drives the whole workgroup
    // through teardown) and by "Exit Workgroup" while a peer is shown.
    //
    // The leader (main session) always survives teardown, so swap it
    // back into the shared pane before the peers are terminated. Uses
    // the peer-swap-only reveal so we don't yank the user's window, tab,
    // or app focus; it no-ops when the leader is already the active
    // member.
    //
    // `terminating` is the member whose termination drove teardown (nil
    // for the graceful "Exit Workgroup" path). When it's the pane's
    // active member, that pane's own tab is the one closing — there is
    // no surviving tab to restore the leader into, and revealing it into
    // a closing tab would be wrong — so leave it alone.
    //
    // Only the main peer group needs this: nested peer ports' hosts are
    // themselves torn down (defer-closed as non-peer entries) with the
    // group, so their panes go away rather than lingering blank.
    private func restoreMainLeaderToPaneIfNeeded(terminating: PTYSession?) {
        guard let leaderSession = peerPort.leaderSession,
              !leaderSession.exited,
              peerPort.activeSession !== leaderSession,
              peerPort.activeSession !== terminating else {
            return
        }
        RLog("iTermWorkgroupInstance.restoreMainLeaderToPaneIfNeeded: swapping leader \(leaderSession.guid) back into the shared pane before invalidating peers")
        leaderSession.revealAsPeerWithoutActivatingWindow()
    }

    // MARK: - Entry

    // The marker that distinguishes a workgroup instance ID from a
    // session GUID (both are otherwise bare UUIDs) everywhere the ID
    // travels: logs, saved arrangements, and @-mentions. Shared with OrchestrationMentionRenderer's parsing
    // and reconstruction so the mint and the parsers can't diverge.
    static let instanceIDPrefix = "wg-"

    // Mints a fresh per-entry instance ID. Every site that needs a
    // new one (fresh entry, the restore-descriptor fallback, the
    // adopt-collision rename) must mint through here so the format
    // can't silently diverge between them.
    static func mintInstanceUniqueIdentifier() -> String {
        return instanceIDPrefix + UUID().uuidString
    }

    // Build a workgroup instance on the given main session. Tests can
    // pass a fake spawner; production callers should use the default.
    static func enter(workgroup: iTermWorkgroup,
                      on mainSession: PTYSession,
                      spawner: WorkgroupSessionSpawner = DefaultWorkgroupSessionSpawner()) -> iTermWorkgroupInstance? {
        guard let root = workgroup.root else { return nil }

        // Per-entry ID for the instance assembled below.
        let instanceUniqueIdentifier = mintInstanceUniqueIdentifier()

        // Peer-group members = the root + its peer children.
        let peerChildren = workgroup.sessions.filter { s in
            guard s.parentID == root.uniqueIdentifier else { return false }
            if case .peer = s.kind { return true }
            return false
        }
        let peerConfigs: [iTermWorkgroupSessionConfig] = [root] + peerChildren

        // Seed `gitBase` on the leader scope before any spawn so
        // codeReview swifty-string evaluation and downstream
        // consumers (status bar, triggers) see the default value.
        // The peer port re-affirms this on init for safety.
        mainSession.genericScope.setValue(
            CCGitBaseSelectorItem.defaultBase,
            forVariableNamed: "gitBase")

        // Build promises for each peer session. The leader (root) is
        // the already-existing main session; other peers are launched
        // anew via the spawner. Each peer's command is pre-substituted
        // for `\(gitBase)` so the non-swifty spawn path doesn't ship
        // a literal backslash-paren to the shell.
        // A leader in a tmux Integration tab keeps the instance on the
        // tmux server, and its peers are tmux panes parked in hidden
        // windows: their promises are fulfilled when tmux reports them.
        let tmuxBinding = TmuxWorkgroupBinding(leader: mainSession,
                                               workgroup: workgroup,
                                               instanceID: instanceUniqueIdentifier,
                                               gitBase: CCGitBaseSelectorItem.defaultBase,
                                               codeReviewModel: WorkgroupCodeReviewModelSelectorItem.defaultModelForNewWorkgroups)
        var peers: [String: iTermPromise<PTYSession>] = [:]
        peers[root.uniqueIdentifier] = iTermPromise<PTYSession>(value: mainSession)
        for peer in peerChildren {
            if let tmuxBinding {
                peers[peer.uniqueIdentifier] = tmuxBinding.peerPromise(for: peer.uniqueIdentifier)
                continue
            }
            // .diff peers resolve gitBase at fire time so a gitBase
            // change while the deferred launch is pending propagates
            // without rebuilding the closure. Pass the unsubstituted
            // config through to the spawner for .diff; substitute as
            // before for other modes.
            let configToSpawn = peer.mode == .diff
                ? peer
                : peer.substitutingGitBase(CCGitBaseSelectorItem.defaultBase)
            peers[peer.uniqueIdentifier] =
                spawner.spawnPeer(parent: mainSession,
                                  config: configToSpawn)
        }
        if peers.values.contains(where: { $0.maybeError != nil }) {
            // Peers of a leader on a host that can't be reached again from this Mac are refused.
            // Say why now, or clicking one would seem to do nothing.
            _ = MainActor.assumeIsolated { mainSession.refusesWorkgroupPeerBecauseHostIsUnreachable() }
        }

        let instance = assemble(workgroup: workgroup,
                                mainSession: mainSession,
                                instanceUniqueIdentifier: instanceUniqueIdentifier,
                                peers: peers,
                                peerConfigs: peerConfigs,
                                activeSessionIdentifier: root.uniqueIdentifier,
                                gitBase: CCGitBaseSelectorItem.defaultBase,
                                spawner: spawner)

        // A leader in a tmux Integration tab: publish the instance on the
        // server before creating members there, so the record exists
        // before any member's tag.
        if let tmuxBinding {
            instance.wireTmux(tmuxBinding)
            tmuxBinding.publish(leaderPaneID: Int(mainSession.tmuxPane))
            tmuxBinding.createPeers(peerChildren, gitBase: CCGitBaseSelectorItem.defaultBase)
        }

        // Recursively spawn split-pane and tab children. Each non-peer
        // session that lands is used as the parent for its own children
        // — arbitrary depth works because splitVertically/addSession
        // are synchronous and leave the new session fully installed in
        // the view hierarchy before spawnNonPeerChildren(of:) returns.
        // Peer-group children of a non-peer host are handled separately
        // inside spawnSplit/spawnTab via registerNonPeerOrPeerGroupHost.
        instance.spawnNonPeerChildren(of: mainSession,
                                      parentConfigID: root.uniqueIdentifier)

        // Gather the initial tab plus every tab the workgroup just spawned
        // into one tab group, so a multi-tab workgroup reads as a unit. The
        // spawner no-ops when only splits/peers were added (a single tab) or
        // in tests (synthetic sessions with no real tabs). If the initial tab
        // already belonged to a group, this moves it into the new one. Skip
        // when the instance tore down mid-spawn: its children are being
        // closed, so there is nothing coherent to group.
        if !instance.didTeardown {
            // Snapshot the entry tab's group membership BEFORE grouping
            // overwrites it, so exit can put it back (rejoin its prior group,
            // or clear the workgroup group so no one-member chip is left).
            instance.captureLeaderGroupState()
            spawner.groupTabs(containing: [mainSession] + instance.nonPeerSessions,
                              name: instance.workgroupDisplayName)
            // If grouping was a no-op (no new tab was added), drop the snapshot
            // so teardown doesn't revert a group the workgroup never changed.
            instance.discardLeaderGroupSnapshotIfGroupingWasNoOp()
        }

        // Name the entry tab, snapshotting its pre-workgroup title so exit
        // can revert it.
        instance.nameLeader(root: root, captureForRevert: true)

        return instance
    }

    // Shared construction tail for both enter() (fresh spawn) and
    // adopt() (restore). Builds the workgroup-wide git poller, the peer
    // port, the instance, wires the poller to the leader's PWD, and
    // propagates the workgroupInstance back-pointer to every realized
    // peer. Does NOT spawn or register non-peer children — the caller
    // does that (enter spawns; adopt adopts). `activeSessionIdentifier`
    // is the root for fresh entry but may be a non-leader peer when
    // restoring a workgroup the user had switched away from.
    private static func assemble(workgroup: iTermWorkgroup,
                                 mainSession: PTYSession,
                                 instanceUniqueIdentifier: String,
                                 peers: [String: iTermPromise<PTYSession>],
                                 peerConfigs: [iTermWorkgroupSessionConfig],
                                 activeSessionIdentifier: String,
                                 gitBase: String,
                                 spawner: WorkgroupSessionSpawner) -> iTermWorkgroupInstance {
        guard let root = workgroup.root else {
            it_fatalError("assemble called for a workgroup with no root")
        }
        // Workgroup-wide poller built up front (rather than inside the
        // peer port) so non-peer toolbars can share it. Built only if
        // any session in the WHOLE tree (peer or otherwise) needs git
        // status / changed-file lookup. The closure captures the
        // about-to-be-created instance via a weak local set after
        // construction, avoiding a strong cycle through the poller's
        // update handler.
        let needsPoller = workgroup.sessions.contains { s in
            // .diff mode gates its launch on the poller's fileStatuses,
            // so the workgroup must own one whether or not any toolbar
            // item independently asks for it.
            if s.mode == .diff { return true }
            return s.toolbarItems.contains(where: { $0.needsGitPoller })
        }
        weak var instanceForPoller: iTermWorkgroupInstance?
        let poller: iTermGitPoller? = needsPoller
            ? iTermGitPoller(cadence: 2) {
                instanceForPoller?.gitPollerDidUpdate()
            }
            : nil
        poller?.includeDiffStats = true

        // Workgroup-wide code-review session count, used to enable the main
        // session's auto-request-review toggle only when there's exactly one
        // unambiguous review target.
        let codeReviewSessionCount = workgroup.sessions.filter {
            $0.mode == .codeReview
        }.count

        let port = iTermWorkgroupPeerPort(
            peers: peers,
            peerConfigs: peerConfigs,
            activeSessionIdentifier: activeSessionIdentifier,
            leaderIdentifier: root.uniqueIdentifier,
            leaderScope: mainSession.genericScope,
            gitPoller: poller,
            codeReviewSessionCount: codeReviewSessionCount)

        mainSession.peerPort = port

        let instance = iTermWorkgroupInstance(workgroup: workgroup,
                                              instanceUniqueIdentifier: instanceUniqueIdentifier,
                                              mainSession: mainSession,
                                              peerPort: port,
                                              gitPoller: poller,
                                              spawner: spawner)
        instanceForPoller = instance
        // Back-pointer so a peer-side gitBaseSelector change can
        // fan out to non-peer entries' diff selectors via
        // propagateGitBaseToNonPeerSelectors.
        port.workgroupInstance = instance

        // Wire the poller to the leader's PWD so it polls a real
        // directory regardless of whether a gitStatus item exists.
        if let poller {
            let maker = iTermGitStringMaker(scope: mainSession.genericScope,
                                            gitPoller: poller)
            instance.gitDirectoryTracker =
                iTermAutoGitString(stringMaker: maker)
            // Best-effort attempt to compress the "waiting for changes"
            // overlay flash on entry into a dirty tree. iTermGitPoller.bump
            // just calls -poll directly: it doesn't go through a rate
            // limiter, and -poll early-returns when currentDirectory is
            // empty. iTermGitStringMaker.init has just pushed the
            // leader's PWD into the poller, so the bump succeeds when
            // the leader's shell has already published its PWD by entry
            // time (typical for user-driven "Enter Workgroup" on a
            // long-running session). When the workgroup is entered via
            // a trigger the moment the shell starts (the Claude Code
            // flow), PWD hasn't been published yet, the bump no-ops on
            // the empty-directory guard, and the first useful poll is
            // the one iTermGitPoller.setCurrentDirectory triggers when
            // the PWD finally arrives. We accept the overlay flash in
            // that case; nothing here is harmful, just not always
            // productive.
            poller.bump()
        }

        // Adopt the saved/seed gitBase as the workgroup-wide value. For
        // fresh entry this is the default; for restore it's whatever the
        // user last committed. applyGitBase syncs the port's cache,
        // leaderScope, and any gitBaseSelector views; the poller is told
        // to compute fileStatuses against the same ref.
        instance.currentGitBase = gitBase
        port.applyGitBase(gitBase)
        poller?.gitBase =
            (gitBase == CCGitBaseSelectorItem.defaultBase) ? nil : gitBase

        // Propagate workgroupInstance to every peer (not just the
        // main); see attachBackPointers for why and for the lifetime
        // guard.
        instance.attachBackPointers(toEach: Array(peers.values))

        return instance
    }

    // Name the entry (root/leader) session from its config so the initial
    // tab shows the workgroup's root name too, matching the spawned split
    // and tab tabs (issue 12967: the original tab kept its default title
    // while the new tabs were named). Only the leader is named; the peer
    // CHILDREN stay unnamed because their names already live in the peer
    // switcher.
    //
    // `captureForRevert` snapshots the leader's pre-rename title so teardown
    // can put it back. enter() passes true (the leader is the user's
    // pre-existing session and its current title IS the pre-workgroup one).
    // adopt() passes false: after a relaunch the leader has already been
    // restored WITH the workgroup name baked into its saved profile, so its
    // current title is not the original and must not be captured as such.
    private func nameLeader(root: iTermWorkgroupSessionConfig,
                            captureForRevert: Bool) {
        // A non-peer child can terminate synchronously during
        // spawnNonPeerChildren and drive teardown() before enter()/adopt()
        // reach this call. teardown() already ran its one-shot
        // restoreLeaderTitleState() (a no-op then, since nothing was
        // captured yet) and set the reentrancy guard, so renaming the leader
        // now would stick permanently with no exit to revert it. Same
        // didTeardown guard as registerNonPeer.
        guard !didTeardown else {
            RLog("iTermWorkgroupInstance.nameLeader: skipping; instance already torn down")
            return
        }
        guard let mainSession else { return }
        if captureForRevert && !root.displayName.isEmpty {
            captureLeaderTitleState(mainSession)
        }
        applyConfiguredName(config: root, to: mainSession)
    }

    // MARK: - Restore (adopt)

    // Rebuild a workgroup instance from sessions that have ALREADY been
    // restored from a saved arrangement, instead of spawning fresh ones.
    // Used by WorkgroupRestorationCoordinator after app relaunch.
    //
    //   - mainSession: the leader (root) session. May be buried if the
    //     user had switched to a non-leader peer at save time.
    //   - activeIdentifier: the config UUID of the member that is visible
    //     in its split pane (the one window restoration brought back in
    //     the tab). Equals root for a leader-active workgroup.
    //   - peerSessionsByConfigID: the reconstructed (reattached) peer
    //     members keyed by config UUID, EXCLUDING the root. A peer config
    //     with NO entry here is spawned fresh via `spawner` (same path as
    //     enter()), which is how a not-yet-started deferred peer comes
    //     back with its Code Review / Diff overlay rather than as a stray
    //     reattached shell.
    //   - nonPeerSessionsByConfigID: already-restored split/tab children
    //     keyed by config UUID, re-found in their tabs by GUID.
    //
    // Adopted peers are wired in place (no bury, content already on
    // screen); missing/not-started peers are spawned fresh.
    static func adopt(workgroup: iTermWorkgroup,
                      leader mainSession: PTYSession,
                      instanceUniqueIdentifier: String,
                      activeIdentifier: String,
                      gitBase: String,
                      peerSessionsByConfigID: [String: PTYSession],
                      nonPeerSessionsByConfigID: [String: PTYSession],
                      tmuxBinding: TmuxWorkgroupBinding? = nil,
                      nestedActiveIdentifiers: [String: String] = [:],
                      spawner: WorkgroupSessionSpawner = DefaultWorkgroupSessionSpawner()) -> iTermWorkgroupInstance? {
        guard let root = workgroup.root else { return nil }

        let peerChildren = workgroup.sessions.filter { s in
            guard s.parentID == root.uniqueIdentifier else { return false }
            if case .peer = s.kind { return true }
            return false
        }
        // All configured peers participate: adopted ones use their
        // restored session; the rest are spawned fresh. Including every
        // peer (not just the restored ones) keeps the mode switcher and
        // peer-switch shortcuts complete, matching enter().
        let peerConfigs: [iTermWorkgroupSessionConfig] = [root] + peerChildren

        // The live, in-window session to parent fresh spawns on. The
        // leader may be buried, so spawn relative to the anchor (the
        // visible member that window restoration brought back).
        let anchorSession =
            (activeIdentifier == root.uniqueIdentifier)
            ? mainSession
            : (peerSessionsByConfigID[activeIdentifier] ?? mainSession)

        var peers: [String: iTermPromise<PTYSession>] = [:]
        peers[root.uniqueIdentifier] = iTermPromise<PTYSession>(value: mainSession)
        for peer in peerChildren {
            let restored = peerSessionsByConfigID[peer.uniqueIdentifier]
            if let session = restored,
               session.workgroupInstance == nil,
               session.peerPort == nil {
                // Adopt the reattached session and restore its mode tag
                // (not persisted on the session arrangement) so reload /
                // toolbar behavior matches a live workgroup.
                session.workgroupSessionMode = peer.mode
                // Re-pin the default end action; like the mode tag it's
                // not persisted on the arrangement, so a restored peer
                // would otherwise fall back to its profile's Close and
                // auto-close on program exit. See PTYSession.forceDefaultEndAction.
                session.forceDefaultEndAction = true
                // Restore the raw command template too: reload of a
                // code-review peer keys off codeReviewRawCommand to
                // re-present the prompt overlay (see
                // workgroupNavigationDidTapReload). Without this a
                // restored peer falls through to a plain restart that
                // silently reruns the last prompt with no panel. Mirrors
                // the anchor path in WorkgroupRestorationCoordinator.
                if peer.mode == .codeReview {
                    session.codeReviewRawCommand = peer.command
                }
                peers[peer.uniqueIdentifier] = iTermPromise<PTYSession>(value: session)
            } else {
                // Same GUID-collision hazard as the non-peer guard
                // below: a peer resolved to a session that already
                // belongs to a live instance must not be wired into a
                // second port — the new port's init fan-out would trip
                // set(peerPort:)'s release-enabled assert, and past it
                // the copy's teardown would invalidate the original's
                // port. Treat it as not-restored and spawn fresh.
                if let stolen = restored {
                    RLog("iTermWorkgroupInstance.adopt: peer \(peer.uniqueIdentifier) resolves to session \(stolen.guid) already owned by another workgroup; spawning fresh instead")
                }
                // An instance on a tmux server: a missing peer is never
                // spawned here; its promise is fulfilled when its pane
                // exists (created by whoever entered, or on demand).
                if let tmuxBinding {
                    peers[peer.uniqueIdentifier] = tmuxBinding.peerPromise(for: peer.uniqueIdentifier)
                    continue
                }
                // Spawn fresh, exactly like enter(): .diff resolves
                // gitBase at fire time, others substitute now.
                let configToSpawn = peer.mode == .diff
                    ? peer
                    : peer.substitutingGitBase(gitBase)
                peers[peer.uniqueIdentifier] =
                    spawner.spawnPeer(parent: anchorSession,
                                      config: configToSpawn)
            }
        }

        let instance = assemble(workgroup: workgroup,
                                mainSession: mainSession,
                                instanceUniqueIdentifier: instanceUniqueIdentifier,
                                peers: peers,
                                peerConfigs: peerConfigs,
                                activeSessionIdentifier: activeIdentifier,
                                gitBase: gitBase,
                                spawner: spawner)
        if let tmuxBinding {
            instance.wireTmux(tmuxBinding)
        }

        // Re-wire each already-restored non-peer split/tab child: build
        // its toolbar items and set the workgroup back-pointer. Children
        // that didn't restore are skipped (no spawn — adopting only).
        for child in workgroup.sessions {
            guard let session = nonPeerSessionsByConfigID[child.uniqueIdentifier] else {
                continue
            }
            // A GUID collision (e.g. restoring the same arrangement
            // twice while the workgroup is running; restored-with-
            // contents sessions keep their saved GUIDs) can resolve a
            // child to a pane that already belongs to another live
            // instance. Stealing its back-pointer would let THIS
            // instance's teardown close the other workgroup's pane.
            guard session.workgroupInstance == nil else {
                RLog("iTermWorkgroupInstance.adopt: child \(child.uniqueIdentifier) resolves to session \(session.guid) already owned by \(session.workgroupInstance!.instanceUniqueIdentifier); not adopting it")
                continue
            }
            switch child.kind {
            case .split, .tab:
                // A split or tab that hosts peers on a tmux server: its group is rebuilt from the
                // peers' panes, as the leader's is above.
                if let tmuxBinding, !instance.peerChildren(of: child).isEmpty {
                    instance.registerTmuxPeerGroup(host: session,
                                                   config: child,
                                                   binding: tmuxBinding,
                                                   adopted: peerSessionsByConfigID,
                                                   activeIdentifier: nestedActiveIdentifiers[child.uniqueIdentifier] ??
                                                       child.uniqueIdentifier,
                                                   createMissing: false)
                    continue
                }
                instance.registerNonPeer(session: session, config: child)
            case .root, .peer:
                break
            }
        }

        // Name the entry tab, matching enter(). No revert snapshot: the
        // restored leader already carries the workgroup name in its saved
        // profile, so its current title is not the pre-workgroup original.
        instance.nameLeader(root: root, captureForRevert: false)

        return instance
    }

    // Close a session that was spawned for this workgroup but can't be
    // registered because teardown ran mid-spawn. teardown() only
    // closes registered entries, so without this the pane would
    // survive as a stray belonging to no workgroup. Route through the
    // delegate exactly like teardown's close loop (in production the
    // spawner already installed the session in a tab); a delegate-less
    // stray can only be terminated directly.
    func closeStraySpawn(_ session: PTYSession) {
        RLog("iTermWorkgroupInstance.closeStraySpawn: closing \(session.guid); teardown ran mid-spawn")
        guard session.delegate != nil else {
            session.terminate()
            return
        }
        Self.deferredClose(session)
    }

    // Close `session` on the next runloop tick (see the teardown loop
    // for why the close is deferred), falling back to terminate() if
    // the delegate has detached by the time the block runs — e.g. the
    // session's tab/window was torn down in the same cascade. Without
    // the fallback the optional-chained close would silently no-op and
    // leave a stray running shell that no teardown sweep can reach.
    static func deferredClose(_ session: PTYSession) {
        RLog("deferredClose for session \(session.description)")
        DispatchQueue.main.async {
            if let delegate = session.delegate {
                delegate.close(session)
            } else if !session.exited {
                session.terminate()
            }
        }
    }

    // Wire each (possibly still-spawning) member's workgroupInstance
    // back-pointer to this instance. desiredToolbarItems on a member
    // needs the back-pointer to reach the instance; without it the
    // member's toolbar is empty. Weak capture plus the didTeardown
    // check keep a late-fulfilling spawn (peer creation resolves its
    // PWD asynchronously) from re-pointing a session at an instance
    // that was torn down in the meantime — teardown's back-pointer
    // sweep only covers peers realized by then. Single authority for
    // this guard; every promise-based fan-out must route through it.
    func attachBackPointers(toEach promises: [iTermPromise<PTYSession>]) {
        for promise in promises {
            promise.then { [weak self] session in
                guard let self, !self.didTeardown else { return }
                session.workgroupInstance = self
                if let configID = self.configID(forSession: session),
                   let config = self.config(forConfigID: configID) {
                    self.installBrowserURLBinding(for: session, config: config)
                }
            }
        }
    }

    // Let a member whose configured URL names user variables follow them,
    // and give it any variables set for it before it started. Called from
    // every point where a member is registered, fresh or restored, so
    // replacing a binding is the normal case.
    func installBrowserURLBinding(for session: PTYSession,
                                  config: iTermWorkgroupSessionConfig) {
        removeBrowserURLBinding(for: session)
        let memberID = config.uniqueIdentifier
        // A member switched to a terminal profile keeps its URL, but nothing
        // can navigate it, and what it "showed" mustn't be remembered.
        let binding = session.isBrowserSession() ? WorkgroupBrowserURLBinding(urlString: config.urlString, session: session) : nil
        if let binding {
            binding.didNavigate = { [weak self] values in
                guard let conversation = self?.agentConversationID else {
                    return
                }
                WorkgroupBrowserMemory.shared.record(values, conversation: conversation, member: memberID)
            }
            browserURLBindings[ObjectIdentifier(session)] = binding
            browserURLBindingMemberIDs[ObjectIdentifier(session)] = memberID
        }
        // After the binding exists, so a URL set before the member started
        // navigates (and is remembered). It is newer than anything remembered.
        let hadPendingVariables = applyPendingVariables(to: session, memberID: memberID, binding: binding)
        // A member created after its conversation resumed, such as a peer
        // realized when first shown. One that already has a page (restored
        // with an arrangement) keeps it.
        if let binding, !hadPendingVariables, !binding.hasPage {
            restoreBrowserPage(binding, memberID: memberID)
        }
    }

    func removeBrowserURLBinding(for session: PTYSession) {
        browserURLBindings.removeValue(forKey: ObjectIdentifier(session))?.invalidate()
        browserURLBindingMemberIDs.removeValue(forKey: ObjectIdentifier(session))
    }

    // MARK: - Agent conversations

    // The conversation the leader's agent last said it runs. Only the leader
    // counts: it is the agent that drives the browser, and other members may
    // run agents of their own (the Claude Code workgroup's Code Review peer
    // runs claude, with a new conversation each time), so filing pages under
    // theirs would lose them.
    //
    // The memory's map has it if the agent reported before the workgroup was
    // entered. The instance keeps its own copy because the map forgets a
    // session as soon as it starts to terminate, which can be before the
    // workgroup's restorable state is saved at quit or window close.
    //
    // Only while an agent runs in the leader. One that died without its
    // SessionEnd hook (killed, crashed, or the hook timed out) leaves its
    // conversation behind, and so does an arrangement restored with fresh
    // shells; pages shown then would be filed under it and replace what it
    // really showed. When it can't be told (see agentRunningCheck), the
    // conversation stands.
    var agentConversationID: String? {
        guard let leader = mainSession, let conversation = recordedConversationID else {
            return nil
        }
        leaderJobChanged()
        let report = WorkgroupBrowserMemory.shared.report(forSessionGUID: leader.guid)
        let reportJobPID = leaderConversationID != nil ? leaderReportJobPID : report?.jobPID
        if Self.agentRunningCheck?(leader) == false {
            // iTerm2 polls for the foreground job, so for a moment after an
            // agent reports, the job is still the shell it started from. Until
            // the poll has caught up (the job pid changed since the report),
            // the report is better evidence than the job. Only once: when the
            // job moves on, the report's job pid is forgotten (see
            // leaderJobChanged), so an agent that dies without SessionEnd and
            // returns to the same shell doesn't count as just starting.
            if let reportJobPID, Self.jobPID(of: leader) == reportJobPID {
                return conversation
            }
            DLog("iTermWorkgroupInstance: no agent runs in leader \(leader.guid), so ignoring conversation \(conversation)")
            return nil
        }
        return conversation
    }

    // The conversation the leader's agent last reported, whether or not an
    // agent still runs there. What is saved with the workgroup's restorable
    // state: when a window closes, the leader's job may already have changed
    // (the agent exiting, or running a tool), and the restored instance
    // applies the check itself.
    var recordedConversationID: String? {
        guard let leader = mainSession else {
            return nil
        }
        return leaderConversationID ?? WorkgroupBrowserMemory.shared.conversation(forSessionGUID: leader.guid)
    }

    // The job pid iTerm2 last polled for `session`, if any.
    static func jobPID(of session: PTYSession) -> Int32? {
        guard let pid = session.genericScope.value(forVariableName: iTermVariableKeySessionJobPid) as? NSNumber,
              pid.int32Value > 0 else {
            return nil
        }
        return pid.int32Value
    }

    // The leader's job pid when its agent reported leaderConversationID,
    // until the job changes.
    var leaderReportJobPID: Int32?

    private var leaderJobReference: iTermVariableReference<AnyObject>?

    // Watches the leader's job so the grace in agentConversationID ends as
    // soon as the job poll catches up, even if nothing asks for the
    // conversation meanwhile.
    private func observeLeaderJob(_ leader: PTYSession) {
        let ref = iTermVariableReference<AnyObject>(path: iTermVariableKeySessionJobPid,
                                                    vendor: leader.genericScope)
        ref.onChangeBlock = { [weak self] in
            self?.leaderJobChanged()
        }
        leaderJobReference = ref
    }

    // If the leader's job is no longer the one the report was made from,
    // forget the report's job pid. A report made after this sets it again.
    private func leaderJobChanged() {
        guard let leader = mainSession else {
            return
        }
        let current = Self.jobPID(of: leader)
        if let reported = leaderReportJobPID, reported != current {
            DLog("iTermWorkgroupInstance: leader \(leader.guid) job went from \(reported) to \(current.map(String.init) ?? "unknown"); the report no longer vouches for its conversation")
            leaderReportJobPID = nil
        }
        WorkgroupBrowserMemory.shared.jobChanged(forSessionGUID: leader.guid, to: current)
    }

    // Whether an agent runs in a session, or nil if that can't be told.
    // Installed at launch by the Claude Code integration, which knows what an
    // agent looks like.
    static var agentRunningCheck: ((PTYSession) -> Bool?)?

    // Copied from the memory's map at creation (or from restoration data),
    // updated when the leader's agent reports a conversation while this
    // instance runs, and nil when it reports that it ended.
    var leaderConversationID: String?

    // The leader's agent started or resumed a conversation. Show what each
    // browser member last showed for it, if anything. A new conversation has
    // nothing remembered, so its browsers keep their pages, and those pages
    // are filed under it: setting a variable to the value it already has
    // doesn't navigate, so if the agent shows the same page (after /clear,
    // say) nothing else would record it, and resuming would bring back nothing.
    func agentConversationDidStart() {
        guard let conversation = agentConversationID else {
            return
        }
        for (key, binding) in browserURLBindings {
            guard let memberID = browserURLBindingMemberIDs[key] else {
                continue
            }
            if !restoreBrowserPage(binding, memberID: memberID), let values = binding.values {
                WorkgroupBrowserMemory.shared.record(values, conversation: conversation, member: memberID)
            }
        }
    }

    // Returns whether anything was remembered to restore.
    @discardableResult
    private func restoreBrowserPage(_ binding: WorkgroupBrowserURLBinding, memberID: String) -> Bool {
        guard let conversation = agentConversationID,
              let values = WorkgroupBrowserMemory.shared.values(conversation: conversation,
                                                                member: memberID) else {
            return false
        }
        RLog("iTermWorkgroupInstance: restoring the page member \(memberID) showed for conversation \(conversation)")
        binding.restore(values)
        return true
    }

    // Walk the config and spawn every split/tab descendant of the node
    // identified by `parentConfigID`, using `session` as the live parent
    // for the first level. Each spawnSplit/spawnTab call recurses back
    // into this method, so a deeply-nested tree unwinds top-down.
    func spawnNonPeerChildren(of session: PTYSession,
                              parentConfigID: String) {
        let children = workgroup.sessions.filter {
            $0.parentID == parentConfigID
        }
        for child in children {
            // A member dying mid-spawn can tear the instance down
            // synchronously (the willTerminate observer is live);
            // stop spawning into the dead workgroup.
            guard !didTeardown else {
                RLog("iTermWorkgroupInstance.spawnNonPeerChildren: aborting; instance torn down mid-spawn")
                return
            }
            switch child.kind {
            case .split:
                spawnSplit(config: child, parent: session)
            case .tab:
                spawnTab(config: child, parent: session)
            case .root, .peer:
                break
            }
        }
    }

    // Fan a poller update out to every git/changed-file view in the
    // workgroup — peer items in the main port, peer items in any
    // nested port, and non-peer-host items. Without iterating non-
    // peer items, a split with a changedFileSelector would have a
    // permanently empty dropdown even though the poller is firing.
    func gitPollerDidUpdate() {
        guard let poller = gitPoller else { return }
        // The update block also runs with no poll behind it (disabling,
        // changing workers, retrying after a timeout). Only a delivery
        // says anything about how current the state is.
        let context = Self.gitPollContext(poller)
        gitStateFreshness.pollerDidUpdate(deliveryCount: poller.deliveryCount,
                                          deliveredPollNumber: poller.deliveredPollNumber,
                                          timedOut: poller.lastPollTimedOut,
                                          context: context,
                                          now: NSDate.it_timeSinceBoot())
        let fromLatestPoll = gitStateIsFromLatestPoll
        let superseded = gitStateFreshness.isSuperseded(deliveredPollNumber: poller.deliveredPollNumber,
                                                        context: context)
        let statuses = poller.state?.fileStatuses ?? []
        var allViews: [SessionToolbarGenericView] = []
        allViews.append(contentsOf: peerPort.allToolbarItemViews)
        for port in nestedPeerPorts {
            allViews.append(contentsOf: port.allToolbarItemViews)
        }
        for entry in nonPeerEntriesByConfigID.values {
            allViews.append(contentsOf: entry.items)
        }
        for view in allViews {
            if let gitItem = view as? CCGitSessionToolbarItem {
                gitItem.pollerDidUpdate()
            } else if let selector = view as? CCDiffSelectorItem {
                selector.set(fileStatuses: statuses)
            }
        }
        if superseded {
            // A requested poll is coming that reads the tree after this one
            // did. Let it decide whether to launch or show the overlay.
            return
        }
        // No age limit here: a poll in a large repository can take
        // seconds, and what it just delivered is the newest state there is.
        if statuses.containsDiffableChange && fromLatestPoll {
            fireDeferredDiffLaunches()
        } else {
            // Empty state under the current gitBase, or stale state (a
            // poll timed out and the worker replayed its cache), which
            // must not launch a diff either. For any .diff
            // session that has a pendingDiffLaunch (i.e., the gitBase-
            // change fan-out queued a restart that's still waiting
            // for diffable state) and isn't already showing an
            // overlay, drop the queued-reload overlay over its
            // previous output. The pendingDiffLaunch closure stays
            // installed so a later change will fire it.
            //
            // The state-A overlay is skipped here automatically: it
            // already exists, so the
            // diffWaitingPromptOverlay-non-nil check excludes it.
            showQueuedReloadOverlayForEmptyDiffSessions()
        }
    }

    private func showQueuedReloadOverlayForEmptyDiffSessions() {
        var sessions: [PTYSession] = peerPort.realizedPeerSessions
        for port in nestedPeerPorts {
            sessions.append(contentsOf: port.realizedPeerSessions)
        }
        for entry in nonPeerEntriesByConfigID.values {
            sessions.append(entry.session)
        }
        for session in sessions
        where session.workgroupSessionMode == .diff
            && session.hasPendingDiffLaunch
            && session.view?.diffWaitingPromptOverlay == nil {
            session.presentDiffWaitingPromptOverlayForQueuedReload()
        }
    }

    // True iff the workgroup's git poller has reported at least one
    // pending change that git difftool can actually show. Read from
    // spawn paths to decide whether a fresh .diff peer can launch
    // immediately (re-entering an already-dirty workspace) instead of
    // waiting for the next poll tick. Untracked-only state is excluded:
    // difftool ignores untracked files, so firing the launch would just
    // dump "No changes" and immediately exit, which is exactly the
    // situation the deferred-launch path exists to avoid.
    //
    // Stale state doesn't count: the tree may have changed since (a
    // commit made in another window, say), and launching would run
    // difftool on nothing. A caller that finds the state stale should
    // call requestFreshGitState and let gitPollerDidUpdate launch.
    @objc var diffLaunchReady: Bool {
        guard gitStateIsFresh,
              let statuses = gitPoller?.state?.fileStatuses else {
            return false
        }
        return statuses.containsDiffableChange
    }

    // See WorkgroupGitStateFreshness.
    private var gitStateIsFromLatestPoll: Bool {
        guard let poller = gitPoller else {
            return false
        }
        return gitStateFreshness.isFromLatestPoll(deliveredPollNumber: poller.deliveredPollNumber,
                                                  hasState: poller.state != nil,
                                                  context: Self.gitPollContext(poller))
    }

    @objc var gitStateIsFresh: Bool {
        guard let poller = gitPoller else {
            return false
        }
        return gitStateFreshness.isFresh(deliveredPollNumber: poller.deliveredPollNumber,
                                         hasState: poller.state != nil,
                                         context: Self.gitPollContext(poller),
                                         now: NSDate.it_timeSinceBoot())
    }

    // What a poll is for: a different directory, base, or worker gives
    // different state.
    fileprivate static func gitPollContext(_ poller: iTermGitPoller) -> String {
        let workerID = (poller.worker as AnyObject?).map { String(describing: ObjectIdentifier($0)) } ?? ""
        return [poller.currentDirectory, poller.gitBase ?? "", workerID].joined(separator: "\u{0}")
    }

    // Polls now, even if WorkgroupGitPollPolicy would decline. The result
    // goes through gitPollerDidUpdate, which launches pending diffs or
    // shows their waiting overlay, and may arrive before this returns.
    // Returns false when the poller can't poll (there is none, it's
    // disabled, or the directory is unknown), so no result will come.
    @discardableResult
    @objc func requestFreshGitState() -> Bool {
        guard let poller = gitPoller,
              poller.enabled,
              !poller.currentDirectory.isEmpty else {
            return false
        }
        let pollInFlight = poller.hasPollInFlight
        gitStateFreshness.freshStateRequested(startedPollCount: poller.startedPollCount,
                                              context: Self.gitPollContext(poller))
        RLog("iTermWorkgroupInstance: requesting fresh git state for \(instanceUniqueIdentifier) pollInFlight=\(pollInFlight)")
        if !pollInFlight {
            // The worker would answer from a cache entry that may predate
            // whatever prompted this request. (A bump during a poll polls
            // again without the cache already.)
            let worker: iTermGitPollWorkerProtocol = poller.worker ?? iTermGitPollWorker.sharedInstance()
            worker.invalidateCache(forPath: poller.currentDirectory)
        }
        gitPollRequested = true
        poller.bump()
        return true
    }

    // An agent running in a member just finished a tool call that may
    // have changed files, as its hook reported through set_status. Poll
    // now if the policy agrees (it won't while the workgroup is off
    // screen). A burst of reports costs at most one extra scan, since a
    // bump during a poll only polls once more after it.
    @objc func memberReportedTreeChange(_ session: PTYSession) {
        guard let poller = gitPoller else {
            return
        }
        DLog("Workgroup \(instanceUniqueIdentifier): \(session) reported a tree change")
        let now = Date()
        gitPollLastTreeChangeReport = now
        if session === mainSession {
            gitPollLeaderLastTreeChangeReport = now
        }
        poller.bumpAfterTreeChange()
    }

    // A peer was just swapped into its tab. Give a deferred Diff launch
    // its chance to fire, then poll now if the peer is on screen. The
    // poll policy would poll on the next tick anyway, because the peer
    // just became visible; this only saves up to one tick of latency.
    // It's a plain bump rather than requestFreshGitState: the worker
    // caches results for only a second, so a bump can't get meaningfully
    // stale state, and invalidating the cache would also restart fetches
    // that other pollers of this path are waiting on.
    @objc func peerDidSwapIn(_ session: PTYSession) {
        let startedBefore = gitPoller?.startedPollCount
        session.fireDeferredDiffLaunchIfVisibleNow()
        guard let poller = gitPoller,
              poller.enabled,
              !poller.currentDirectory.isEmpty,
              Self.isOnScreen(session) else {
            return
        }
        // The deferred launch may already have asked for fresh state, and
        // a poll that is still running delivers soon. Bumping now would
        // make the poller scan the tree a second time when it finishes.
        if poller.startedPollCount != startedBefore || poller.hasPollInFlight {
            return
        }
        // Make the policy say yes even if a quick swap back to the
        // previous peer left the visible set unchanged since the last
        // tick.
        gitPollRequested = true
        poller.bump()
    }

    // Public entry point to drain any pending diff launches if the
    // poller already reports diffable changes. The non-peer
    // (.split/.tab) spawn path sets pendingDiffLaunch inside an async
    // PWD-fetch callback, while registerNonPeer runs synchronously
    // beforehand: a poll that completes between the two would see
    // hasPendingDiffLaunch == false on that session and skip it. The
    // async callback calls this after assigning pendingDiffLaunch to
    // close that gap. Safe to call when not ready (gated below).
    @objc
    func fireDeferredDiffLaunchesIfReady() {
        if diffLaunchReady {
            fireDeferredDiffLaunches()
        } else if !gitStateIsFresh {
            requestFreshGitState()
        }
    }

    // Walk every session we own and fire any deferred .diff-mode
    // launch. Safe to call repeatedly: firePendingDiffLaunch clears
    // the closure as it runs, so a session that already launched is
    // a no-op on subsequent calls.
    //
    // The launch is gated on the session being visible: a buried .diff
    // peer's diff must not start until the user actually switches to it,
    // otherwise the diff reflects the tree at whatever moment the poller
    // first saw a change (e.g. the instant the Claude Code leader touched
    // a file) rather than what's there when the peer is first shown. The
    // visibility hooks (peer swap, tab select) fire the launch directly
    // for the session that just became visible.
    private func fireDeferredDiffLaunches() {
        var sessions: [PTYSession] = peerPort.realizedPeerSessions
        for port in nestedPeerPorts {
            sessions.append(contentsOf: port.realizedPeerSessions)
        }
        for entry in nonPeerEntriesByConfigID.values {
            sessions.append(entry.session)
        }
        for session in sessions
        where session.hasPendingDiffLaunch && session.isVisibleForDeferredDiff {
            session.firePendingDiffLaunch()
        }
    }
}

extension iTermWorkgroupInstance: iTermGitPollerDelegate {
    func gitPollerShouldPoll(_ poller: iTermGitPoller,
                             after lastPoll: Date?) -> Bool {
        let now = Date()
        let members = liveMemberSessions

        let visibleMembers = members.filter { Self.isOnScreen($0) }
        let visible = Set(visibleMembers.map { ObjectIdentifier($0) })
        let visibleMemberAwaitsChanges = visibleMembers.contains {
            $0.workgroupSessionMode == .diff && $0.hasPendingDiffLaunch
        }
        let memberBecameVisible = !visible.subtracting(gitPollVisibleMembers).isEmpty
        gitPollVisibleMembers = visible

        // The poller's timer runs on the main thread.
        let leaderState: SessionState = MainActor.assumeIsolated {
            mainSession?.tabStatus.map {
                WorkgroupIntrospection.reportedState(forTabStatus: $0)
            } ?? .unknown
        }
        if leaderState == .idle || leaderState == .waiting,
           let previous = gitPollLeaderState,
           previous != leaderState {
            gitPollLeaderQuietSince = now
        }
        gitPollLeaderState = leaderState
        if leaderState != .working {
            gitPollLeaderLastTreeChangeReport = nil
        }

        let context = Self.gitPollContext(poller)

        let inputs = WorkgroupGitPollPolicy.Inputs(
            lastPoll: lastPoll,
            now: now,
            contextChanged: gitPollLastContext != nil && gitPollLastContext != context,
            pollRequested: gitPollRequested,
            anyMemberVisible: !visible.isEmpty,
            memberBecameVisible: memberBecameVisible,
            visibleMemberAwaitsChanges: visibleMemberAwaitsChanges,
            leaderState: leaderState,
            leaderQuietSince: gitPollLeaderQuietSince,
            lastNewline: members.map { $0.activityInfo.lastNewline }.max().map {
                NSDate.it_dateWithTime(sinceBoot: $0)
            },
            lastPollTimedOut: poller.lastPollTimedOut,
            lastTreeChangeReport: gitPollLastTreeChangeReport,
            leaderLastTreeChangeReport: gitPollLeaderLastTreeChangeReport)
        let result = WorkgroupGitPollPolicy.shouldPoll(inputs)
        DLog("Workgroup git poll for \(instanceUniqueIdentifier): \(result) leader=\(leaderState) visible=\(visible.count) becameVisible=\(memberBecameVisible) awaitsChanges=\(visibleMemberAwaitsChanges) lastPoll=\(lastPoll.d)")
        if result {
            gitPollLastContext = context
            gitPollRequested = false
        }
        return result
    }

    // Whether the session's pane is in the selected tab of a window
    // that is at least partly on screen, or the companion app is
    // streaming it.
    private static func isOnScreen(_ session: PTYSession) -> Bool {
        let watchedFromCompanion = MainActor.assumeIsolated {
            CompanionWatchedSessions.contains(session)
        }
        if watchedFromCompanion {
            return true
        }
        guard session.isVisibleForDeferredDiff,
              let view = session.view,
              !view.isHiddenOrHasHiddenAncestor,
              let window = view.window,
              window.isVisible else {
            return false
        }
        return window.occlusionState.contains(.visible)
    }
}

// Navigation taps from non-peer toolbars (split/tab hosts) route
// here. Peer toolbars route through iTermWorkgroupPeerPort which
// has its own conformance. Both end up doing essentially the same
// thing for reload — re-run the configured command in the live
// session — but the lookup paths differ (peer port has its
// peerConfigs dict; the instance walks the full workgroup).
extension iTermWorkgroupInstance: WorkgroupNavigationToolbarItemDelegate {
    func workgroupNavigationDidTapBack(ownerPeerID: String?) {
        guard let configID = ownerPeerID else { return }
        let selector = diffSelector(forNonPeerConfigID: configID)
        RLog("iTermWorkgroupInstance: nav Back config=\(configID) selector=\(selector != nil)")
        selector?.selectPreviousFile()
    }

    func workgroupNavigationDidTapForward(ownerPeerID: String?) {
        guard let configID = ownerPeerID else { return }
        let selector = diffSelector(forNonPeerConfigID: configID)
        RLog("iTermWorkgroupInstance: nav Forward config=\(configID) selector=\(selector != nil)")
        selector?.selectNextFile()
    }

    func workgroupNavigationDidTapReload(ownerPeerID: String?) {
        RLog("iTermWorkgroupInstance: nav Reload config=\(ownerPeerID ?? "nil")")
        guard let configID = ownerPeerID else { return }
        // "Reload" means redo what's currently running, i.e.
        // re-execute the session's program. After a per-file pick
        // restart, that's the per-file command; before any pick,
        // it's whatever the session was launched with. We don't
        // pull cfg.command here because that would always reset to
        // the original entry command, which is not what users
        // expect from a reload button (cf. browser reload).
        guard let session = liveSession(forConfigID: configID) else {
            RLog("iTermWorkgroupInstance: nav Reload aborted, no live session for config=\(configID)")
            return
        }
        // Diff hosts handle their own restartability: a waiting host
        // (pendingDiffLaunch != nil, _program nil) reports
        // isRestartable() == false, but Reload there is still
        // meaningful (poll-check + fire if ready). See
        // PTYSession.reloadDiffWithDeferralIfNeeded for state matrix.
        if session.workgroupSessionMode == .diff {
            RLog("iTermWorkgroupInstance: nav Reload dispatching to diff-deferral path for config=\(configID)")
            session.reloadDiffWithDeferralIfNeeded(
                resolveCommand: { [weak self] in
                    self?.resolvedDiffReloadCommand(forConfigID: configID)
                })
            return
        }
        guard session.canRelaunchWorkgroupMember else {
            RLog("iTermWorkgroupInstance: nav Reload aborted, session not restartable config=\(configID) mode=\(session.workgroupSessionMode)")
            return
        }
        // Code-review hosts re-show the prompt overlay so the user
        // can edit their prompt before the program is rerun.
        if session.workgroupSessionMode == .codeReview,
           session.codeReviewRawCommand != nil {
            RLog("iTermWorkgroupInstance: nav Reload re-showing code-review overlay for config=\(configID)")
            session.reloadCodeReviewPromptOverlay()
            return
        }
        if let binding = session.workgroupTmuxBinding, let cfg = config(forConfigID: configID) {
            // Its program ran on the tmux server, not here; its command is evaluated again.
            RLog("iTermWorkgroupInstance: nav Reload relaunching tmux member config=\(configID)")
            session.relaunchTmuxWorkgroupMember(binding, command: cfg.resolvedCommand(gitBase: currentGitBase))
            return
        }
        RLog("iTermWorkgroupInstance: nav Reload restarting session config=\(configID) mode=\(session.workgroupSessionMode)")
        session.restart()
    }

    // The CFS for a non-peer host (split/tab) by config ID. Peer
    // CFSes live in the peer port's itemsByPeerID; this method
    // intentionally only looks at the non-peer entries.
    private func diffSelector(forNonPeerConfigID id: String) -> CCDiffSelectorItem? {
        return nonPeerEntriesByConfigID[id]?
            .items
            .compactMap { $0 as? CCDiffSelectorItem }
            .first
    }

    // The diff command (the session wraps it for running) matching the non-peer host's
    // diff popup CURRENT selection: the per-file command when a file is
    // picked, the All Files command otherwise. Reload runs this rather
    // than replaying the session's stale _program so a popup that
    // silently reset to All Files (because its picked file went clean)
    // reloads the all-files diff instead of a now-empty per-file diff.
    // nil when there's no config or the resolved command is empty; the
    // session then falls back to a plain restart.
    private func resolvedDiffReloadCommand(forConfigID configID: String) -> String? {
        guard let cfg = config(forConfigID: configID) else { return nil }
        let picked = diffSelector(forNonPeerConfigID: configID)?.currentlySelectedFilename
        let resolved: String
        if let picked, !cfg.perFileCommand.isEmpty {
            resolved = cfg.resolvedPerFileCommand(filename: picked,
                                                  gitBase: currentGitBase)
        } else {
            resolved = cfg.resolvedCommand(gitBase: currentGitBase)
        }
        guard !resolved.isEmpty else { return nil }
        return resolved
    }

    // The navigation cluster for a non-peer host's toolbar, used to
    // mirror the diff selector's can-navigate state onto its
    // back/forward buttons. Same scoping rule as diffSelector(...).
    fileprivate func navigationItem(forNonPeerConfigID id: String) -> WorkgroupNavigationToolbarItem? {
        return nonPeerEntriesByConfigID[id]?
            .items
            .compactMap { $0 as? WorkgroupNavigationToolbarItem }
            .first
    }
}

// File picks from a changedFileSelector on a non-peer toolbar route
// here (the peer-toolbar version goes through iTermWorkgroupPeerPort).
extension iTermWorkgroupInstance: CCDiffSelectorItemDelegate {
    func diffDidSelect(filename: String, sender: CCDiffSelectorItem) {
        RLog("iTermWorkgroupInstance.diffDidSelect owner=\(sender.ownerPeerID ?? "nil")")
        guard let configID = sender.ownerPeerID,
              let cfg = config(forConfigID: configID),
              !cfg.perFileCommand.isEmpty,
              let session = liveSession(forConfigID: configID) else {
            RLog("iTermWorkgroupInstance.diffDidSelect aborted, no config/session or empty perFileCommand for owner=\(sender.ownerPeerID ?? "nil")")
            return
        }
        let command = cfg.resolvedPerFileCommand(filename: filename,
                                                 gitBase: currentGitBase)
        session.relaunchWorkgroupMember(command: command)
    }

    func diffDidSelectAllFiles(sender: CCDiffSelectorItem) {
        RLog("iTermWorkgroupInstance.diffDidSelectAllFiles owner=\(sender.ownerPeerID ?? "nil")")
        // See iTermWorkgroupPeerPort.diffDidSelectAllFiles for why
        // there's no isRestartable gate here.
        guard let configID = sender.ownerPeerID,
              let cfg = config(forConfigID: configID),
              !cfg.command.isEmpty,
              let session = liveSession(forConfigID: configID) else {
            RLog("iTermWorkgroupInstance.diffDidSelectAllFiles aborted, no config/session or empty command for owner=\(sender.ownerPeerID ?? "nil")")
            return
        }
        let resolved = cfg.resolvedCommand(gitBase: currentGitBase)
        session.relaunchWorkgroupMember(command: resolved)
    }

    // Push the diff selector's can-navigate state and the "X/Y"
    // progress label onto the matching non-peer toolbar's navigation
    // cluster. Mirrors the peer-port implementation; see
    // iTermWorkgroupPeerPort.diffNavigationStateDidChange for the
    // rationale and the asynchronous-update story.
    func diffNavigationStateDidChange(sender: CCDiffSelectorItem) {
        guard let configID = sender.ownerPeerID,
              let nav = navigationItem(forNonPeerConfigID: configID) else {
            DLog("diffNavigationStateDidChange: no navigation item for owner=\(sender.ownerPeerID ?? "nil")")
            return
        }
        let position = sender.visibleFilePosition
        let progress = position > 0
            ? "\(position)/\(sender.navigableFileCount)"
            : nil
        nav.setNavigationState(
            canBack: sender.canSelectPreviousFile,
            canForward: sender.canSelectNextFile,
            progress: progress)
    }
}

extension iTermWorkgroupInstance {
    // Rewrite a value in the instance's tmux record, if it has one and
    // it's still this instance's to write: not after teardown, nor after
    // another client ended it, either of which would put back a record
    // that was just removed.
    func updateTmuxRecord(_ change: @escaping (inout TmuxWorkgroupState.InstanceRecord) -> Void) {
        guard let tmuxBinding, !didTeardown, !tmuxInstanceEndedElsewhere else {
            return
        }
        tmuxBinding.updateRecord(change)
    }
}

// Model selector picks from every toolbar (peer toolbars via their port's
// pass-through) land here.
extension iTermWorkgroupInstance: WorkgroupCodeReviewModelSelectorItemDelegate {
    func codeReviewModelDidChange(model: String,
                                  sender: WorkgroupCodeReviewModelSelectorItem) {
        RLog("iTermWorkgroupInstance.codeReviewModelDidChange \(model) owner=\(sender.ownerPeerID ?? "nil")")
        applyCodeReviewModel(model)
        // Only a pick made here goes to the tmux record. A value restored
        // from the record or from window restoration came from storage, and
        // writing it back could undo another client's newer pick.
        updateTmuxRecord { $0.codeReviewModel = model }
    }

    // Single source of truth for currentCodeReviewModel. Mirrors the value
    // into every model selector in the workgroup so siblings don't keep
    // showing a stale pick. Nothing restarts: running reviews keep their
    // model and the next one picks up the new value. Writes nothing to
    // the tmux record (see codeReviewModelDidChange), so adoption and
    // restoration call it directly, as they set currentGitBase directly.
    func applyCodeReviewModel(_ model: String) {
        currentCodeReviewModel = model
        for port in allPeerPorts {
            port.applyCodeReviewModel(model)
        }
        for entry in nonPeerEntriesByConfigID.values {
            for view in entry.items {
                (view as? WorkgroupCodeReviewModelSelectorItem)?.display(model)
            }
        }
    }
}

// gitBaseSelector picks on a non-peer toolbar route here. The
// instance owns the workgroup-wide currentGitBase and every port
// reads through it; both the peer-port and non-peer delegate paths
// funnel into gitBaseChanged below.
extension iTermWorkgroupInstance: CCGitBaseSelectorItemDelegate {
    func gitBaseDidChange(base: String,
                          sender: CCGitBaseSelectorItem) {
        gitBaseChanged(base, fromSender: sender)
    }
}

extension iTermWorkgroupInstance {
    // Workgroup-wide handler for every gitBaseSelector commit.
    // Single source of truth for currentGitBase; broadcasts to
    // every port (so per-file restarts and swifty-string consumers
    // in nested groups stay aligned with the firing port), pushes
    // the new ref into the shared poller (so the changed-file
    // picker repopulates against the new base), then restarts
    // every diff session in the workgroup — the firing peer (if
    // any), plus every non-peer entry with a diff selector.
    //
    // The pre-centralization design had each port own its own
    // currentGitBase and only the firing port updated; nested
    // peer ports + non-peer diff sessions silently desynced. This
    // method exists to make that class of bug structurally
    // impossible.
    @objc
    func gitBaseChanged(_ base: String,
                        fromSender sender: CCGitBaseSelectorItem) {
        currentGitBase = base
        // Without this the server keeps the base from when the
        // workgroup was entered, and a reattach restores that.
        updateTmuxRecord { $0.gitBase = base }
        // Sync every port's local cache + leaderScope, and mirror
        // the new value into every gitBaseSelector — peer-side via
        // applyGitBase, non-peer-side here. Without this fan-out,
        // sibling selectors keep showing the old text after another
        // selector committed (state changes workgroup-wide; UI
        // doesn't).
        peerPort.applyGitBase(base)
        for nested in nestedPeerPorts {
            nested.applyGitBase(base)
        }
        for entry in nonPeerEntriesByConfigID.values {
            for view in entry.items {
                (view as? CCGitBaseSelectorItem)?.displayBase(base)
            }
        }
        // Tell the shared poller to compute fileStatuses against
        // the new base. Setting the property invalidates the cache
        // and bumps a fresh poll, fanning out to every
        // CCDiffSelectorItem via gitPollerDidUpdate. nil/HEAD
        // restores the legacy `git status` semantics.
        gitPoller?.gitBase =
            (base == CCGitBaseSelectorItem.defaultBase) ? nil : base
        // Restart every diff session in the workgroup — peer or
        // non-peer — against the new base. Iterating both fan-out
        // helpers covers the firing source as a side effect, so
        // there's no separate "firing source" branch to keep
        // straight: a single gitBase pick on any selector restarts
        // every diff peer / split / tab in the workgroup.
        peerPort.restartAllDiffSelectors()
        for nested in nestedPeerPorts {
            nested.restartAllDiffSelectors()
        }
        propagateGitBaseToNonPeerSelectors()
    }

    // Restart every non-peer entry's diff selector against the
    // current gitBase. Called from gitBaseChanged after every
    // port has been synced, so the cfg.resolvedCommand /
    // resolvedPerFileCommand calls inside diffDidSelect/
    // diffDidSelectAllFiles see the new value.
    @objc
    func propagateGitBaseToNonPeerSelectors() {
        for entry in nonPeerEntriesByConfigID.values {
            let selector = entry.items
                .compactMap { $0 as? CCDiffSelectorItem }
                .first
            guard let selector else { continue }
            let session = entry.session
            // .diff mode mirrors the peer-port path: install a
            // deferred restart closure for State B sessions and let
            // the bumped poll's gitPollerDidUpdate either fire it or
            // show the queued-reload overlay. See
            // iTermWorkgroupPeerPort.installDeferredDiffRestart for
            // the State A skip rationale.
            if session.workgroupSessionMode == .diff
                && session.isRestartable() {
                installDeferredDiffRestart(forNonPeerConfigID: selector.ownerPeerID,
                                           selector: selector)
                continue
            }
            if session.workgroupSessionMode == .diff {
                continue
            }
            if let file = selector.currentlySelectedFilename {
                diffDidSelect(filename: file, sender: selector)
            } else {
                diffDidSelectAllFiles(sender: selector)
            }
        }
    }

    // Non-peer counterpart of iTermWorkgroupPeerPort.installDeferredDiffRestart.
    // Looks up the workgroup config and live session by config ID,
    // captures the selector's current file pick, and installs a
    // pendingDiffLaunch closure that re-resolves the command against
    // the current gitBase at fire time.
    private func installDeferredDiffRestart(forNonPeerConfigID configID: String?,
                                            selector: CCDiffSelectorItem) {
        guard let configID,
              let cfg = config(forConfigID: configID),
              let session = liveSession(forConfigID: configID) else {
            return
        }
        let pickedFile = selector.currentlySelectedFilename
        session.pendingDiffLaunch = { [weak self, weak session] in
            guard let session else { return }
            let base = self?.currentGitBase
                ?? CCGitBaseSelectorItem.defaultBase
            let resolved: String
            if let pickedFile {
                resolved = cfg.resolvedPerFileCommand(filename: pickedFile,
                                                      gitBase: base)
            } else {
                resolved = cfg.resolvedCommand(gitBase: base)
            }
            guard !resolved.isEmpty else { return }
            session.relaunchWorkgroupMember(command: resolved)
        }
    }

    // Try to dispatch a workgroup-toolbar shortcut for `event` while
    // `session` is focused. Returns true iff the shortcut matched a
    // toolbar item on `session`'s config and the corresponding action
    // was fired — the caller (the PTYTextView -> PTYSession key
    // chain) treats that as "handled" and short-circuits the rest of
    // its dispatch (main menu, profile bindings, terminal input).
    //
    // Global key bindings still win: if the keystroke has any global
    // mapping the call returns false so the regular flow handles it.
    // That preserves the user's expectation that a binding configured
    // globally (Keys preferences) is unconditional.
    @objc
    func handleToolbarShortcut(event: NSEvent,
                               focusedSession session: PTYSession) -> Bool {
        let keystroke = iTermKeystroke.withEvent(event)
        if iTermKeyMappings.haveGlobalKeyMapping(for: keystroke) {
            return false
        }
        // Peer-switch shortcuts are workgroup-wide rather than scoped
        // to the focused session's toolbar items: pressing the
        // configured shortcut from any session in the workgroup
        // activates the matching peer (in whichever peer port owns
        // it). Checked before the toolbar-item scan so a peer's
        // jump shortcut can't be accidentally shadowed by an
        // identically-bound navigation/reload key on the focused
        // session's toolbar.
        if activatePeer(matching: keystroke) {
            return true
        }
        guard let configID = configID(forSession: session),
              let config = config(forConfigID: configID) else {
            return false
        }
        let delegate = navigationDelegate(forSession: session)
        for item in config.toolbarItems {
            switch item {
            case .navigation(let shortcuts):
                if Self.shortcutMatches(shortcuts.back, keystroke: keystroke) {
                    RLog("iTermWorkgroupInstance: keyboard shortcut matched Back config=\(configID) delegate=\(delegate != nil)")
                    delegate?.workgroupNavigationDidTapBack(ownerPeerID: configID)
                    return true
                }
                if Self.shortcutMatches(shortcuts.forward, keystroke: keystroke) {
                    RLog("iTermWorkgroupInstance: keyboard shortcut matched Forward config=\(configID) delegate=\(delegate != nil)")
                    delegate?.workgroupNavigationDidTapForward(ownerPeerID: configID)
                    return true
                }
                if Self.shortcutMatches(shortcuts.reload, keystroke: keystroke) {
                    RLog("iTermWorkgroupInstance: keyboard shortcut matched Reload (navigation) config=\(configID) delegate=\(delegate != nil)")
                    delegate?.workgroupNavigationDidTapReload(ownerPeerID: configID)
                    return true
                }
            case .reload(let shortcut):
                if Self.shortcutMatches(shortcut, keystroke: keystroke) {
                    RLog("iTermWorkgroupInstance: keyboard shortcut matched Reload config=\(configID) delegate=\(delegate != nil)")
                    delegate?.workgroupNavigationDidTapReload(ownerPeerID: configID)
                    return true
                }
            default:
                break
            }
        }
        return false
    }

    // Activate the peer whose configured `peerSwitchShortcut` matches
    // `keystroke`. Returns true iff a peer was found and activated.
    // Scans every session in the workgroup (not just `.peer` kinds —
    // a peer group's leader is the root or any non-peer host whose
    // children include peers, and that leader sits in the mode
    // switcher alongside the peer children). The live peer port
    // (main or nested) that owns the matching configID handles the
    // activation; ports return false for IDs they don't own.
    // Shortcuts are the user's responsibility to keep unique — on
    // a collision the first matching config in workgroup.sessions
    // order wins.
    private func activatePeer(matching keystroke: iTermKeystroke) -> Bool {
        for cfg in workgroup.sessions {
            guard Self.shortcutMatches(cfg.peerSwitchShortcut,
                                       keystroke: keystroke) else {
                continue
            }
            // Find the port that owns this identifier (main or nested).
            // Once a port owns it, the chord belongs to this workgroup
            // and must be consumed (return true) whether or not the
            // activation succeeds — mirroring the digit-chord path. A
            // refused activate() (the member's spawn already failed, or
            // no anchor to swap on) would otherwise return false and
            // let the chord fall through to the focused shell as input.
            let owningPort = ([peerPort] + nestedPeerPorts)
                .first { $0.ownsIdentifier(cfg.uniqueIdentifier) }
            if let owningPort {
                _ = owningPort.activate(identifier: cfg.uniqueIdentifier)
                return true
            }
        }
        return false
    }

    /// Reloads a tmux member as its toolbar's Reload does, through whichever group holds it.
    func reloadTmuxMember(_ session: PTYSession) -> Bool {
        guard let configID = configID(forSession: session) else {
            return false
        }
        if peerPort.contains(session: session) {
            peerPort.workgroupNavigationDidTapReload(ownerPeerID: configID)
            return true
        }
        for port in nestedPeerPorts where port.contains(session: session) {
            port.workgroupNavigationDidTapReload(ownerPeerID: configID)
            return true
        }
        workgroupNavigationDidTapReload(ownerPeerID: configID)
        return true
    }

    // Find the workgroup-config UUID that owns `session`. Mirrors the
    // peer/nested-peer/non-peer order used by toolbarItems(for:); the
    // main session falls back to the workgroup root.
    private func configID(forSession session: PTYSession) -> String? {
        if let id = peerPort.identifier(for: session) { return id }
        for port in nestedPeerPorts {
            if let id = port.identifier(for: session) { return id }
        }
        for (id, entry) in nonPeerEntriesByConfigID where entry.session === session {
            return id
        }
        if session === mainSession {
            return workgroup.root?.uniqueIdentifier
        }
        return nil
    }

    // Pick the WorkgroupNavigationToolbarItemDelegate that matches
    // `session`'s lifecycle owner: peer sessions go through their
    // peer port (so reload restarts the right peer; back/forward
    // reach the port's diff selector), non-peer sessions go through
    // the instance.
    private func navigationDelegate(forSession session: PTYSession)
        -> WorkgroupNavigationToolbarItemDelegate? {
        if peerPort.identifier(for: session) != nil {
            return peerPort
        }
        for port in nestedPeerPorts {
            if port.identifier(for: session) != nil {
                return port
            }
        }
        return self
    }

    private static func shortcutMatches(_ shortcut: WorkgroupToolbarShortcut?,
                                        keystroke: iTermKeystroke) -> Bool {
        guard let serialized = shortcut?.serialized,
              !serialized.isEmpty else {
            return false
        }
        // Use iTermKeystroke's own dictionary lookup so we get the
        // same matching semantics as profile / global key bindings,
        // including language-agnostic and legacy serialization
        // fallbacks. Empty dictionary is the placeholder value; we
        // only care whether the lookup hits.
        let dict: [String: [AnyHashable: Any]] = [serialized: [:]]
        return keystroke.value(inBindingDictionary: dict) != nil
    }
}
