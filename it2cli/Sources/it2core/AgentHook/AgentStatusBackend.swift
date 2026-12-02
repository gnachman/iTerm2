import Foundation
#if canImport(ProtobufRuntime)
import ProtobufRuntime  // standalone SwiftPM build; in-app the types come via the bridging header
#endif

// Saying what a hook event decided: the it2 invocations it takes, and where they go.

/// What one it2 invocation produced.
struct AgentHookCommandResult: Equatable {
    var status: Int32
    var stdout: String
    var stderr: String
}

/// Runs the it2 invocations the hook decides on. The production backend runs them through this
/// process's own command tree; tests substitute one that records the argv and keeps the state
/// iTerm2 would keep.
protocol AgentStatusBackend {
    /// Run `argv` (an it2 command line without the executable) and wait. nil means it could not
    /// be run at all. Throws only when the backend cannot continue at all, which the production
    /// backend never does.
    func run(_ argv: [String]) throws -> AgentHookCommandResult?
}

/// What iTerm2 holds for the session, as `it2 set-status --json` and `it2 session get-status`
/// print it.
struct CurrentAgentStatus {
    /// nil when nothing is displayed.
    var status: String?
    var backgroundTasks: Int
    /// nil when no hook has told iTerm2 about a turn yet.
    var turnOpen: Bool?

    init?(json: String) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let count = object["background_tasks"] as? Int else {
            return nil
        }
        status = object["status"] as? String
        backgroundTasks = max(0, count)
        turnOpen = object["turn_open"] as? Bool
    }
}

/// Handles one hook event end to end: which session, what to say, saying it. This is the whole of
/// what `it2 handle-agent-hook` does once it has its inputs, kept free of the command tree so the
/// scenarios can drive it against a fake backend.
enum AgentHookHandler {
    /// - Parameters:
    ///   - payload: the hook's JSON, as the agent wrote it to the hook's stdin.
    ///   - environment: the hook's environment, wherever it ran.
    ///   - report: the hook's stderr, one line at a time. A hook prints nothing on stdout but
    ///     what `emit` gets: Codex rejects non-JSON stdout from some events, and Claude Code
    ///     feeds it to the model.
    ///   - emit: the hook's stdout, or nil to say nothing there. Claude Code's UserPromptSubmit
    ///     and SubagentStart get the instructions iTerm2 has for the agent, as added
    ///     context, when there are any (see agentInstructionsOutput).
    ///   - runMode: how the agent that ran the hook was invoked. Asked only at session
    ///     boundaries and when there are instructions, since finding out reads the process table.
    static func handle(payload: Data,
                       agent: AgentKind,
                       environment: [String: String],
                       originSessionID: String? = nil,
                       inProcess: Bool = false,
                       backend: AgentStatusBackend,
                       report: @escaping (String) -> Void,
                       emit: ((String) -> Void)? = nil,
                       runMode: () -> AgentRunMode = { .undetermined }) throws {
        guard let event = readAgentHookEvent(payload) else {
            return
        }
        guard let address = resolveAgentHookAddress(environment: environment,
                                                    originSessionID: originSessionID,
                                                    inProcess: inProcess) else {
            return
        }
        let runner = AgentHookRunner(address: address,
                                     eventName: event.name,
                                     agent: agent,
                                     backend: backend,
                                     report: report)
        // The conversation report below is independent of the status, so it goes even if the
        // status update fails; that failure is rethrown afterward.
        var statusError: Error?
        do {
            if let update = try runner.decide(json: event.json), !update.isEmpty {
                try runner.send(update)
            }
            // Otherwise there is nothing to say. This happens on a Codex SubagentStop that leaves
            // work running: the decrement already stored the new count and the display is
            // deliberately unchanged, so there is no reason to spend another round trip on a
            // set-status carrying only an address.
        } catch {
            statusError = error
        }

        // Every prompt, not only the first: text in the agent's context at the start of a
        // conversation can lose out to a skill's instructions once one takes over a turn, and the
        // workgroup may gain or lose its browser mid-conversation. Every sub-agent too: a skill
        // with `context: fork`, such as /code-review, does its work in one, and a sub-agent never
        // sees what was added to the main conversation. Best effort, like the conversation
        // report: an iTerm2 too old to have instructions refuses the call, and the prompt must go
        // ahead regardless. Codex is left out until it is known to take added context this way.
        //
        // A one-off run (claude -p) still gets the global prompt, but not the browser
        // instructions: it is often started from inside an interactive agent's session, and must
        // not move the browser away from the page that agent is showing. Finding out reads the
        // process table, so it is asked only when there is something to say, and only a one-off
        // run pays for a second round trip.
        if let emit, agent == .claude, Self.instructionEvents.contains(event.name),
           let everything = try? runner.agentInstructions() {
            let text = runMode() == .headless ? try? runner.agentInstructions(browser: false) : everything
            if let text, let output = agentInstructionsOutput(eventName: event.name, instructions: text) {
                emit(output)
            }
        }

        // Best effort (see noteConversation): its failure must neither fail a hook whose status
        // update worked nor hide the status update's own failure. Only session boundaries get
        // here, so this costs one more round trip per conversation, not per tool call. A one-off
        // run (claude -p, codex exec) says nothing either way: it is not worth resuming or
        // remembering a browser page for, and it is often started from inside an interactive
        // agent, whose conversation it must not replace or end.
        if let change = AgentConversationChange.from(eventName: event.name, json: event.json),
           runMode() != .headless {
            try? runner.noteConversation(change)
        }
        if let statusError {
            throw statusError
        }
    }

    /// The Claude Code events whose hooks can add to the model's context and get iTerm2's
    /// instructions: a prompt in the main conversation, and the start of a sub-agent.
    static let instructionEvents: Set<String> = ["UserPromptSubmit", "SubagentStart"]

    /// What a Claude Code hook prints on stdout to add `instructions` to the model's context for
    /// `eventName`, or nil when there is nothing to add.
    static func agentInstructionsOutput(eventName: String, instructions: String) -> String? {
        guard !instructions.isEmpty else {
            return nil
        }
        let object: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": eventName,
                "additionalContext": instructions
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

/// Builds the it2 invocations for one hook event and runs them, deciding when a failure is worth
/// a word.
final class AgentHookRunner {
    let address: AgentHookAddress
    let eventName: String
    let agent: AgentKind
    private let backend: AgentStatusBackend
    private let report: (String) -> Void
    // Whether this event may report trouble.
    //
    // A pane that will not resolve -- a tmux session iTerm2 is not attached to, or version skew
    // after an in-place update -- is a real failure for a script but must not be reported once per
    // tool call. So the per-tool-call events ask it2 for silence, and the two session boundaries
    // do not. The condition is persistent when it happens at all, so it is already true at
    // SessionStart: the user still learns about it, once at each end of the session, instead of
    // on every tool call or never. The hook keeps no state, so the event name is the only budget
    // available.
    private let isSessionBoundary: Bool
    private let quietArgs: [String]
    // Set once iTerm2 has refused a write for carrying --agent, which one from before the flag
    // existed does. The rest of this event's writes go without it.
    private var agentFlagRefused = false

    init(address: AgentHookAddress,
         eventName: String,
         agent: AgentKind,
         backend: AgentStatusBackend,
         report: @escaping (String) -> Void) {
        self.address = address
        self.eventName = eventName
        self.agent = agent
        self.backend = backend
        self.report = report
        self.isSessionBoundary = (eventName == "SessionStart" || eventName == "SessionEnd")
        self.quietArgs = self.isSessionBoundary ? [] : ["--quiet-if-unresolved"]
    }

    /// Apply an update. Every field is presence-gated, so an event that has nothing to say about a
    /// field leaves it alone rather than clearing it. One it2 invocation carries everything: the
    /// visible status, the parked background-task count and turn flag, the preconditions, the
    /// expiration, and for Codex the progress ring, because iTerm2 needs to see the count and the
    /// assertion together to decide whether an update is bookkeeping, and a ring that travels with
    /// a guarded update is dropped along with it.
    ///
    /// Returns the status as it stood once the update landed, or was dropped, when the update
    /// asked for it (see AgentStatusUpdate.endingIfTasksFinished) or carried a precondition, so
    /// the caller can tell which happened. nil otherwise, including when it2 could not be run
    /// or its answer could not be read.
    @discardableResult
    func send(_ update: AgentStatusUpdate) throws -> CurrentAgentStatus? {
        var statusArgs = [String]()
        if let status = update.status {
            statusArgs += shortcutOptionArgs("--status", status)
        }
        if let dotColor = update.dotColor {
            statusArgs += shortcutOptionArgs("--dot-color", dotColor)
        }
        if let textColor = update.textColor {
            statusArgs += shortcutOptionArgs("--text-color", textColor)
        }
        // Progress ring on the tab (OSC 9;4). Claude Code emits it itself, Codex CLI does not, so
        // the hook asks iTerm2 to draw it for the session in the same update. Working runs the
        // ring, and so does background, since work the session started is still running, the
        // way Claude Code keeps its own spinner going while it waits on background agents.
        // Waiting and idle stop it, including the stopped state for a permission prompt.
        if agent == .codex, let status = update.status {
            let running = status == "working" || status == "background"
            statusArgs += shortcutOptionArgs("--progress", running ? "running" : "stopped")
        }
        // Pass --detail only when the hook has an opinion; empty string explicitly clears.
        if let detail = update.detail {
            statusArgs += shortcutOptionArgs("--detail", detail)
        }
        if let backgroundTasks = update.backgroundTasks {
            statusArgs += shortcutOptionArgs("--background-tasks", String(backgroundTasks))
        }
        if let delta = update.backgroundTasksDelta {
            statusArgs += shortcutOptionArgs("--background-tasks-delta", String(delta))
        }
        if let turnOpen = update.turnOpen {
            statusArgs += shortcutOptionArgs("--turn-open", String(turnOpen))
        }
        if update.onlyWhenFinished {
            statusArgs += shortcutOptionArgs("--if-turn-open", "false")
            statusArgs += shortcutOptionArgs("--if-background-tasks", "0")
        } else if let required = update.requiredTurnOpen {
            statusArgs += shortcutOptionArgs("--if-turn-open", String(required))
        }
        if update.expiresOnProgressEnd {
            statusArgs += shortcutOptionArgs("--expires-on", "progress-end")
            statusArgs += shortcutOptionArgs("--then-status", "idle")
            statusArgs += shortcutOptionArgs("--then-dot-color", AgentHookPalette.idleDot)
            statusArgs += shortcutOptionArgs("--then-text-color", AgentHookPalette.idleText)
            statusArgs += shortcutOptionArgs("--then-detail", "")
        }
        guard !statusArgs.isEmpty else {
            return nil
        }
        // A guarded update may be dropped, and the status that comes back is how to tell.
        let wantStatus = update.endingIfTasksFinished != nil
        let guarded = update.onlyWhenFinished || update.requiredTurnOpen != nil
        if wantStatus || guarded {
            statusArgs.append("--json")
        }

        let output = try run(["set-status"] + address.args + quietArgs + statusArgs)
        guard let output, wantStatus || guarded else {
            return nil
        }
        let after = CurrentAgentStatus(json: output)

        // Any sub-agent finishing from here on sees this write and reports done itself. One that
        // finished before it landed could not, or was covered by it; the status that came back
        // with the write says whether one did.
        if let (ending, detail) = update.endingIfTasksFinished,
           let after, after.backgroundTasks == 0, after.turnOpen == false {
            var ended = AgentStatusUpdate()
            ended.showEnded(ending, detail: detail)
            ended.onlyWhenFinished = true
            try send(ended)
        }
        return after
    }

    /// Tell iTerm2 which conversation the session now runs, or that it ended. Quiet and best
    /// effort: an iTerm2 from before set-agent-conversation existed refuses it, and that costs
    /// nothing but the restored browser page and the offer to resume, so it is never reported.
    func noteConversation(_ change: AgentConversationChange) throws {
        var args = ["session", "set-agent-conversation"] + address.args + ["--quiet-if-unresolved"]
        let conversationID: String
        switch change {
        case let .started(id, directory, transcript):
            conversationID = id
            args += shortcutOptionArgs("--agent", agent.rawValue)
            if let directory {
                args += shortcutOptionArgs("--directory", directory)
            }
            if let transcript {
                args += shortcutOptionArgs("--transcript", transcript)
            }
        case let .ended(id, userQuit):
            conversationID = id
            args += ["--ended"] + (userQuit ? ["--quit"] : [])
        }
        _ = try backend.run(args + ["--", conversationID])
    }

    /// The instructions iTerm2 has for an agent in this session, or nil if there are
    /// none or they could not be fetched. Without `browser`, the ones for showing pages in
    /// the workgroup's browser are left out.
    func agentInstructions(browser: Bool = true) throws -> String? {
        // Newlines only: the prompt is the user's text, and an indented first line (a list,
        // say) must keep its indentation.
        let flags = browser ? [] : ["--no-browser"]
        guard let text = try quietOutput(["session", "agent-instructions"] + flags + address.args,
                                         trimming: .newlines),
              !text.isEmpty else {
            return nil
        }
        return text
    }

    /// Ask iTerm2 for the stored count. 0 when unavailable for any reason (no stored value, session
    /// gone, it2 failed): the safe default, since it just restores the pre-background-awareness
    /// behavior.
    func storedBackgroundTaskCount() throws -> Int {
        guard let output = try quietOutput(["session", "get-background-tasks"] + address.args),
              let count = Int(output) else {
            return 0
        }
        return max(0, count)
    }

    /// The status iTerm2 holds for the session, or nil when it could not be read.
    func storedStatus() throws -> CurrentAgentStatus? {
        guard let output = try quietOutput(["session", "get-status"] + address.args) else {
            return nil
        }
        return CurrentAgentStatus(json: output)
    }

    /// Adds to the stored background-task count and returns the status as it stands afterwards, or
    /// nil if the call failed or its answer could not be read. One it2 round trip, and atomic:
    /// iTerm2 applies the delta where the count lives, so two hooks changing it at once cannot
    /// lose one.
    func changeBackgroundTaskCount(by delta: Int) throws -> CurrentAgentStatus? {
        return try writeCountReturningStatus(shortcutOptionArgs("--background-tasks-delta", String(delta)))
    }

    /// Stores the background-task count and returns the status as it stands afterwards, or nil
    /// if the call failed or its answer could not be read. Unguarded and with nothing displayed,
    /// so it always lands, and one round trip, like a read.
    func storeBackgroundTaskCount(_ count: Int) throws -> CurrentAgentStatus? {
        return try writeCountReturningStatus(shortcutOptionArgs("--background-tasks", String(count)))
    }

    private func writeCountReturningStatus(_ countArgs: [String]) throws -> CurrentAgentStatus? {
        guard let output = try quietOutput(["set-status"] + address.args + countArgs + ["--json"],
                                           isStatusWrite: true) else {
            return nil
        }
        return CurrentAgentStatus(json: output)
    }

    /// Trimmed stdout of an it2 subcommand, or nil if it failed. Always quiet: these reads happen
    /// mid-turn and a failure is not worth a word; each caller has a safe default instead.
    private func quietOutput(_ arguments: [String],
                             isStatusWrite: Bool = false,
                             trimming: CharacterSet = .whitespacesAndNewlines) throws -> String? {
        let argv = arguments + ["--quiet-if-unresolved"]
        guard let result = try isStatusWrite ? runStatusWrite(argv) : backend.run(argv), result.status == 0 else {
            return nil
        }
        return result.stdout.trimmingCharacters(in: trimming)
    }

    /// Runs a set-status, naming the agent whose hook this is so iTerm2 can tell the write from
    /// anyone else's: it ignores Claude Code's hook in a session where Claude Code reports its own
    /// status.
    ///
    /// The it2 beside a hook is the newest installed, and the iTerm2 it reaches may be older and
    /// refuse a function call with an argument it does not know, changing nothing. That refusal
    /// names the call, arguments in order, so the flag's own name right after the function's is
    /// the mark of it. The write is then made again without the flag.
    private func runStatusWrite(_ argv: [String]) throws -> AgentHookCommandResult? {
        if agentFlagRefused {
            return try backend.run(argv)
        }
        let result = try backend.run(argv + shortcutOptionArgs("--agent", agent.rawValue))
        guard let result, result.status != 0, result.stderr.contains("set_session_status(agent") else {
            return result
        }
        agentFlagRefused = true
        return try backend.run(argv)
    }

    /// Run it2 and wait. Returns its trimmed stdout, or nil when it failed. Failures are reported on
    /// stderr but never fail the hook: a status update is cosmetic, and failing the hook over one
    /// would disrupt the session it is describing.
    ///
    /// What reaches here depends on the event, because quietArgs does. Per-tool-call events pass
    /// --quiet-if-unresolved, so an unresolved pane writes nothing and exits 0 there, and only the
    /// unexpected surfaces: a connection error, a usage error, the API being off. The two session
    /// boundaries do not pass it, so an unresolved pane is reported there too -- deliberately, so a
    /// persistent problem is discoverable once at each end of the session rather than never.
    private func run(_ arguments: [String]) throws -> String? {
        guard let result = try runStatusWrite(arguments) else {
            report("handle-agent-hook: could not run it2")
            return nil
        }
        guard result.status != 0 else {
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Report at session boundaries only. The failures a user actually hits here are
        // persistent, not one-off: the API preference turned off, the socket gone, or version
        // skew after an in-place update. Reporting per event would put the same lines in the
        // transcript several times per tool call for the rest of the session, which is the
        // disruption this program exists to avoid. Reporting at the boundary keeps a real problem
        // discoverable, since these conditions are already true at SessionStart, without
        // repeating it.
        guard isSessionBoundary else {
            return nil
        }
        for line in result.stderr.split(separator: "\n", omittingEmptySubsequences: true) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                report(text)
            }
        }
        report("handle-agent-hook: it2 exited \(result.status) for \(eventName)")
        return nil
    }
}

// MARK: - Production backend

/// Runs the hook's it2 invocations through this process's own command tree, so the whole event is
/// one process locally and one round trip over ssh. Output is captured rather than passed through:
/// without --json it is chatter ("Session status updated.") that nothing consumes, and with --json
/// it is the status the call was asked for.
final class It2AgentStatusBackend: AgentStatusBackend {
    private let parent: IT2Context
    private let clients: SharedAPIClientFactory

    init(parent: IT2Context) {
        self.parent = parent
        self.clients = SharedAPIClientFactory(base: parent.makeClient)
    }

    func run(_ argv: [String]) throws -> AgentHookCommandResult? {
        var out: [String] = []
        var err: [String] = []
        let child = IT2Context(
            out: { out.append($0) },
            err: { err.append($0) },
            confirm: parent.confirm,
            makeClient: { [clients] in try clients.make() },
            installsSignalHandlers: false,
            isRemote: parent.isRemote,
            originIdentifier: parent.originIdentifier,
            // Inherited, or the hook's own sub-invocations would lose the default target and
            // fall back to whatever the user is looking at.
            originSessionID: parent.originSessionID,
            stdin: { Data() },
            environment: parent.environment
        )
        let status = runToExitCode(argv, child)
        return AgentHookCommandResult(status: status,
                                      stdout: out.joined(separator: "\n"),
                                      stderr: err.map { $0 + "\n" }.joined())
    }

    /// Close the connection the invocations shared. Idempotent.
    func finish() {
        clients.disconnect()
    }
}

/// Hands out API clients that share one connection, so several commands run back to back cost one
/// connect, and so that a command's own `disconnect()` (every command calls it when it is done)
/// does not tear down the connection the next command needs. Embedded in iTerm2 that connection
/// is the one channel the remote invocation has, and disconnecting it would end the invocation.
final class SharedAPIClientFactory {
    private let base: () throws -> APIClient
    private var shared: APIClient?
    // Why connecting failed, so the rest of the commands in this event fail at once rather than
    // each repeating the attempt (and its permission check, which can take seconds under load).
    private var connectError: Error?

    init(base: @escaping () throws -> APIClient) {
        self.base = base
    }

    func make() throws -> APIClient {
        if let connectError {
            throw connectError
        }
        if shared == nil {
            do {
                shared = try base()
            } catch {
                connectError = error
                throw error
            }
        }
        let client = APIClient(channel: NonDisconnectingChannel(shared!.channel))
        // Each sub-command gets a FRESH client over the shared channel, so anything that is not
        // carried here is silently lost. originSessionID is how a remote call with no explicit
        // target finds the session it arrived on; without it the hook's own sub-invocations
        // would fall back to the focused session, which is the misdelivery this prevents.
        client.originSessionID = shared!.originSessionID
        client.callerEnvironment = shared!.callerEnvironment
        client.originIdentifier = shared!.originIdentifier
        return client
    }

    func disconnect() {
        shared?.disconnect()
        shared = nil
        connectError = nil
    }
}

/// An APIChannel whose `disconnect()` does nothing, for clients that borrow a shared connection.
private final class NonDisconnectingChannel: APIChannel {
    private let inner: APIChannel

    init(_ inner: APIChannel) {
        self.inner = inner
    }

    func send(_ request: ITMClientOriginatedMessage) throws {
        try inner.send(request)
    }

    func receiveMessage() throws -> ITMServerOriginatedMessage {
        return try inner.receiveMessage()
    }

    func disconnect() {
    }
}
