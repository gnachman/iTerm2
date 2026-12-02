import XCTest
@testable import it2core

// The instructions handle-agent-hook adds to Claude Code's context on every prompt and in every
// sub-agent: the prompt iTerm2 has for agents in the session (in Settings), which can say how to
// show pages in a workgroup's browser.
final class AgentHookInstructionsTests: XCTestCase {
    private static let environment = ["TERM_SESSION_ID": "w0t0p0:ABC", "IT2_SOCK": "/tmp/unused.sock"]
    private static let instructions = "Show pages in the browser. Run this:\nit2 session set-var --peer-name Browser user.browserURL '<URL>'"
    private static let instructionsCall = ["session", "agent-instructions", "--session=ABC", "--quiet-if-unresolved"]

    private func payload(_ event: String) -> Data {
        return Data(#"{"hook_event_name":"\#(event)","session_id":"s"}"#.utf8)
    }

    /// Runs one hook event and returns what went to stdout and what the fake was asked.
    private func run(_ event: String,
                     agent: AgentKind = .claude,
                     instructions: String?,
                     withoutBrowser: String? = nil,
                     emits: Bool = true,
                     environment: [String: String] = environment,
                     runMode: @escaping () -> AgentRunMode = { .undetermined }) throws -> (stdout: [String], calls: [[String]]) {
        let backend = FakeAgentStatusBackend()
        backend.agentInstructions = instructions
        backend.agentInstructionsWithoutBrowser = withoutBrowser
        var stdout: [String] = []
        var stderr: [String] = []
        try AgentHookHandler.handle(payload: payload(event),
                                    agent: agent,
                                    environment: environment,
                                    backend: backend,
                                    report: { stderr.append($0) },
                                    emit: emits ? { stdout.append($0) } : nil,
                                    runMode: runMode)
        XCTAssertEqual(stderr, [], "fetching instructions never reports trouble")
        return (stdout, backend.calls)
    }

    private func decoded(_ line: String) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        return try XCTUnwrap(object?["hookSpecificOutput"] as? [String: Any])
    }

    func testPromptGetsInstructionsAsAddedContext() throws {
        let (stdout, calls) = try run("UserPromptSubmit", instructions: Self.instructions)
        XCTAssertEqual(calls.filter { $0.first == "session" }, [Self.instructionsCall])
        XCTAssertEqual(stdout.count, 1)
        let output = try decoded(XCTUnwrap(stdout.first))
        XCTAssertEqual(output["hookEventName"] as? String, "UserPromptSubmit")
        XCTAssertEqual(output["additionalContext"] as? String, Self.instructions)
    }

    // Inside tmux the instructions are looked up for the pane, as the status is.
    func testInsideTmuxInstructionsAreForThePane() throws {
        let (_, calls) = try run("UserPromptSubmit",
                                 instructions: Self.instructions,
                                 environment: ["TERM_SESSION_ID": "w0t0p0:IGNORED",
                                               "TMUX": "/private/tmp/tmux-501/default,52533,0",
                                               "TMUX_PANE": "%3",
                                               "IT2_SOCK": "/tmp/unused.sock"])
        XCTAssertEqual(calls.filter { $0.first == "session" },
                       [["session", "agent-instructions",
                         "--tmux=/private/tmp/tmux-501/default,52533,0", "--tmux-pane=%3",
                         "--quiet-if-unresolved"]])
    }

    func testNoInstructionsMeansNothingOnStdout() throws {
        let (stdout, calls) = try run("UserPromptSubmit", instructions: "")
        XCTAssertEqual(calls.filter { $0.first == "session" }, [Self.instructionsCall])
        XCTAssertEqual(stdout, [])
    }

    // An iTerm2 from before the built-in function refuses the call. The prompt goes ahead with
    // nothing added and nothing reported.
    func testOlderITerm2MeansNothingOnStdout() throws {
        let (stdout, calls) = try run("UserPromptSubmit", instructions: nil)
        XCTAssertEqual(calls.filter { $0.first == "session" }, [Self.instructionsCall])
        XCTAssertEqual(stdout, [])
    }

    // A skill with `context: fork`, such as /code-review, runs in a sub-agent that never sees what
    // UserPromptSubmit added to the main conversation. SubagentStart's added context reaches it
    // (verified against Claude Code 2.1.334 with a forked skill).
    func testSubagentGetsInstructionsAsAddedContext() throws {
        let (stdout, calls) = try run("SubagentStart", instructions: Self.instructions)
        XCTAssertEqual(calls.filter { $0.first == "session" }, [Self.instructionsCall])
        XCTAssertEqual(stdout.count, 1)
        let output = try decoded(XCTUnwrap(stdout.first))
        XCTAssertEqual(output["hookEventName"] as? String, "SubagentStart")
        XCTAssertEqual(output["additionalContext"] as? String, Self.instructions)
    }

    // Claude Code reports its sub-agent count in Stop and SubagentStop, so starting one leaves
    // the status alone: the instructions are the only call.
    func testSubagentStartSetsNoStatus() throws {
        let (_, calls) = try run("SubagentStart", instructions: Self.instructions)
        XCTAssertEqual(calls, [Self.instructionsCall])
    }

    func testSubagentWithoutInstructionsGetsNothing() throws {
        for answer in ["", nil] as [String?] {
            let (stdout, _) = try run("SubagentStart", instructions: answer)
            XCTAssertEqual(stdout, [])
        }
    }

    // Codex counts its sub-agents at SubagentStart, and is left out of added context.
    func testCodexSubagentDoesNotAskForInstructions() throws {
        let (stdout, calls) = try run("SubagentStart", agent: .codex, instructions: Self.instructions)
        XCTAssertFalse(calls.contains(Self.instructionsCall))
        XCTAssertEqual(stdout, [])
    }

    // Only prompts and sub-agents: other events would repeat the instructions on every tool call.
    func testOtherEventsDoNotAskForInstructions() throws {
        for event in ["SessionStart", "PreToolUse", "PostToolUse", "Stop", "SubagentStop", "Notification", "SessionEnd"] {
            let (stdout, calls) = try run(event, instructions: Self.instructions)
            XCTAssertFalse(calls.contains(Self.instructionsCall), event)
            XCTAssertEqual(stdout, [], event)
        }
    }

    // Codex rejects non-JSON stdout from some events, and whether it takes added context this way
    // is unverified.
    func testCodexDoesNotAskForInstructions() throws {
        let (stdout, calls) = try run("UserPromptSubmit", agent: .codex, instructions: Self.instructions)
        XCTAssertFalse(calls.contains(Self.instructionsCall))
        XCTAssertEqual(stdout, [])
    }

    func testWithoutStdoutNothingIsAsked() throws {
        let (_, calls) = try run("UserPromptSubmit", instructions: Self.instructions, emits: false)
        XCTAssertFalse(calls.contains(Self.instructionsCall))
    }

    // The status update still happens, and happens first: the instructions are extra.
    func testStatusIsStillSetFirst() throws {
        let (_, calls) = try run("UserPromptSubmit", instructions: Self.instructions)
        XCTAssertEqual(calls.first?.first, "set-status")
        XCTAssertEqual(calls.last, Self.instructionsCall)
    }

    // The prompt is the user's own text. An indented first line keeps its indentation on the way
    // to Claude; only the newline it2 ends its output with goes.
    func testIndentationSurvivesTheRoundTrip() throws {
        let indented = "    - rule one\n    - rule two"
        let (stdout, _) = try run("UserPromptSubmit", instructions: indented + "\n")
        XCTAssertEqual(try decoded(XCTUnwrap(stdout.first))["additionalContext"] as? String, indented)
    }

    // Nothing but whitespace is nothing to add.
    func testWhitespaceOnlyInstructionsAddNothing() throws {
        let (stdout, _) = try run("UserPromptSubmit", instructions: "\n\n")
        XCTAssertEqual(stdout, [])
    }

    func testOutputEscapesForJSON() throws {
        let text = "Run \"this\" and \\ that\nhttps://example.com/a"
        let line = try XCTUnwrap(AgentHookHandler.agentInstructionsOutput(eventName: "UserPromptSubmit",
                                                                         instructions: text))
        XCTAssertFalse(line.contains("\n"), "one line of JSON")
        XCTAssertEqual(try decoded(line)["additionalContext"] as? String, text)
        XCTAssertNil(AgentHookHandler.agentInstructionsOutput(eventName: "UserPromptSubmit", instructions: ""))
    }

    // A one-off claude -p, often started from inside an interactive agent's session, gets the
    // global prompt but not the browser instructions, so it can't move the browser away from the
    // page the interactive agent is showing.
    func testHeadlessRunGetsNoBrowserInstructions() throws {
        for event in ["UserPromptSubmit", "SubagentStart"] {
            let (stdout, calls) = try run(event,
                                          instructions: "Global.\n\n" + Self.instructions,
                                          withoutBrowser: "Global.",
                                          runMode: { .headless })
            XCTAssertEqual(calls.filter { $0.first == "session" },
                           [Self.instructionsCall,
                            ["session", "agent-instructions", "--no-browser", "--session=ABC", "--quiet-if-unresolved"]],
                           event)
            XCTAssertEqual(try decoded(XCTUnwrap(stdout.first))["additionalContext"] as? String, "Global.", event)
        }
    }

    // With only browser instructions, a one-off run gets nothing.
    func testHeadlessRunWithOnlyBrowserInstructionsGetsNothing() throws {
        let (stdout, _) = try run("UserPromptSubmit",
                                  instructions: Self.instructions,
                                  withoutBrowser: "",
                                  runMode: { .headless })
        XCTAssertEqual(stdout, [])
    }

    // Reading the process table on every prompt would cost every prompt, so it waits until there
    // is something to say.
    func testRunModeIsAskedOnlyWithInstructions() throws {
        var asked = 0
        _ = try run("UserPromptSubmit", instructions: "", runMode: { asked += 1; return .headless })
        _ = try run("UserPromptSubmit", instructions: nil, runMode: { asked += 1; return .headless })
        XCTAssertEqual(asked, 0)
        _ = try run("UserPromptSubmit", instructions: Self.instructions, runMode: { asked += 1; return .undetermined })
        XCTAssertEqual(asked, 1)
    }

    func testInvocation() {
        XCTAssertEqual(Session.agentInstructionsInvocation(sessionID: "ABC", remote: false),
                       "iterm2.agent_instructions(session_id: \"ABC\", remote: false)")
        XCTAssertEqual(Session.agentInstructionsInvocation(sessionID: "A\"B", remote: true),
                       "iterm2.agent_instructions(session_id: \"A\\\"B\", remote: true)")
        XCTAssertEqual(Session.agentInstructionsInvocation(sessionID: "ABC", remote: false, browser: false),
                       "iterm2.agent_instructions(session_id: \"ABC\", remote: false, browser: false)")
    }
}
