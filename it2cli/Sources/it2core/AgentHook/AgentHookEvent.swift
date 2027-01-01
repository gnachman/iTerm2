import ArgumentParser
import Foundation

// Deciding what one agent hook event should change. This is the logic that used to be the
// cc-status binary; it now runs as `it2 handle-agent-hook`, in-process inside iTerm2 for a
// remote host and as the bundled it2 locally (see HandleAgentHook).

// The palette. Each status has one pair of colors wherever it is set.
enum AgentHookPalette {
    static let workingDot = "#ff9500"
    static let workingText = "#ff9500"
    static let backgroundDot = "#af5fff"
    static let backgroundText = "#af5fff"
    static let waitingDot = "#5f87ff"
    static let waitingText = "#5f87ff"
    static let idleDot = "#00d75f"
    static let idleText = "#888888"
    static let doneDot = "#00d75f"
    static let doneText = "#00d75f"
    static let errorDot = "#ff3b30"
    static let errorText = "#ff3b30"
}

/// Which program's hooks are driving this run. Codex CLI (0.154+) runs the same hooks as Claude
/// Code with the same payload shape, so one command serves both, but the two differ in what they
/// report: Codex sends no background_tasks, fires no Stop when a detached sub-agent finishes after
/// the turn that started it, has an Interrupt hook for Esc where Claude Code has none, and does
/// not draw the tab's progress ring for itself. Grok is a third path (see decideGrok): it sends
/// `backgroundTasks`, names a sub-agent with `agent_type` or `subagentType`, and reports a
/// cancelled turn as StopCancelled. The hook configuration says which program it is, because
/// session-boundary events carry nothing that could tell them apart.
enum AgentKind: String, ExpressibleByArgument, Equatable {
    case claude
    case codex
    case grok
}

/// What one hook event says about the session. Every field is optional: an event may change only
/// some of them, and an unset field is left alone rather than cleared.
struct AgentStatusUpdate {
    // status/colors are nil for updates that only store the background-task
    // count without changing what's displayed (SubagentStop reaching zero).
    var status: String? = nil
    var dotColor: String? = nil
    var textColor: String? = nil
    // nil = don't touch detail; non-nil (including "") = send --detail through.
    var detail: String? = nil
    // Whether this status is only true while the current turn is in flight, in
    // which case iTerm2 is asked to drop it back to idle when the session's
    // progress protocol reports the turn ended. That edge is the only signal an
    // interrupt produces: pressing Esc runs no hook at all, so without it a turn
    // cancelled mid-flight leaves the tab reading “working” or “waiting” until
    // the next turn.
    //
    // All of this is measured against Claude Code 2.1.274, by driving a session
    // under a pty and recording both the hook events and the escape sequences:
    //   • A turn start emits OSC 9;4;3 about 40ms after the prompt is submitted,
    //     and a turn end emits OSC 9;4;0 within about 120ms, whether it ended by
    //     itself, by an API error, or by Esc.
    //   • Esc emits no hook of any kind. Nothing else reports the interrupt.
    //   • The indicator stays on for the whole turn, including the 15s a
    //     permission prompt sat open waiting for an answer, and it does not stop
    //     when Esc is swallowed by the slash-command menu mid-turn. That is why
    //     the waiting statuses are armed too: the only thing that stops the
    //     indicator under a permission prompt is dismissing it.
    // If a later version stops the indicator while blocked on the user, a waiting
    // status would expire to idle while the prompt is still up, so recheck this
    // before trusting it on a much newer Claude Code.
    //
    // Background work is deliberately not accounted for here: the fallback is
    // always plain idle. iTerm2 holds an expiration back while the background
    // task count it was told about is non-zero and applies it when the count
    // reaches zero, so the simple fallback still converges on the truth.
    //
    // Never set on the Codex path. Codex emits no progress protocol of its own;
    // the hook asks iTerm2 to draw the ring for it (see AgentHookRunner.send),
    // and it asks for the stopped state for a permission prompt as well as for
    // idle, so an armed expiration would drop a “waiting” to idle while the
    // prompt is still up. Codex reports Esc through its Interrupt hook instead,
    // which closes the turn the way Stop does.
    var expiresOnProgressEnd = false
    // nil = don't touch the stored count; non-nil = send --background-tasks.
    // iTerm2 keeps the count in RAM only (never written to disk); it exists
    // so a later idle_prompt, whose payload carries no task info, can read
    // back what the last Stop/SubagentStop knew.
    var backgroundTasks: Int? = nil
    // Change the count by this instead of assigning it. Only Codex uses it: Claude
    // Code is handed the true count in every payload, so it has nothing to work
    // out and nothing to race over. Never set alongside backgroundTasks; iTerm2
    // refuses a request carrying both.
    var backgroundTasksDelta: Int? = nil
    // nil = leave the turn flag alone; true/false = record it in the same
    // set-status that carries the display. Codex CLI fires no Stop when a
    // detached sub-agent finishes after the parent went idle, so SubagentStop
    // needs to know whether the turn is still open; iTerm2 keeps that flag
    // beside the count, RAM only like the count. One call means one outcome: a
    // hook killed before it (Codex allows Interrupt one second by default)
    // changes nothing, leaving a turn that still looks open, which only costs a
    // spurious “working” until the next event; a hook killed after it has left
    // the display and the flag consistent. There is no state in which the flag
    // reads closed while the display is stale, which is what would let a
    // sub-agent's SubagentStop report a false idle.
    var turnOpen: Bool? = nil
    // Send the update with preconditions that iTerm2 checks as it applies it:
    // the turn must still be closed and no work still counted, or the update is
    // dropped whole. For a done decided from a status read a round trip
    // earlier: a prompt submitted in between has reopened the turn and written
    // “working”, and an unconditional done would cover it until the next tool
    // call, or for the whole turn if it uses none.
    var onlyWhenFinished = false
    // Send the update with a precondition on the turn flag alone, or nil for none. Used by a
    // status decided from the flag as it was read a round trip earlier: background needs the
    // turn still closed (a prompt submitted in between wrote “working”, which it must not
    // cover), and working needs it still open (a Stop landing in between wrote background).
    // Ignored when onlyWhenFinished is set, which already requires the turn closed.
    var requiredTurnOpen: Bool? = nil
    // Set on the Codex path whenever the display about to be written says work
    // is still running. The count that justified it was read a moment earlier,
    // and a sub-agent finishing in between either saw the turn as still open and
    // stayed quiet (a turn ending) or wrote its own idle that this write is about
    // to cover (a sibling's SubagentStop). So the write asks for the status as it
    // stood once it landed: if no work is counted and the turn is closed, this
    // is how the turn ended, said in a second write. Reading it again afterwards would
    // cost the same round trip and leave the same gap open. Anything that
    // finishes after this write lands sees “working” and reports done itself
    // (see SubagentStop). The second write carries what it assumed as
    // preconditions (see onlyWhenFinished), so a prompt that lands in between
    // keeps its “working”. The ending is the turn's own (done, error, or idle
    // for a cancel), since it is this turn's end the second write reports.
    var endingIfTasksFinished: (ending: TurnEnding, detail: String)? = nil

    /// Whether there is anything to send.
    var isEmpty: Bool {
        return status == nil && dotColor == nil && textColor == nil && detail == nil &&
               !expiresOnProgressEnd && backgroundTasks == nil && backgroundTasksDelta == nil &&
               turnOpen == nil
    }

    mutating func showWorking(detail: String?) {
        status = "working"
        dotColor = AgentHookPalette.workingDot
        textColor = AgentHookPalette.workingText
        self.detail = detail
    }

    /// The session's own turn is over, so it will take input, but work it started is still
    /// running in the background and its results are on the way.
    mutating func showBackground(detail: String?) {
        status = "background"
        dotColor = AgentHookPalette.backgroundDot
        textColor = AgentHookPalette.backgroundText
        self.detail = detail
    }

    mutating func showWaiting(detail: String?) {
        status = "waiting"
        dotColor = AgentHookPalette.waitingDot
        textColor = AgentHookPalette.waitingText
        self.detail = detail
    }

    mutating func showIdle(detail: String?) {
        status = "idle"
        dotColor = AgentHookPalette.idleDot
        textColor = AgentHookPalette.idleText
        self.detail = detail
    }

    /// The turn finished and its result is waiting for the user. iTerm2 ranks
    /// this above work in progress and turns it idle once the user types in
    /// the session.
    mutating func showDone(detail: String?) {
        status = "done"
        dotColor = AgentHookPalette.doneDot
        textColor = AgentHookPalette.doneText
        self.detail = detail
    }

    /// The turn ended in an error. Dismissed like done.
    mutating func showError(detail: String?) {
        status = "error"
        dotColor = AgentHookPalette.errorDot
        textColor = AgentHookPalette.errorText
        self.detail = detail
    }

    /// How a turn that ended with no work left reads.
    enum TurnEnding {
        /// Finished, with a result the user has not seen.
        case done
        /// Failed.
        case error
        /// Cancelled: nothing new to look at.
        case idle
    }

    mutating func showEnded(_ ending: TurnEnding, detail: String?) {
        switch ending {
        case .done:
            showDone(detail: detail)
        case .error:
            showError(detail: detail)
        case .idle:
            showIdle(detail: detail)
        }
    }
}

/// The event in a hook payload, or nil when there is nothing usable to act on.
func readAgentHookEvent(_ payload: Data) -> (name: String, json: [String: Any])? {
    guard !payload.isEmpty,
          let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
          let eventName = json["hook_event_name"] as? String else {
        return nil
    }
    return (eventName, json)
}

extension AgentHookRunner {
    /// Decide what one hook event should change, and return the update the caller still has to
    /// send, or nil when there is nothing left to send.
    ///
    /// Detail lifecycle:
    ///   • SET on events that carry rich, at-a-glance info (PermissionRequest, Stop,
    ///     Notification for unusual subtypes).
    ///   • CLEARED (set to "") on events that make prior detail stale: the start of a
    ///     new turn (UserPromptSubmit), ongoing tool activity (Pre/PostToolUse), and
    ///     session boundaries (SessionStart/End). This is what stops "Allow Edit: …"
    ///     from sticking around after the user grants permission.
    ///   • LEFT ALONE (nil) for duplicate signals: Notification(permission_prompt)
    ///     would overwrite PermissionRequest's richer detail; Notification(idle_prompt)
    ///     would overwrite Stop's last_assistant_message.
    ///
    /// Not a pure decision: some events need what iTerm2 holds, or must store something before the
    /// display can be decided, so this runs those it2 calls itself and leaves the rest to the
    /// caller. What each event costs, in it2 round trips:
    ///   • One, for most events: the turn flag, the count and the display travel in one
    ///     set-status.
    ///   • Claude: the idle nudge, and a StopFailure without background_tasks, read first and
    ///     then write (a Stop without the field is from a Claude Code too old to send it, and
    ///     counts nothing). A sub-agent's tool call reads the status, and writes only when the
    ///     display has to change, which during a long wait it usually does not. A SubagentStop
    ///     that leaves work running stores the count (its answer stands in for the read), then
    ///     writes the display.
    ///   • Codex: a tool call sends its guarded working itself, and a second write follows when
    ///     the turn flag is unknown or background has to be put back. A turn ending reads the
    ///     count, then writes, with a follow-up done when the work finished during the write. A
    ///     SubagentStop decrements, then writes the display only if it has to change, with the
    ///     same follow-up.
    /// Throws only when the backend does (a hook killed on its timeout, in tests).
    /// Grok never reaches the switch below.
    func decide(json: [String: Any]) throws -> AgentStatusUpdate? {
        if agent == .grok {
            return try decideGrok(json: json)
        }
        var update = AgentStatusUpdate()
        let isCodex = agent == .codex
        let lastMessage = AgentHookDetail.lastMessageDetail(json)

        /// The one rule for an event that ends a turn: report background while background work
        /// remains, report how the turn ended otherwise. Stop, StopFailure, Interrupt and the idle
        /// nudge all answer it the same way, so they all come through here and cannot drift apart
        /// as events are added. It also closes the turn, which is how a later sub-agent event
        /// tells background from working. On the Codex path, with work still counted, it asks
        /// for the status as it stood once the write landed (see
        /// AgentStatusUpdate.endingIfTasksFinished).
        func endTurn(running: Int, ending: AgentStatusUpdate.TurnEnding, detail: String) {
            if running > 0 {
                update.showBackground(detail: AgentHookDetail.backgroundDetail(count: running))
            } else {
                update.showEnded(ending, detail: detail)
            }
            update.turnOpen = false
            if isCodex, running > 0 {
                update.endingIfTasksFinished = (ending, detail)
            }
        }

        /// Claude Code only. Something happened in a sub-agent while work is or may be running:
        /// one of its tool calls, or one of several finishing. Sub-agents run the session's own
        /// hooks, so without this a background agent's every tool call would say “working” for a
        /// session whose turn is over. Which word fits depends on the turn flag, so it is read
        /// first, and the write carries what it assumed as a precondition.
        ///
        /// - Parameters:
        ///   - count: the count the payload reports, or nil when it reports none and the stored
        ///     count has to stand in.
        ///   - workingDetail: the detail for working, the one status this event would have set
        ///     before background existed.
        func showSubagentActivity(count: Int?, workingDetail: String) throws -> AgentStatusUpdate? {
            // The count is stored in a write of its own, never in the guarded display write
            // below: iTerm2 drops a guarded update whole, and a count lost with it would stay
            // stale until the next Stop, misleading StopFailure and the idle nudge in the
            // meantime. That write's answer is the status this decides from, so storing it
            // costs no more than the read it replaces.
            let current: CurrentAgentStatus?
            if let count {
                current = try storeBackgroundTaskCount(count)
            } else {
                current = try storedStatus()
            }
            var activity = AgentStatusUpdate()
            if let count, current == nil {
                // The store failed or its answer could not be read. The write below is
                // unguarded in that case, so the count can travel with it.
                activity.backgroundTasks = count
            }
            let running = count ?? current?.backgroundTasks ?? 0
            if current?.turnOpen == false {
                guard running > 0 else {
                    guard current?.status == "waiting" else {
                        // The turn is over and nothing is counted: a utility agent Claude Code
                        // runs at an idle prompt. Flashing working for it would be a false
                        // alarm.
                        return nil
                    }
                    // A sub-agent's permission prompt was answered and its tool ran, so the
                    // prompt is gone and an agent is at work, counted or not (a Claude Code
                    // too old to send background_tasks counts none). Nothing else would take
                    // waiting down.
                    activity.showBackground(detail: "")
                    activity.requiredTurnOpen = false
                    return activity
                }
                if count == nil, current?.status == "background" {
                    // A background agent's tool call while background already shows. This is
                    // the common case during a long wait, so it costs only the read.
                    return nil
                }
                activity.showBackground(detail: AgentHookDetail.backgroundDetail(count: running))
                activity.requiredTurnOpen = false
                return activity
            }
            // The turn is open, or the flag is unknown (hooks installed mid-session): working, as
            // before. This can land mid-turn, and re-asserting the status disowns whatever the
            // turn's last event asked to happen when the turn ends. Without re-arming, an Esc
            // between here and the next tool event would go unnoticed and leave the tab reading
            // “working.”
            activity.showWorking(detail: workingDetail)
            activity.expiresOnProgressEnd = true
            if current?.turnOpen == true {
                activity.requiredTurnOpen = true
            }
            return activity
        }

        /// Codex only. A tool call, which may be the session's own or a detached sub-agent's:
        /// Codex payloads do not say which. Working is right only while the turn is open, so the
        /// write requires it, which costs nothing extra for the session's own calls. A sub-agent
        /// working after the parent stopped finds the turn closed, and its write is dropped
        /// rather than flipping background to working until the next SubagentStop. The status
        /// that comes back says what to do instead.
        func showCodexToolActivity() throws -> AgentStatusUpdate? {
            var working = AgentStatusUpdate()
            working.showWorking(detail: "")
            working.requiredTurnOpen = true
            guard let after = try send(working) else {
                // it2 failed, or its answer could not be read. Nothing better to try.
                return nil
            }
            switch after.turnOpen {
            case true:
                return nil  // It landed.
            case nil:
                // No turn on record (hooks installed mid-session, or a resumed session): say
                // working, as before, until a prompt or a Stop sets the flag.
                var unguarded = AgentStatusUpdate()
                unguarded.showWorking(detail: "")
                return unguarded
            case false:
                // The parent's turn is over. With work counted, put background back if
                // something else replaced it, such as a sub-agent's permission prompt that was
                // granted: the tool ran, and the session is waiting on background work again.
                guard after.backgroundTasks > 0, after.status != "background" else {
                    return nil
                }
                var background = AgentStatusUpdate()
                background.showBackground(detail: AgentHookDetail.backgroundDetail(count: after.backgroundTasks))
                background.requiredTurnOpen = false
                return background
            }
        }

        if eventName == "PreToolUse" || eventName == "PostToolUse" {
            if isCodex {
                return try showCodexToolActivity()
            }
            // A sub-agent's tool call, not the session's own. Claude Code names the agent a hook
            // fired in with agent_id and leaves it out for the session's own calls.
            if json["agent_id"] is String {
                return try showSubagentActivity(count: nil, workingDetail: "")
            }
        }

        switch eventName {
        case "UserPromptSubmit", "PreToolUse", "PostToolUse":
            update.showWorking(detail: "")  // new turn / tool activity, so previous detail is stale
            update.expiresOnProgressEnd = true
            // A prompt opens the turn. On the Claude path the session's own tool calls
            // say so too, since they only happen inside a turn (a sub-agent's never
            // reach here), and that heals a flag something closed mid-turn by the next
            // tool call. Codex tool calls never reach here (see showCodexToolActivity):
            // nothing tells a sub-agent's from the session's, and one reopening the turn
            // after the parent stopped would keep its SubagentStop from reporting done.
            if eventName == "UserPromptSubmit" || !isCodex {
                update.turnOpen = true
            }
        case "PermissionRequest":
            update.showWaiting(detail: AgentHookDetail.permissionDetail(json))
            update.expiresOnProgressEnd = true
        case "Notification":
            let notificationType = json["notification_type"] as? String
            if notificationType == "idle_prompt" {
                // Verified against Claude Code 2.1.201: idle_prompt payloads do
                // NOT carry background_tasks, so read back the count the
                // Stop/SubagentStop handlers stored in iTerm2. Without the
                // fallback, the idle nudge (~60s after Stop) would flip a
                // working-because-background session to idle, resurrecting the
                // false-idle bug.
                let current = try storedStatus()
                let running = AgentHookDetail.backgroundTaskCount(json) ?? current?.backgroundTasks ?? 0
                // The nudge repeats a turn ending that Stop already reported. When
                // the tab still shows that ending, leave it: the nudge carries no
                // message, and re-sending done would replace Stop's with nothing,
                // or, after the user typed in the session and iTerm2 turned it
                // idle, put a result they have seen back at the top of the list.
                if running == 0, let shown = current?.status, ["done", "error", "idle"].contains(shown) {
                    return nil
                }
                // Re-assert the last message when the payload has one. It also
                // replaces a stale "N background tasks running" line from an earlier
                // Stop. Without a message, clear the detail instead:
                // an earlier Stop may have set "N background tasks running" and the
                // tasks have since finished without another Stop (background shell
                // commands end silently); leaving that line next to an idle dot would
                // be false. The cost is that Stop's last_assistant_message no longer
                // survives the nudge (2.1.201 idle_prompt payloads lack the message);
                // truthful-but-empty beats sticky-but-possibly-false.
                endTurn(running: running, ending: .done, detail: lastMessage)
                if current?.turnOpen == false {
                    // Decided from a read a round trip old. A prompt submitted since has
                    // reopened the turn and written working, and this would cover it and
                    // close the turn under it, so it lands only if the turn is still
                    // closed. A turn that reads open or unknown is one nothing closed (Esc
                    // fires no hook), and closing it is what the nudge is for.
                    update.requiredTurnOpen = false
                }
            } else {
                // Skip detail for permission_prompt (PermissionRequest carries it better).
                // Other subtypes (auth_success, elicitation_dialog, ...) get the message.
                var message: String? = nil
                if notificationType != "permission_prompt", let raw = json["message"] as? String {
                    message = AgentHookDetail.condense(raw)
                }
                update.showWaiting(detail: message)
                update.expiresOnProgressEnd = true
            }
        case "Stop":
            // Stop fires whenever the main loop finishes a turn, including while
            // background subagents (Agent tool with run_in_background) and
            // background Bash tasks keep working. In that case the session is not
            // meaningfully done: a completion watcher that trusts "done" here
            // fires on every between-subagents lull. background_tasks (Claude
            // Code 2.1.198+; shape verified against 2.1.201) lists the
            // still-running work; stay "working" until a Stop arrives with none.
            // Store the count in iTerm2 only when the payload actually carried
            // the field: on older Claude Code it never exists, and the stored
            // count correctly stays at its initial zero. Codex never sends the
            // field; its count is the one SubagentStart/SubagentStop keep in iTerm2.
            let running: Int
            if let counted = AgentHookDetail.backgroundTaskCount(json) {
                running = counted
                update.backgroundTasks = counted
            } else if isCodex {
                running = try storedBackgroundTaskCount()
            } else {
                running = 0
            }
            endTurn(running: running, ending: .done, detail: lastMessage)
        case "Interrupt":
            // Codex CLI only: Esc cancelled the turn and no Stop follows.
            guard isCodex else {
                return nil
            }
            // Codex gives Interrupt and SessionEnd one second by default, three at
            // most, while other events get 600. In-process the whole event is one
            // round trip however many it2 calls it makes, and tests/codex-hooks.json
            // asks for "timeout": 3 anyway. A hook killed partway through is
            // survivable: the display and the turn flag travel in one call (see
            // AgentStatusUpdate.turnOpen), so what survives is either nothing, a
            // turn that still looks open until the next prompt reopens it and its
            // Stop closes it, or a consistent close.
            // The count is kept: Esc interrupts only the root thread, a spawned
            // agent keeps running and its SubagentStop still arrives. One that dies
            // fires nothing, like a failed root turn, so the count stays high until
            // the next SessionStart zeroes it. Left alone deliberately: with the
            // increments and decrements atomic, that is the only way the count can
            // drift, it costs one per dead agent, and any guard against it would
            // have to decide that long-running background work has stopped without
            // being told, which is the mistake this count exists to avoid.
            endTurn(running: try storedBackgroundTaskCount(), ending: .idle, detail: "")
        case "SubagentStart":
            // Codex CLI only; Claude Code reports the count in Stop/SubagentStop.
            guard isCodex else {
                return nil
            }
            // Store the count but leave the display alone, for the same reason
            // SubagentStop does not re-assert "working": sub-agent events also fire for
            // internal utility agents while the session sits at the prompt, and a turn
            // that really did spawn one already showed "working" at PreToolUse.
            //
            // The increment rides on the one set-status this hook makes, so starting
            // a sub-agent costs a single it2 call and cannot lose a count against a
            // sibling starting at the same moment.
            update.backgroundTasksDelta = 1
        case "SubagentStop":
            // Fires when any subagent finishes, including background agents
            // completing while the main loop sits at the prompt, so it is the
            // only signal that updates the count between turns. The payload
            // still lists the agent that just stopped as "running" (verified on
            // 2.1.201), so exclude it by agent_id. Only re-assert "working"
            // while work remains: SubagentStop also fires for internal utility
            // agents while the session is genuinely idle, and flashing those as
            // "working" would create the inverse of the false-idle bug.
            let payloadCount = AgentHookDetail.backgroundTaskCount(json, excludingID: json["agent_id"] as? String)
            let remaining: Int
            var afterDecrement: CurrentAgentStatus? = nil
            if let payloadCount {
                remaining = payloadCount
                update.backgroundTasks = payloadCount
            } else if isCodex {
                // Decrementing has to happen before the display is decided, because
                // what the display should say depends on how many are left. Doing it
                // as its own call keeps the subtraction atomic; reading the count and
                // writing count-1 back would drop decrements whenever two sub-agents
                // finish together, and a dropped decrement pins the tab at "working"
                // for the rest of the session. The same call brings back the rest of
                // the status, so deciding the display costs no second round trip.
                guard let after = try changeBackgroundTaskCount(by: -1) else {
                    // The count is now unknown. Saying done here is the one thing that
                    // would be actively wrong, so change nothing.
                    return nil
                }
                remaining = after.backgroundTasks
                afterDecrement = after
                // The decrement already stored the new count, so nothing else goes
                // to iTerm2 unless the display has to change. That takes an explicit
                // closed turn: a flag iTerm2 has never been told (the hooks were
                // installed mid-session, or the session was resumed) reads as
                // unknown, and calling it closed would report done straight through
                // a running turn. It also takes a display that shows something other
                // than a turn that already ended (done, error, or the idle iTerm2
                // turns those into once the user types): the last one to finish
                // after the parent stopped is what left it at "working", or at
                // "waiting" if it asked permission on the way and was refused, and
                // nothing else will clear it. A utility agent Codex ran at an idle
                // prompt finds the turn's ending already shown, or finds nothing
                // displayed at all, and re-sending done would only replace the root
                // turn's last message with the utility agent's, or bring back a
                // result the user has already seen.
                // It says done whatever ended the parent turn (a failure, or Esc):
                // what finished here is background work whose result the user has
                // not seen yet, which is what done means. Carrying the parent's
                // ending this far would mean keeping it in iTerm2 like the count.
                // What was read is a round trip old by the time done lands, so the
                // write carries it as preconditions rather than trusting it.
                if remaining == 0, after.turnOpen == false, let shown = after.status,
                   !["done", "error", "idle"].contains(shown) {
                    update.showDone(detail: lastMessage)
                    update.onlyWhenFinished = true
                }
            } else {
                return nil  // No field: nothing to learn from this event.
            }
            if remaining > 0 {
                if !isCodex {
                    return try showSubagentActivity(
                        count: remaining,
                        workingDetail: AgentHookDetail.backgroundDetail(count: remaining))
                }
                // The decrement's answer says whether the parent's turn is over. Its
                // reading is a round trip old by the time this lands, so background
                // carries it as a precondition: a prompt submitted in between already
                // wrote "working", and the count is stored either way.
                if afterDecrement?.turnOpen == false {
                    update.showBackground(detail: AgentHookDetail.backgroundDetail(count: remaining))
                    update.requiredTurnOpen = false
                } else {
                    update.showWorking(detail: AgentHookDetail.backgroundDetail(count: remaining))
                    if afterDecrement?.turnOpen == true {
                        // Read as open a round trip ago. The parent's Stop may have closed
                        // the turn and written background since, and a late working would
                        // cover it with nothing left to put it back. An unknown flag stays
                        // unguarded: working is what it always said.
                        update.requiredTurnOpen = true
                    }
                }
                // A sibling that reached zero in the meantime already wrote done,
                // and this status would cover it with nothing left to clear it.
                update.endingIfTasksFinished = (.done, lastMessage)
            }
            // remaining == 0: last one done. Store the zero but change nothing
            // visible; the main loop wakes to process the results and its own
            // events (PostToolUse/Stop) report from here.
            //
            // Deliberately no expiry here either, and not merely because there is
            // no status to scope: sending one would make this an assertion rather
            // than bookkeeping, and iTerm2 treats a bookkeeping update as the one
            // thing that can release an expiration being held back by outstanding
            // background work. Asserting instead would cancel that expiration and
            // re-arm it for an operation that has already ended, so the tab would
            // sit on a stale status until the next turn.
        case "StopFailure":
            // The turn ended in an API error, but background tasks keep running
            // independently; apply the same gate as Stop so a failed turn does
            // not fake idleness during background work.
            let running: Int
            if let counted = AgentHookDetail.backgroundTaskCount(json) {
                running = counted
                update.backgroundTasks = counted
            } else {
                running = try storedBackgroundTaskCount()
            }
            endTurn(running: running, ending: .error, detail: "")
        case "SessionStart" where json["source"] as? String == "compact":
            // Not a session boundary: Claude Code fires it after compacting the
            // conversation, which can happen mid-turn, and background work survives it.
            // Resetting here would show idle and zero the count under a running turn,
            // and close the turn flag that tells background from working.
            return nil
        case "SessionStart", "SessionEnd":
            update.showIdle(detail: "")  // session boundary, wipe stale detail
            update.backgroundTasks = 0  // and the stored count with it
            update.turnOpen = false
        default:
            return nil
        }

        if isCodex {
            // See AgentStatusUpdate.expiresOnProgressEnd: the ring the hook asks for
            // on Codex's behalf would trip the expiration itself.
            update.expiresOnProgressEnd = false
        }
        return update
    }

    /// Grok. Event names and fields follow the hooks reference shipped with Grok
    /// (`10-hooks.md`). Payloads carry Claude's `hook_event_name` (PascalCase, which is what
    /// `readAgentHookEvent` requires) and Grok's own `hookEventName`.
    ///
    /// How this path differs from Claude Code and Codex CLI:
    ///   • A sub-agent event sets `agent_type` or `subagentType`. A top-level `grok --agent`
    ///     does not, so those fields, not `agent_id`, are the gate. A sub-agent's tool calls
    ///     and its Stop must not reopen or close the parent turn. SubagentStop always carries
    ///     the type, so it is handled before that gate.
    ///   • Waiting is a Notification whose type is `permission_prompt` (a tool prompt, a plan
    ///     approval, or a diff review), matched on the type. The condensed `message` is the
    ///     detail. The turn flag is left alone.
    ///   • Stop with `reason` `channel_closed` or `shutdown` is the session ending, alongside
    ///     SessionEnd, and must not flash done. A missing reason or `end_turn` is a real end.
    ///     `stop_hook_active` is true for a continuation and for the final fire, so a passive
    ///     hook cannot tell them apart and reports done; the continuation's next tool event
    ///     puts working back.
    ///   • StopCancelled replaces Stop when the turn does not finish (Ctrl+C, a declined
    ///     permission, a turn limit). Esc does not cancel a Grok turn. The report is dispatched
    ///     off the command loop and can arrive after the next UserPromptSubmit. There is no
    ///     prompt id on the status, so that late idle can cover the new turn until the next
    ///     tool event or the idle_prompt backstop. Nothing is written to disk to close the race.
    ///   • Background work is the `backgroundTasks` array on the payload. `sessionCrons` are
    ///     schedules, not running tasks, and are not counted. SubagentStart does not increment.
    ///     SubagentStop decrements only while the stored turn is closed, and does not trust the
    ///     payload's own task list as the parent's remaining count.
    ///   • No status expires on progress end, and no `--progress` is sent. Grok is not known to
    ///     draw the OSC 9;4 ring the expiration watches, and arming it would drop a permission
    ///     prompt if the ring stopped while the prompt was up.
    ///   • SessionStart does not fire for compaction or for a sub-agent's own session. A
    ///     SessionEnd that names a sub-agent must not idle the parent tab.
    private func decideGrok(json: [String: Any]) throws -> AgentStatusUpdate? {
        var update = AgentStatusUpdate()

        func isSubagent() -> Bool {
            func present(_ key: String) -> Bool {
                guard let value = json[key] as? String else {
                    return false
                }
                return !value.isEmpty
            }
            return present("agent_type") || present("subagentType")
        }

        /// Report background while work remains, and how the turn ended otherwise. Closes the turn.
        /// A count taken from the payload is stored; a count only read back is not rewritten.
        func endTurn(running: Int, ending: AgentStatusUpdate.TurnEnding, detail: String) {
            if running > 0 {
                update.showBackground(detail: AgentHookDetail.backgroundDetail(count: running))
            } else {
                update.showEnded(ending, detail: detail)
            }
            update.turnOpen = false
        }

        /// The payload's task count, stored on the update, or nil when the list is absent.
        func countedTasks() -> Int? {
            guard let counted = AgentHookDetail.backgroundTaskCount(json) else {
                return nil
            }
            update.backgroundTasks = counted
            return counted
        }

        func failureDetail() -> String {
            let message = AgentHookDetail.lastMessageDetail(json)
            if !message.isEmpty {
                return message
            }
            let raw = (json["error_details"] as? String) ?? (json["errorDetails"] as? String) ?? ""
            return AgentHookDetail.condense(raw)
        }

        switch eventName {
        case "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure":
            guard !isSubagent() else {
                return nil
            }
            update.showWorking(detail: "")
            update.turnOpen = true
        case "PermissionDenied":
            // The turn goes on. The next tool event stays working. A denial that ends the turn
            // arrives as StopCancelled.
            return nil
        case "Notification":
            let notificationType = (json["notification_type"] as? String) ?? (json["notificationType"] as? String)
            if notificationType == "permission_prompt" {
                // Shown for a sub-agent too: the prompt is in this tab. The turn flag stays as it was.
                let message = (json["message"] as? String).map { AgentHookDetail.condense($0) }
                update.showWaiting(detail: message)
            } else if notificationType == "idle_prompt" {
                guard !isSubagent() else {
                    return nil
                }
                // Same backstop as Claude's idle nudge, without an expiration. A nudge whose
                // payload has no task list reads the count Stop stored.
                let current = try storedStatus()
                let running = AgentHookDetail.backgroundTaskCount(json) ?? current?.backgroundTasks ?? 0
                if running == 0, let shown = current?.status, ["done", "error", "idle"].contains(shown) {
                    return nil
                }
                endTurn(running: running, ending: .done, detail: AgentHookDetail.lastMessageDetail(json))
                if current?.turnOpen == false {
                    update.requiredTurnOpen = false
                }
            } else {
                // task_complete, auth, and the rest are not a turn boundary.
                return nil
            }
        case "Stop":
            guard !isSubagent() else {
                return nil
            }
            let reason = json["reason"] as? String
            if reason == "channel_closed" || reason == "shutdown" {
                return nil
            }
            // Absent list: nothing to store, same as a Claude Code Stop from before the field
            // existed. An empty list stores zero.
            endTurn(running: countedTasks() ?? 0, ending: .done, detail: AgentHookDetail.lastMessageDetail(json))
        case "StopFailure":
            guard !isSubagent() else {
                return nil
            }
            // A missing list must not zero a count the payload never mentioned.
            let running: Int
            if let counted = countedTasks() {
                running = counted
            } else {
                running = try storedBackgroundTaskCount()
            }
            endTurn(running: running, ending: .error, detail: failureDetail())
        case "StopCancelled":
            guard !isSubagent() else {
                return nil
            }
            // Keep a count the payload did not mention. Zero only when it sent a list.
            let running: Int
            if let counted = countedTasks() {
                running = counted
            } else {
                running = try storedBackgroundTaskCount()
            }
            endTurn(running: running, ending: .idle, detail: "")
        case "SubagentStart":
            // The parent's Stop carries the count. Incrementing here would double it.
            return nil
        case "SubagentStop":
            // Fires inside the sub-agent, so the sub-agent gate above does not apply. While the
            // parent turn is open, Stop or the next tool event will say what the tab shows.
            guard let current = try storedStatus(), current.turnOpen == false else {
                return nil
            }
            // The payload's backgroundTasks describe the sub-agent, not the parent. The parent's
            // count lives in iTerm2. A failed read changes nothing.
            guard let after = try changeBackgroundTaskCount(by: -1) else {
                return nil
            }
            if after.backgroundTasks > 0 {
                update.showBackground(detail: AgentHookDetail.backgroundDetail(count: after.backgroundTasks))
                update.requiredTurnOpen = false
            } else if let shown = after.status, !["done", "error", "idle"].contains(shown) {
                update.showDone(detail: AgentHookDetail.lastMessageDetail(json))
                update.onlyWhenFinished = true
            } else {
                // The delta already landed. A utility sub-agent at a finished prompt must not
                // replace the parent's last message.
                return nil
            }
        case "SessionStart", "SessionEnd":
            guard !isSubagent() else {
                return nil
            }
            update.showIdle(detail: "")
            update.backgroundTasks = 0
            update.turnOpen = false
        default:
            return nil
        }
        return update
    }
}

/// What a hook event says about which conversation is running in the session. iTerm2 keeps it with
/// the session's restorable state so that, when a restart kills the agent, it can offer to resume
/// the conversation in the restored session.
enum AgentConversationChange: Equatable {
    /// A conversation started, or the session switched to another one (`/clear`, `/resume`).
    /// Resuming keeps the ID, which is how iTerm2 knows to bring back what a workgroup showed for
    /// it. A compaction is not a start: it happens mid-conversation and keeps the ID anyway.
    /// `transcript` is the file the agent keeps it in, when the hook said. The agent writes it
    /// only once the conversation has a message, and until then there is nothing to resume.
    case started(conversationID: String, directory: String?, transcript: String?)
    /// The conversation ended. The session no longer runs it, so a workgroup entered there later
    /// shouldn't bring back its browser page. Named rather than cleared: on /clear this end and
    /// the new conversation's start are separate hook processes, and the end may arrive last.
    /// `userQuit` says the user quit on purpose, so there is nothing to offer to resume either.
    case ended(conversationID: String, userQuit: Bool)

    /// The SessionEnd reasons that mean the user quit on purpose. SessionEnd also fires when the
    /// agent is killed, including while macOS shuts down (issue 13106), and forgetting the
    /// conversation for resuming then would defeat the purpose: the state iTerm2 saves on the way
    /// down would no longer name it. Claude Code's “clear” and “resume” are followed by a
    /// SessionStart that names the new conversation. “exit” is Codex CLI's.
    static let userExitReasons: Set<String> = ["prompt_input_exit", "logout", "exit"]

    /// nil when the event changes nothing.
    static func from(eventName: String, json: [String: Any]) -> AgentConversationChange? {
        switch eventName {
        case "SessionStart":
            // Compaction keeps the conversation, so there is nothing new to say.
            guard json["source"] as? String != "compact",
                  let conversationID = json["session_id"] as? String,
                  !conversationID.isEmpty else {
                return nil
            }
            let directory = (json["cwd"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let transcript = (json["transcript_path"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .started(conversationID: conversationID, directory: directory, transcript: transcript)
        case "SessionEnd":
            guard let conversationID = json["session_id"] as? String, !conversationID.isEmpty else {
                return nil
            }
            let reason = json["reason"] as? String
            return .ended(conversationID: conversationID,
                          userQuit: reason.map { userExitReasons.contains($0) } ?? false)
        default:
            return nil
        }
    }
}
