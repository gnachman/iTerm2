//
//  ShellIntegrationLiveHarness.swift
//  iTerm2
//
//  Live-shell regression baseline for the iTerm2 shell-integration scripts.
//  Each test spawns a real shell over a pseudo-tty, sources our shell
//  integration, runs a trivial command, and asserts on the OSC 133
//  semantic-prompt sequences observed in the pty output stream.
//
//  We scrape the raw byte stream rather than running it through a real
//  VT100Screen. The screen + token executor would be the obvious thing to
//  reuse, but a real shell session emits OSC 1337 (RemoteHost / CurrentDir)
//  *before* the first OSC 133;A. The existing screen state machine reaches
//  a short-circuit branch in promptDidStartAt: when that state-data arrives
//  before any prompt mark exists, and subsequent 133;A's don't create
//  marks. That interaction is real iTerm2 behavior, not a bug in this
//  harness; understanding and changing it is out of scope for this PR.
//  Counting OSC 133 occurrences in the raw stream is sufficient for the
//  baseline we want to lock in here, and keeps the harness footprint small.
//
//  Today's baseline (locked in here): exactly one OSC 133;A per primary
//  prompt, no `k=` attribute is present on any A, and a 133;D;<code>
//  arrives between command-start and the next prompt. When PR 3 lands
//  `k=s` continuation-prompt emission, the new-behavior tests will be added
//  in that PR.
//
//  Opt-in: every test self-skips unless tools/run_shell_integration_live.sh
//  has written a config file with PROJECT_ROOT.
//

import XCTest
@testable import iTerm2SharedARC

final class ShellIntegrationLiveHarness: XCTestCase {

    private static let configFileName = "iterm2-shell-integration-live.json"

    private static func configPath() -> String {
        return (NSTemporaryDirectory() as NSString).appendingPathComponent(configFileName)
    }

    private static func loadConfig() -> [String: String]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath())),
              let any = try? JSONSerialization.jsonObject(with: data),
              let json = any as? [String: String]
        else {
            return nil
        }
        return json
    }

    private static func projectRoot() -> String? {
        return loadConfig()?["PROJECT_ROOT"]
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(Self.loadConfig() != nil,
                          "Shell-integration live harness is opt-in. Run tools/run_shell_integration_live.sh.")
    }

    // MARK: - Tests

    func testZsh_baseline_emitsOnePromptAPerCommand() throws {
        try runShellBaseline(.zsh)
    }

    /// The zsh integration wraps RPROMPT in OSC 133;P;k=r … B, so iTerm2 keeps
    /// the right prompt out of the recorded command.
    func testZsh_rightPrompt_isMarkedAndExcludedFromCommand() throws {
        let rightPrompt = "iterm2_right_prompt_token"
        guard let recorded = try runShellBaseline(.zsh,
                                                  beforeSourcing: "RPROMPT='\(rightPrompt)'\n") else {
            return
        }
        XCTAssertTrue(recorded.osc133Args(forKind: "P").contains { $0.split(separator: ";").contains("k=r") },
                      "[zsh] expected the right prompt to be marked with OSC 133;P;k=r")

        // Replay what the shell wrote through the real parser.
        let harness = TerminalTestHarness(width: LiveShell.columns, height: LiveShell.rows)
        harness.feedEscapeSequence(Array(recorded))
        harness.sync()
        let marks = harness.allScreenMarks().filter {
            $0.fullCommand == SupportedShell.zsh.testCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        XCTAssertEqual(marks.count, 1, "[zsh] expected one mark for the test command")
        XCTAssertEqual(marks.first?.excludedSubranges?.count, 1,
                       "[zsh] expected the right prompt's cells to be excluded")
    }

    /// A theme that rebuilds PS1 in a precmd hook makes the ^C path decorate
    /// the prompt again while RPROMPT and RPS2 still hold their wrapped values.
    /// Those must not be saved as the raw ones: commands must still see the
    /// user's own right prompts.
    func testZsh_ctrlCAfterThemeRebuildsPS1_keepsRawRightPrompts() throws {
        let output = try runZsh(beforeSourcing: [Self.bindSendBreak, "RPROMPT='%T'", "RPS2='r2'"],
                                steps: [.command("theme() { PS1=\"%~ $RANDOM %# \" }\n"),
                                        .command("precmd_functions+=(theme)\n"),
                                        .keys("abc"),
                                        .command(Self.sendBreak),
                                        .keys(Self.printValues("$RPROMPT|$RPS2"))])
        XCTAssertEqual(Self.printedValues(in: output), "%T|r2")
    }

    /// After ^C, a precmd hook that runs before ours changes RPROMPT and RPS2.
    /// The new RPS2 is the user's and must not be replaced by the one saved at
    /// the previous prompt.
    func testZsh_ctrlCAfterHookChangesRightPrompts_keepsNewRPS2() throws {
        let output = try runZsh(beforeSourcing: [Self.bindSendBreak,
                                                 "typeset -gi n=0",
                                                 "rp() { n=$((n+1)); RPROMPT=\"rp$n\"; RPS2=\"rps2_$n\" }",
                                                 "precmd_functions=(rp)"],
                                steps: [.command("true\n"),
                                        .keys("abc"),
                                        .command(Self.sendBreak),
                                        .keys(Self.printValues("$RPS2|$n"))])
        guard let printed = Self.printedValues(in: output) else {
            XCTFail("[zsh] values were not printed")
            return
        }
        let parts = printed.split(separator: "|", omittingEmptySubsequences: false)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts.first.map(String.init), parts.last.map { "rps2_\($0)" })
    }

    /// An async theme sets RPROMPT from a zle callback after precmd. Running a
    /// command must not put back the value precmd saw.
    func testZsh_rightPromptSetAfterPrecmd_survivesPreexec() throws {
        let output = try runZsh(beforeSourcing: ["RPROMPT='sync_A'"],
                                // async_""B so that waiting for async_B matches the redrawn
                                // prompt, not the echoed definition.
                                steps: [.command("TRAPALRM() { RPROMPT=async_\"\"B; zle && zle reset-prompt; TMOUT=0 }\n"),
                                        .command("TMOUT=1\n"),
                                        .waitFor("async_B"),
                                        .keys(Self.printValues("$RPROMPT"))])
        XCTAssertEqual(Self.printedValues(in: output), "async_B")
    }

    /// A right prompt that already carries a 133;P mark (a theme that marks
    /// its own, like powerlevel10k's unreleased master in iTerm2 3.7+, or one
    /// added by hand) must not get a second, nested mark from the integration.
    func testZsh_alreadyMarkedRightPrompt_isNotMarkedAgain() throws {
        let output = try runZsh(beforeSourcing: ["RPROMPT=$'%{\\e]133;P;k=r\\a%}hand%{\\e]133;B\\a%}'"],
                                steps: [.command("echo hi\n")])
        let recorded = Data(output.utf8)
        let rightPromptMarks = recorded.osc133Args(forKind: "P").filter { $0.split(separator: ";").contains("k=r") }
        XCTAssertFalse(rightPromptMarks.isEmpty, "[zsh] the hand-added mark should be drawn")
        XCTAssertTrue(rightPromptMarks.allSatisfy { !$0.contains("aid=") },
                      "[zsh] the integration added its own mark: \(rightPromptMarks)")
    }

    /// A theme hook added after the integration rebuilds PS1 in every precmd,
    /// which would drop the prompt marks if it ran after ours. The integration
    /// moves its hook to the end, so from the next prompt on, the theme's
    /// prompt is marked.
    func testZsh_hookAddedLater_promptIsStillMarked() throws {
        let output = try runZsh(beforeSourcing: [],
                                steps: [.command("theme() { PS1='themed%# ' }\n"),
                                        .command("precmd_functions+=(theme)\n"),
                                        .command("true\n")])
        XCTAssertNotNil(output.range(of: "\u{1B}\\]133;A;aid=[^\u{07}]*\u{07}themed%",
                                     options: .regularExpression),
                        "[zsh] the theme's prompt was never marked; captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// An automatic install sources the integration from .zshenv, so a theme in .zshrc always
    /// adds its hook later. The integration's hook is moved last before the first prompt's hooks
    /// run, so the very first prompt is marked.
    func testZsh_themeHookFromStartupFiles_firstPromptIsMarked() throws {
        let output = try runShell(.zsh,
                                  beforeSourcing: [],
                                  startupFiles: "theme() { PS1='themed%# ' }; precmd_functions+=(theme)",
                                  steps: [])
        // The command line that was typed holds "themed%" too; the prompt comes after the
        // integration reports its version.
        guard let loaded = output.range(of: "ShellIntegrationVersion="),
              let first = output.range(of: "themed%", range: loaded.upperBound..<output.endIndex) else {
            XCTFail("[zsh] the theme's prompt was never drawn; captured:\n" + Data(output.utf8).escapedForLog)
            return
        }
        XCTAssertNotNil(output[..<first.lowerBound].range(of: "\u{1B}\\]133;A;aid=[^\u{07}]*\u{07}$",
                                                          options: .regularExpression),
                        "[zsh] the first prompt was not marked; captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// The precmd function that does that for the first prompt removes itself.
    func testZsh_firstPromptPrecmdRemovesItself() throws {
        let output = try runZsh(beforeSourcing: [],
                                steps: [.command("print PRECMD_IS_${+functions[precmd]}_\n")])
        XCTAssertTrue(output.contains("PRECMD_IS_0_"),
                      "[zsh] the integration's precmd was left behind; captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// A precmd that wraps it, as some dotfiles wrap whatever precmd exists, keeps running at
    /// every prompt.
    func testZsh_precmdWrappingTheIntegrationsIsKept() throws {
        let output = try runShell(.zsh,
                                  beforeSourcing: [],
                                  startupFiles: "functions[orig_precmd]=$functions[precmd]; precmd() { orig_precmd; print -n WRAP_\"\"PER }",
                                  steps: [.command("true\n"), .command("true\n")])
        XCTAssertGreaterThanOrEqual(output.components(separatedBy: "WRAP_PER").count - 1, 3,
                                    "[zsh] the wrapper stopped running; captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// A precmd function the user already has is left alone and still runs at every prompt.
    func testZsh_usersPrecmdFunctionIsKept() throws {
        let output = try runZsh(beforeSourcing: ["precmd() { print -n USER_PRE\"\"CMD }"],
                                steps: [.command("true\n")])
        XCTAssertGreaterThanOrEqual(output.components(separatedBy: "USER_PRECMD").count - 1, 3,
                                    "[zsh] the user's precmd stopped running; captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// A hook added while a prompt is showing (a plugin loaded after the first
    /// prompt, say) is moved ahead of the integration's before the next
    /// prompt, so the prompt after the next command is already marked.
    func testZsh_hookAddedWhilePromptShows_nextPromptIsMarked() throws {
        let output = try runZsh(beforeSourcing: [],
                                steps: [.command("theme() { PS1='themed%# ' }\n"),
                                        .command("TRAPALRM() { precmd_functions+=(theme); print -n ADDED_\"\"HOOK; TMOUT=0 }\n"),
                                        .command("TMOUT=1\n"),
                                        .waitFor("ADDED_HOOK"),
                                        .command("true\n")])
        // The sentinel is typed at the prompt drawn after `true`.
        XCTAssertNotNil(output.range(of: "\u{1B}\\]133;A;aid=[^\u{07}]*\u{07}themed%[^\n]*DONE_",
                                     options: .regularExpression),
                        "[zsh] the prompt after the command was not marked; captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// Widgets like fzf's Alt-C run every precmd hook and then redraw the
    /// prompt. With a theme that rebuilds PS1 in precmd, the redrawn prompt
    /// must still be marked.
    func testZsh_widgetRerunsPrecmdHooks_redrawnPromptIsMarked() throws {
        let output = try runZsh(beforeSourcing: ["theme() { PS1=\"themed$RANDOM%# \" }",
                                                 "precmd_functions+=(theme)",
                                                 "redraw() { local f; for f in $precmd_functions; do $f; done; print -n RE\"\"DRAWN; zle reset-prompt }",
                                                 "zle -N redraw",
                                                 "bindkey '^G' redraw"],
                                steps: [.keys("\u{07}")])
        // The sentinel is typed at the redrawn prompt, the last one drawn
        // before it. A redraw starts with a carriage return, not a newline.
        guard let redrawn = output.range(of: "REDRAWN"),
              let sentinel = output.range(of: "DONE_", range: redrawn.upperBound..<output.endIndex),
              let prompt = output.range(of: "themed", options: .backwards, range: redrawn.upperBound..<sentinel.lowerBound) else {
            XCTFail("[zsh] the widget didn't redraw the prompt; captured:\n" + Data(output.utf8).escapedForLog)
            return
        }
        XCTAssertNotNil(output[..<prompt.lowerBound].range(of: "\u{1B}\\]133;A;aid=[^\u{07}]*\u{07}$",
                                                           options: .regularExpression),
                        "[zsh] the redrawn prompt was not marked; captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// What a precmd hook added after the integration prints belongs to the
    /// next prompt, not to the previous command's output, so it comes after D.
    func testZsh_outputOfHookAddedLater_followsCommandEnd() throws {
        let output = try runZsh(beforeSourcing: [],
                                steps: [.command("hookout() { print HOOK_\"\"OUT }\n"),
                                        .command("precmd_functions+=(hookout)\n"),
                                        .command("true\n"),
                                        .command("echo CMD_\"\"OUT\n")])
        guard let commandOutput = output.range(of: "\u{07}CMD_OUT\r\n", options: .backwards),
              let end = output.range(of: "\u{1B}]133;D", range: commandOutput.upperBound..<output.endIndex),
              let hookOutput = output.range(of: "HOOK_OUT", range: commandOutput.upperBound..<output.endIndex) else {
            XCTFail("[zsh] missing command output, D, or hook output; captured:\n" + Data(output.utf8).escapedForLog)
            return
        }
        XCTAssertLessThan(end.lowerBound, hookOutput.lowerBound,
                          "[zsh] the hook's output came before the command's D")
    }

    /// A hook the user removed is not put back.
    func testZsh_removedDecorationHook_staysRemoved() throws {
        let output = try runZsh(beforeSourcing: [],
                                steps: [.command("precmd_functions=(${precmd_functions:#iterm2_precmd_decorate_prompt})\n"),
                                        .command("other() { : }\n"),
                                        .command("precmd_functions+=(other)\n"),
                                        .command("true\n"),
                                        .keys(Self.printValues("${precmd_functions[(Ie)iterm2_precmd_decorate_prompt]}"))])
        XCTAssertEqual(Self.printedValues(in: output), "0")
    }

    /// fish never marks its right prompt itself, so the integration wraps
    /// fish_right_prompt's output in OSC 133;P;k=r … B and iTerm2 keeps it out
    /// of the recorded command.
    func testFish_rightPrompt_isMarkedAndExcludedFromCommand() throws {
        let output = try runShell(.fish,
                                  beforeSourcing: ["function fish_right_prompt; echo fish_right_prompt_token; end"],
                                  steps: [.command("echo hi\n")])
        let recorded = Data(output.utf8)
        XCTAssertTrue(recorded.osc133Args(forKind: "P").contains { $0.split(separator: ";").contains("k=r") },
                      "[fish] expected the right prompt to be marked with OSC 133;P;k=r")

        let harness = TerminalTestHarness(width: LiveShell.columns, height: LiveShell.rows)
        harness.feedEscapeSequence(Array(recorded))
        harness.sync()
        let marks = harness.allScreenMarks().filter { $0.fullCommand == "echo hi" }
        XCTAssertEqual(marks.count, 1, "[fish] expected one mark for the test command")
        XCTAssertEqual(marks.first?.excludedSubranges?.count, 1,
                       "[fish] expected the right prompt's cells to be excluded")
    }

    /// The wrapped right prompt must still see the previous command's status.
    func testFish_rightPrompt_seesLastStatus() throws {
        let output = try runShell(.fish,
                                  beforeSourcing: ["function fish_right_prompt; echo \"rp_st\"\"atus=$status\"; end"],
                                  steps: [.command("false\n")])
        XCTAssertTrue(output.contains("rp_status=1"),
                      "[fish] the right prompt should show the status of `false`")
    }

    /// A right prompt that already carries a 133;P mark must not get a second,
    /// nested mark from the integration.
    func testFish_alreadyMarkedRightPrompt_isNotMarkedAgain() throws {
        let output = try runShell(.fish,
                                  beforeSourcing: ["function fish_right_prompt; printf '\\e]133;P;k=r\\ahand\\e]133;B\\a'; end"],
                                  steps: [.command("echo hi\n")])
        let marks = Data(output.utf8).osc133Args(forKind: "P").filter { $0.split(separator: ";").contains("k=r") }
        XCTAssertFalse(marks.isEmpty, "[fish] the hand-added mark should be drawn")
        XCTAssertTrue(marks.allSatisfy { !$0.contains("aid=") },
                      "[fish] the integration added its own mark: \(marks)")
    }

    /// fish 4.0 and later send their own A, C and D unless the mark-prompt
    /// feature (fish 4.0.6 and later) is turned off. Then the integration must
    /// send them.
    func testFish_markPromptFeatureOff_integrationSendsMarks() throws {
        try XCTSkipUnless(Self.fishTurnsOffMarkPrompt(),
                          "This fish doesn't have the mark-prompt feature (fish 4.0.6 and later)")
        let output = try runShell(.fish,
                                  environment: ["fish_features": "no-mark-prompt"],
                                  beforeSourcing: [],
                                  steps: [.command("echo hi\n")])
        let recorded = Data(output.utf8)
        for kind in ["A", "C"] {
            XCTAssertTrue(recorded.osc133Args(forKind: kind).contains { $0.contains("aid=") },
                          "[fish] expected the integration to send OSC 133;\(kind)")
        }
        let harness = TerminalTestHarness(width: LiveShell.columns, height: LiveShell.rows)
        harness.feedEscapeSequence(Array(recorded))
        harness.sync()
        XCTAssertEqual(harness.allScreenMarks().filter { $0.fullCommand == "echo hi" }.count, 1,
                       "[fish] expected the command to be recorded")
    }

    /// tcsh pads the gap before rprompt with spaces, so nothing but a mark keeps
    /// the right prompt out of the recorded command. The integration wraps
    /// rprompt in OSC 133;P;k=r … B.
    func testTcsh_rightPrompt_isMarkedAndExcludedFromCommand() throws {
        let output = try runShell(.tcsh,
                                  beforeSourcing: ["set rprompt='tcsh_rp_token'"],
                                  steps: [.command("echo hi\n")])
        let recorded = Data(output.utf8)
        XCTAssertTrue(recorded.osc133Args(forKind: "P").contains { $0.split(separator: ";").contains("k=r") },
                      "[tcsh] expected the right prompt to be marked with OSC 133;P;k=r")

        let harness = TerminalTestHarness(width: LiveShell.columns, height: LiveShell.rows)
        harness.feedEscapeSequence(Array(recorded))
        harness.sync()
        let marks = harness.allScreenMarks().filter { $0.isPrompt && $0.fullCommand != nil }
        XCTAssertTrue(marks.contains { $0.fullCommand == "echo hi" },
                      "[tcsh] recorded commands: \(marks.map { $0.fullCommand ?? "" })")
        XCTAssertEqual(marks.first { $0.fullCommand == "echo hi" }?.excludedSubranges?.count, 1,
                       "[tcsh] expected the right prompt's cells to be excluded")
    }

    /// Wrapping rprompt must not change how it looks: runs of spaces inside it
    /// survive. Only the right prompt drawn inside our mark counts; tcsh draws
    /// the unwrapped one at the prompt before the integration is sourced.
    func testTcsh_rightPromptWithRunsOfSpaces_isUnchanged() throws {
        let output = try runShell(.tcsh,
                                  beforeSourcing: ["set rprompt='rp1   rp2'"],
                                  steps: [.command("echo hi\n")])
        let drawn = Self.markedRightPrompts(in: output)
        XCTAssertFalse(drawn.isEmpty, "[tcsh] expected a marked right prompt")
        XCTAssertTrue(drawn.allSatisfy { $0 == "rp1   rp2" }, "[tcsh] marked right prompts: \(drawn)")
    }

    /// ITERM2_SQUELCH_RPROMPT_MARK leaves rprompt alone.
    func testTcsh_squelchRightPromptMark_leavesRightPromptUnmarked() throws {
        let output = try runShell(.tcsh,
                                  beforeSourcing: ["set ITERM2_SQUELCH_RPROMPT_MARK", "set rprompt='tcsh_rp_token'"],
                                  steps: [.command("echo hi\n")])
        XCTAssertTrue(output.contains("tcsh_rp_token"), "[tcsh] expected the right prompt to be drawn")
        XCTAssertEqual(Self.markedRightPrompts(in: output), [], "[tcsh] the right prompt was marked")
    }

    /// A right prompt that already carries a 133;P mark must not get a second,
    /// nested mark from the integration.
    func testTcsh_alreadyMarkedRightPrompt_isNotMarkedAgain() throws {
        let output = try runShell(.tcsh,
                                  beforeSourcing: ["set rprompt=\"%{`printf '\\033]133;P;k=r\\007'`%}hand%{`printf '\\033]133;B\\007'`%} \""],
                                  steps: [.command("echo hi\n")])
        let marks = Data(output.utf8).osc133Args(forKind: "P").filter { $0.split(separator: ";").contains("k=r") }
        XCTAssertFalse(marks.isEmpty, "[tcsh] the hand-added mark should be drawn")
        XCTAssertTrue(marks.allSatisfy { !$0.contains("aid=") },
                      "[tcsh] the integration added its own mark: \(marks)")
    }

    func testBash_baseline_emitsOnePromptAPerCommand() throws {
        try runShellBaseline(.bash)
    }

    // MARK: it2 clone

    /// A shell `it2 clone` opened loads ITERM2_CLONE_STATE (zsh at the first prompt, before
    /// other hooks; bash where Shell Integration is sourced):
    /// the other shell's directory (by its own name for it, through a symbolic
    /// link), its exported variables except ones that belong to a session, and
    /// its Python virtual environment, activated again so deactivate works.
    func testZsh_cloneState_isLoaded() throws {
        try assertCloneStateLoads(.zsh)
    }

    func testBash_cloneState_isLoaded() throws {
        try assertCloneStateLoads(.bash)
    }

    /// Values are taken as they are, never run.
    func testZsh_cloneState_valuesAreNotRun() throws {
        try assertCloneStateValuesAreNotRun(.zsh)
    }

    func testBash_cloneState_valuesAreNotRun() throws {
        try assertCloneStateValuesAreNotRun(.bash)
    }

    /// A theme that builds its prompt in a hook, as starship does in bash and
    /// p10k in zsh, sees the cloned directory and variables at the first prompt
    /// after Shell Integration is sourced. Its hook runs before Shell
    /// Integration's, as a theme set up first would.
    func testZsh_cloneState_firstPromptHookSeesIt() throws {
        try assertCloneStateFirstPromptHookSeesIt(.zsh,
                                                  hook: "first_hook() { test -n \"${FIRST-}\" || ! typeset -f iterm2_precmd >/dev/null || FIRST=\"$PWD|$CLONE_TEST\"; }; precmd_functions+=(first_hook)")
    }

    func testBash_cloneState_firstPromptHookSeesIt() throws {
        try assertCloneStateFirstPromptHookSeesIt(.bash,
                                                  hook: "first_hook() { test -n \"${FIRST-}\" || ! declare -F __iterm2_prompt_command >/dev/null || FIRST=\"$PWD|$CLONE_TEST\"; }; PROMPT_COMMAND=first_hook")
    }

    /// Control characters survive: bash 3.2 garbles \u{1} and DEL in an array
    /// assignment.
    func testZsh_cloneState_controlCharactersSurvive() throws {
        try assertCloneStateControlCharactersSurvive(.zsh)
    }

    func testBash_cloneState_controlCharactersSurvive() throws {
        try assertCloneStateControlCharactersSurvive(.bash)
    }

    // MARK: Clone Session reports

    /// With a token from iTerm2 the shell reports, at each prompt where it changed, its directory
    /// and the exported variables changed since it started: added or changed as NAME=VALUE,
    /// removed as a bare NAME. The first report carries the token and a key; later ones only the
    /// key. Neither is left in the environment.
    func testZsh_cloneReport_carriesChangesSinceStartup() throws {
        try assertCloneReportCarriesChangesSinceStartup(.zsh)
    }

    func testBash_cloneReport_carriesChangesSinceStartup() throws {
        try assertCloneReportCarriesChangesSinceStartup(.bash)
    }

    /// Under errexit a failed command substitution in an assignment ends the shell.
    func testBash_cloneReport_underErrexit() throws {
        try assertCloneReportCarriesChangesSinceStartup(.bash, beforeSourcing: ["set -e"])
    }

    /// Under allexport an assignment exports, which mustn't hand the key to every command.
    func testZsh_cloneReport_allexportLeaksNothing() throws {
        try assertCloneReportCarriesChangesSinceStartup(.zsh, beforeSourcing: ["setopt allexport"])
    }

    func testFish_cloneReport_carriesChangesSinceStartup() throws {
        try assertCloneReportCarriesChangesSinceStartup(.fish)
    }

    func testXonsh_cloneReport_carriesChangesSinceStartup() throws {
        try assertCloneReportCarriesChangesSinceStartup(.xonsh)
    }

    func testNu_cloneReport_carriesChangesSinceStartup() throws {
        try assertCloneReportCarriesChangesSinceStartup(.nu)
    }

    func testTcsh_cloneReport_carriesChangesSinceStartup() throws {
        try assertCloneReportCarriesChangesSinceStartup(.tcsh)
    }

    /// fish, nushell, xonsh and tcsh unset a bare NAME through clone-state.sh.
    func testFish_cloneState_bareNameUnsets() throws {
        try assertCloneStateBareNameUnsets(.fish)
    }

    func testXonsh_cloneState_bareNameUnsets() throws {
        try assertCloneStateBareNameUnsets(.xonsh)
    }

    func testNu_cloneState_bareNameUnsets() throws {
        try assertCloneStateBareNameUnsets(.nu)
    }

    func testTcsh_cloneState_bareNameUnsets() throws {
        try assertCloneStateBareNameUnsets(.tcsh)
    }

    /// Under set -a an assignment exports, which would hand the key and the baseline to every
    /// command.
    func testBash_cloneReport_allexportLeaksNothing() throws {
        try assertCloneReportCarriesChangesSinceStartup(.bash, beforeSourcing: ["set -a"])
    }

    /// Nothing is reported in tmux, or without a token, and the token is gone either way.
    func testZsh_cloneReport_notInTmuxOrWithoutAToken() throws {
        try assertNoCloneReportInTmuxOrWithoutAToken(.zsh)
    }

    func testBash_cloneReport_notInTmuxOrWithoutAToken() throws {
        try assertNoCloneReportInTmuxOrWithoutAToken(.bash)
    }

    func testFish_cloneReport_notInTmuxOrWithoutAToken() throws {
        try assertNoCloneReportInTmuxOrWithoutAToken(.fish)
    }

    func testXonsh_cloneReport_notInTmuxOrWithoutAToken() throws {
        try assertNoCloneReportInTmuxOrWithoutAToken(.xonsh)
    }

    func testNu_cloneReport_notInTmuxOrWithoutAToken() throws {
        try assertNoCloneReportInTmuxOrWithoutAToken(.nu)
    }

    func testTcsh_cloneReport_notInTmuxOrWithoutAToken() throws {
        try assertNoCloneReportInTmuxOrWithoutAToken(.tcsh)
    }

    /// A bare NAME in the state unsets that variable.
    func testZsh_cloneState_bareNameUnsets() throws {
        try assertCloneStateBareNameUnsets(.zsh)
    }

    func testBash_cloneState_bareNameUnsets() throws {
        try assertCloneStateBareNameUnsets(.bash)
    }

    /// fish, nushell, xonsh and tcsh load ITERM2_CLONE_STATE through clone-state.sh, with the
    /// same rules as zsh and bash: the other shell's directory by its own name for it, its
    /// variables, values taken as they are, never run, and not one that belongs to a session.
    /// fish loads it at the first prompt, after startup files an automatic install runs later, so
    /// it wins over them. xonsh loads it once the rc files have run, which here, sourced at a
    /// prompt, is right away, so there are no startup files to win over.
    func testFish_cloneState_isLoaded() throws {
        try assertCloneStateLoadsThroughHelper(.fish, startupFiles: "set -gx CLONE_TEST startup")
    }

    /// An automatic install sources the fish script at the first prompt, after config.fish, so it
    /// loads the state right away: by then, a handler for the first prompt would wait for the
    /// second.
    func testFish_cloneState_isLoadedRightAwayWhenLoadedAutomatically() throws {
        let (real, _) = try makeCloneDirectories()
        let state = cloneState(directory: real, variables: [("CLONE_TEST", "cloned")])
        let output = try runShell(.fish,
                                  environment: ["ITERM2_CLONE_STATE": state,
                                                "IT2_FISH_XDG_DATA_DIRS": "/nonexistent"],
                                  beforeSourcing: [],
                                  startupFiles: Self.printValuesWithSh("$PWD|$CLONE_TEST", shell: .fish).trimmingCharacters(in: .newlines),
                                  steps: [])
        XCTAssertEqual(Self.printedValues(in: output), real + "|cloned",
                       "[fish] captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// With automatic loading on and a manual install in config.fish too, config.fish sources the
    /// script while the loader is still waiting for the first prompt, so it waits as well:
    /// otherwise the rest of config.fish would override the clone.
    func testFish_cloneState_winsOverConfigWhenAlsoLoadedAutomatically() throws {
        let (real, _) = try makeCloneDirectories()
        let state = cloneState(directory: real, variables: [("CLONE_TEST", "cloned")])
        let output = try runShell(.fish,
                                  environment: ["ITERM2_CLONE_STATE": state,
                                                "IT2_FISH_XDG_DATA_DIRS": "/nonexistent"],
                                  // The loader's handler, not yet run. It's no handler here: the harness's
                                  // own prompts would run it before the script is sourced.
                                  beforeSourcing: ["function __it2_schedule; end"],
                                  startupFiles: "set -gx CLONE_TEST startup; cd /",
                                  steps: [.keys(Self.printValuesWithSh("$PWD|$CLONE_TEST", shell: .fish))])
        XCTAssertEqual(Self.printedValues(in: output), real + "|cloned",
                       "[fish] captured:\n" + Data(output.utf8).escapedForLog)
    }

    func testNu_cloneState_isLoaded() throws {
        try assertCloneStateLoadsThroughHelper(.nu)
    }

    func testXonsh_cloneState_isLoaded() throws {
        try assertCloneStateLoadsThroughHelper(.xonsh)
    }

    func testTcsh_cloneState_isLoaded() throws {
        try assertCloneStateLoadsThroughHelper(.tcsh)
    }

    /// nushell's names for its own settings are taken in any case, so a variable called Config
    /// would replace its configuration, hooks included. It's left out, and the rest comes along.
    func testNu_cloneState_leavesOutNushellsOwnNamesInAnyCase() throws {
        let (real, _) = try makeCloneDirectories()
        let state = cloneState(directory: real, variables: [("Config", "x"),
                                                            ("Env_Conversions", "x"),
                                                            ("CLONE_TEST", "cloned")])
        let output = try runShell(.nu,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [],
                                  startupFiles: "print ([('NU' + 'CHECK'), ($env.config | describe | str substring 0..<6), ($env.ENV_CONVERSIONS? | describe), $env.CLONE_TEST] | str join '|')",
                                  steps: [])
        XCTAssertTrue(output.contains("NUCHECK|record|"), "[nu] captured:\n" + Data(output.utf8).escapedForLog)
        XCTAssertFalse(output.contains("NUCHECK|record|string"), "[nu] captured:\n" + Data(output.utf8).escapedForLog)
        XCTAssertTrue(output.contains("|cloned"), "[nu] captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// A state nushell can't take leaves the rest of Shell Integration, and what comes after it,
    /// to load as usual: one the helper can't read, and one with a value that isn't UTF-8.
    func testNu_cloneState_unreadableStateIsIgnored() throws {
        try assertNuIgnoresCloneState("not base64!")
    }

    func testNu_cloneState_valueThatIsNotUTF8IsIgnored() throws {
        let (real, _) = try makeCloneDirectories()
        var words = Data("'\(real)' 'CLONE_TEST=".utf8)
        words.append(contentsOf: [0xff, 0xfe])
        words.append(contentsOf: Data("'".utf8))
        let state = words.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        try assertNuIgnoresCloneState(state)
    }

    private func assertNuIgnoresCloneState(_ state: String,
                                           file: StaticString = #filePath,
                                           line: UInt = #line) throws {
        let output = try runShell(.nu,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [],
                                  startupFiles: "print ('AFTER_' + 'SOURCE')",
                                  steps: [])
        XCTAssertTrue(output.contains("AFTER_SOURCE"),
                      "[nu] captured:\n" + Data(output.utf8).escapedForLog, file: file, line: line)
    }

    /// Any character can be in a directory's name, a newline included.
    func testTcsh_cloneState_directoryWithANewline() throws {
        let (real, _) = try makeCloneDirectories()
        let directory = (real as NSString).appendingPathComponent("new\nline")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: false)
        let state = cloneState(directory: directory, variables: [("CLONE_TEST", "cloned")])
        let hex = Data(directory.utf8).map { String(format: "%02x", $0) }.joined()
        let values = "$(pwd | od -An -tx1 | tr -d \" \\n\")|$CLONE_TEST"
        let output = try runShell(.tcsh,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [],
                                  steps: [.keys(Self.printValuesWithSh(values, shell: .tcsh))])
        // pwd prints a newline after the directory.
        XCTAssertEqual(Self.printedValues(in: output), hex + "0a|cloned",
                       "[tcsh] captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// A Python virtual environment is activated again with the shell's own activate script, so
    /// deactivate works, and in tcsh brings back a marked prompt.
    func testFish_cloneState_virtualEnvironmentIsActivatedAgain() throws {
        let output = try assertCloneStateActivatesVirtualEnvironment(.fish, script: "activate.fish", contents: { venv in
            """
            function deactivate
                # A real one restores the prompt it saved, which a clone has none of.
                if test -n "$_OLD_FISH_PROMPT_OVERRIDE"; and not functions -q _old_fish_prompt
                    echo STALE_PROMPT_""OVERRIDE
                end
                set -e _OLD_FISH_PROMPT_OVERRIDE
                functions -e _old_fish_prompt
                if set -q _OLD_VIRTUAL_PATH
                    set -gx PATH $_OLD_VIRTUAL_PATH
                    set -e _OLD_VIRTUAL_PATH
                end
                set -e VIRTUAL_ENV
                if test "$argv[1]" != nondestructive
                    functions -e deactivate
                end
            end
            deactivate nondestructive
            set -gx VIRTUAL_ENV '\(venv)'
            set -gx _OLD_VIRTUAL_PATH $PATH
            set -gx PATH "$VIRTUAL_ENV/bin" $PATH
            function _old_fish_prompt
            end
            set -gx _OLD_FISH_PROMPT_OVERRIDE "$VIRTUAL_ENV"

            """
        }, staleVariables: [("_OLD_FISH_PROMPT_OVERRIDE", "/old/venv")])
        XCTAssertFalse(output.contains("STALE_PROMPT_OVERRIDE"),
                       "[fish] the venv saw the other shell's prompt override; captured:\n" + Data(output.utf8).escapedForLog)
    }

    func testTcsh_cloneState_virtualEnvironmentIsActivatedAgain() throws {
        try assertCloneStateActivatesVirtualEnvironment(.tcsh, script: "activate.csh", contents: Self.fakeActivateCsh)
    }

    /// A virtual environment the startup files activated is deactivated first, so its prompt
    /// doesn't stay in front of the cloned one's, where deactivate would bring it back.
    func testTcsh_cloneState_startupVirtualEnvironmentIsDeactivated() throws {
        let output = try assertCloneStateActivatesVirtualEnvironment(.tcsh,
                                                                     script: "activate.csh",
                                                                     contents: Self.fakeActivateCsh,
                                                                     activatedAtStartup: true)
        XCTAssertFalse(output.contains("Command not found"),
                       "[tcsh] captured:\n" + Data(output.utf8).escapedForLog)
        XCTAssertFalse(output.contains("(venv) (venv)"),
                       "[tcsh] the startup venv's prompt stayed; captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// A variable the startup files made read-only keeps their value, and under set -e the shell
    /// carries on: hardened systems make TMOUT read-only and export it.
    func testBash_cloneState_readOnlyVariableUnderErrexit() throws {
        let (real, _) = try makeCloneDirectories()
        let state = cloneState(directory: real, variables: [("CLONE_RO", "cloned"),
                                                            ("CLONE_TEST", "cloned")])
        let output = try runShell(.bash,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: ["set -e; readonly CLONE_RO=mine"],
                                  steps: [.keys(Self.printValues("$CLONE_RO|$CLONE_TEST", shell: .bash))])
        XCTAssertEqual(Self.printedValues(in: output), "mine|cloned",
                       "[bash] captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// tcsh loads the state through a temporary file. When mktemp can't make one where TMPDIR
    /// says, as GNU's can't when TMPDIR is missing or read-only, it goes in /tmp. (macOS's mktemp
    /// doesn't use TMPDIR, so one that acts like GNU's stands in for it.)
    func testTcsh_cloneState_TMPDIRThatCantHoldAFile() throws {
        let (real, _) = try makeCloneDirectories()
        let bin = (real as NSString).appendingPathComponent("bin")
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: false)
        let mktemp = (bin as NSString).appendingPathComponent("mktemp")
        try """
            #!/bin/sh
            [ $# -gt 0 ] || { echo "mktemp: failed to create file via template" >&2; exit 1; }
            exec /usr/bin/mktemp "$@"

            """.write(toFile: mktemp, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mktemp)
        let state = cloneState(directory: real, variables: [("CLONE_TEST", "cloned")])
        let output = try runShell(.tcsh,
                                  environment: ["ITERM2_CLONE_STATE": state,
                                                "PATH": bin + ":/usr/bin:/bin:/usr/sbin:/sbin"],
                                  beforeSourcing: [],
                                  steps: [.keys(Self.printValuesWithSh("$PWD|$CLONE_TEST", shell: .tcsh))])
        XCTAssertEqual(Self.printedValues(in: output), real + "|cloned",
                       "[tcsh] captured:\n" + Data(output.utf8).escapedForLog)
        XCTAssertFalse(output.contains("mktemp:"), "[tcsh] captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// The state holds every exported variable, secrets included, and any user can read a
    /// process's arguments, so it never goes in one: not the helper's (sh), and not a command
    /// it or the shell runs on it. base64, tr and sed are stand-ins that record their arguments and
    /// those of the process that ran them, which for the helper's own is sh.
    func testZsh_cloneState_staysOutOfArguments() throws {
        try assertCloneStateStaysOutOfArguments(.zsh)
    }

    func testBash_cloneState_staysOutOfArguments() throws {
        try assertCloneStateStaysOutOfArguments(.bash)
    }

    func testFish_cloneState_staysOutOfArguments() throws {
        try assertCloneStateStaysOutOfArguments(.fish)
    }

    func testNu_cloneState_staysOutOfArguments() throws {
        try assertCloneStateStaysOutOfArguments(.nu)
    }

    func testXonsh_cloneState_staysOutOfArguments() throws {
        try assertCloneStateStaysOutOfArguments(.xonsh)
    }

    func testTcsh_cloneState_staysOutOfArguments() throws {
        try assertCloneStateStaysOutOfArguments(.tcsh)
    }

    private func assertCloneStateStaysOutOfArguments(_ shell: SupportedShell,
                                                     file: StaticString = #filePath,
                                                     line: UInt = #line) throws {
        let (real, _) = try makeCloneDirectories()
        let bin = (real as NSString).appendingPathComponent("bin")
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: false)
        let log = (real as NSString).appendingPathComponent("arguments.log")
        for tool in ["base64", "tr", "sed"] {
            let path = (bin as NSString).appendingPathComponent(tool)
            try """
                #!/bin/sh
                {
                  printf 'ARGS: %s\\n' "$*"
                  printf 'PARENT: '
                  ps -ww -o args= -p "$PPID"
                } >> '\(log)'
                exec /usr/bin/\(tool) "$@"

                """.write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }
        // A quote and a ! so tcsh's quoting goes through sed.
        let secret = "s3cr3t'value!"
        let state = cloneState(directory: real, variables: [("CLONE_SECRET", secret),
                                                            ("CLONE_TEST", "cloned")])
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let output = try runShell(shell,
                                  environment: ["ITERM2_CLONE_STATE": state,
                                                "PATH": bin + ":" + path],
                                  beforeSourcing: [],
                                  steps: [.keys(Self.printValuesWithSh("$CLONE_TEST", shell: shell))])
        XCTAssertEqual(Self.printedValues(in: output), "cloned",
                       "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog,
                       file: file, line: line)
        let recorded = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
        // Otherwise the stand-ins weren't run, and there's nothing to check.
        XCTAssertTrue(recorded.contains("ARGS: -d\n"),
                      "[\(shell.rawValue)] base64 -d wasn't recorded:\n" + recorded,
                      file: file, line: line)
        if shell != .zsh && shell != .bash {
            XCTAssertTrue(recorded.contains("PARENT: /bin/sh -s --"),
                          "[\(shell.rawValue)] the helper wasn't recorded:\n" + recorded,
                          file: file, line: line)
        }
        XCTAssertFalse(recorded.contains(state),
                       "[\(shell.rawValue)] the state was in arguments:\n" + recorded,
                       file: file, line: line)
        XCTAssertFalse(recorded.contains("s3cr3t"),
                       "[\(shell.rawValue)] a value was in arguments:\n" + recorded,
                       file: file, line: line)
    }

    /// nushell takes a name in any case, so a variable called path would replace PATH. One that
    /// names a variable nushell already has, in another case, is left out.
    func testNu_cloneState_nameOfAnotherVariableInAnotherCaseIsLeftOut() throws {
        let (real, _) = try makeCloneDirectories()
        let state = cloneState(directory: real, variables: [("CLONE_TEST", "cloned"),
                                                            ("path", "/nonexistent")])
        let output = try runShell(.nu,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [],
                                  startupFiles: "print ([('NU' + 'CHECK'), ($env.PATH | describe), ('/nonexistent' in $env.PATH), $env.CLONE_TEST] | str join '|')",
                                  steps: [])
        XCTAssertTrue(output.contains("NUCHECK|list<string>|false|cloned"),
                      "[nu] captured:\n" + Data(output.utf8).escapedForLog)
    }

    /// Names are read byte by byte, so a letter outside ASCII doesn't pass for one in A to Z, as
    /// it does for macOS's sh in a UTF-8 locale.
    func testNu_cloneState_nameWithALetterOutsideASCIIIsLeftOut() throws {
        let (real, _) = try makeCloneDirectories()
        let state = cloneState(directory: real, variables: [("CLONE_\u{e9}", "x"),
                                                            ("CLONE_TEST", "cloned")])
        let output = try runShell(.nu,
                                  environment: ["ITERM2_CLONE_STATE": state,
                                                "LANG": "en_US.UTF-8",
                                                "LC_ALL": "en_US.UTF-8"],
                                  beforeSourcing: [],
                                  startupFiles: "print ([('NU' + 'CHECK'), ('CLONE_\u{e9}' in $env), $env.CLONE_TEST] | str join '|')",
                                  steps: [])
        XCTAssertTrue(output.contains("NUCHECK|false|cloned"),
                      "[nu] captured:\n" + Data(output.utf8).escapedForLog)
    }

    private static func fakeActivateCsh(_ venv: String) -> String {
        return """
            alias deactivate 'setenv PATH "$_OLD_VIRTUAL_PATH:q"; unset _OLD_VIRTUAL_PATH; set prompt="$_OLD_VIRTUAL_PROMPT:q"; unset _OLD_VIRTUAL_PROMPT; unsetenv VIRTUAL_ENV; unalias deactivate'
            setenv VIRTUAL_ENV '\(venv)'
            set _OLD_VIRTUAL_PATH="$PATH:q"
            setenv PATH "$VIRTUAL_ENV:q/bin:$PATH:q"
            set _OLD_VIRTUAL_PROMPT="$prompt:q"
            set prompt = "(venv) $prompt:q"

            """
    }

    // MARK: Opt-outs

    /// ITERM2_SQUELCH_COMMAND_MARKS turns off OSC 133;C and D, for a theme that
    /// sends them itself. Prompt marks and the directory report go on, without
    /// aids.
    func testZsh_squelchCommandMarks_stopsCAndD() throws {
        try assertSquelchCommandMarksStopsCAndD(.zsh)
    }

    func testBash_squelchCommandMarks_stopsCAndD() throws {
        try assertSquelchCommandMarksStopsCAndD(.bash)
    }

    /// ITERM2_SQUELCH_KEY_BINDINGS, set before the script is sourced, leaves
    /// Option-Left and Option-Right unbound.
    func testZsh_squelchKeyBindings_leavesOptionArrowsUnbound() throws {
        let output = try runShell(.zsh,
                                  beforeSourcing: ["ITERM2_SQUELCH_KEY_BINDINGS=1"],
                                  steps: [.command("bindkey -M emacs '^[[1;3D'\n")])
        XCTAssertTrue(output.contains("\"^[[1;3D\" undefined-key"), "[zsh] Option-Left was bound")
    }

    /// An automatic install sources the integration from .zshenv, so .zshrc sets the variable
    /// after sourcing. The keys are bound at the first prompt, so it still counts.
    func testZsh_squelchKeyBindingsFromStartupFiles_leavesOptionArrowsUnbound() throws {
        let output = try runShell(.zsh,
                                  beforeSourcing: [],
                                  startupFiles: "ITERM2_SQUELCH_KEY_BINDINGS=1",
                                  steps: [.command("bindkey -M emacs '^[[1;3D'\n")])
        XCTAssertTrue(output.contains("\"^[[1;3D\" undefined-key"), "[zsh] Option-Left was bound")
    }

    func testTcsh_optionArrows_moveByWord() throws {
        try assertOptionArrowsMoveByWord(.tcsh, beforeSourcing: [])
    }

    func testTcsh_optionArrows_userBindingWins() throws {
        try assertUserOptionArrowBindingWins(.tcsh, beforeSourcing: ["bindkey '^[[1;3D' beginning-of-line"])
    }

    func testTcsh_squelchKeyBindings_leavesOptionArrowsUnbound() throws {
        let output = try runShell(.tcsh,
                                  beforeSourcing: ["setenv ITERM2_SQUELCH_KEY_BINDINGS 1"],
                                  steps: [.command("bindkey '^[[1;3D'; bindkey -a '^[[1;9C'\n")])
        XCTAssertEqual(output.components(separatedBy: "Unbound extended key").count - 1, 2,
                       "[tcsh] captured:\n" + Data(output.utf8).escapedForLog)
    }

    func testBash_squelchKeyBindings_leavesOptionArrowsUnbound() throws {
        // So nothing but the integration could bind them.
        let output = try runShell(.bash,
                                  environment: ["INPUTRC": "/dev/null"],
                                  beforeSourcing: ["ITERM2_SQUELCH_KEY_BINDINGS=1"],
                                  steps: [.command("bind -p | grep -c '1;[39][CD]'\n")])
        XCTAssertTrue(Self.containsOutputLine("0", in: output),
                      "[bash] Option-arrows were bound; captured:\n" + Data(output.utf8).escapedForLog)
    }

    // MARK: Option-arrow word movement

    /// zsh binds none of the sequences iTerm2 sends for Option-Left and
    /// Option-Right, so the integration binds them to word movement.
    func testZsh_optionArrows_moveByWord() throws {
        try assertOptionArrowsMoveByWord(.zsh, beforeSourcing: [])
    }

    func testZsh_optionArrows_moveByWordInViInsertMode() throws {
        try assertOptionArrowsMoveByWord(.zsh, beforeSourcing: ["bindkey -v"])
    }

    /// A binding the user made before sourcing the integration wins.
    func testZsh_optionArrows_userBindingWins() throws {
        try assertUserOptionArrowBindingWins(.zsh, beforeSourcing: ["bindkey '^[[1;3D' beginning-of-line"])
    }

    func testZsh_optionArrows_userBindingInViInsertModeWins() throws {
        try assertUserOptionArrowBindingWins(.zsh, beforeSourcing: ["bindkey -v",
                                                                    "bindkey -M viins '^[[1;3D' beginning-of-line"])
    }

    /// The bash 3.2 that comes with macOS binds none of them either. Readline
    /// 8.1 and later bind the modifier-3 pair themselves.
    func testBash_optionArrows_moveByWord() throws {
        try assertOptionArrowsMoveByWord(.bash, beforeSourcing: [])
    }

    func testBash_optionArrows_moveByWordInViInsertMode() throws {
        try assertOptionArrowsMoveByWord(.bash, beforeSourcing: ["set -o vi"])
    }

    func testBash_optionArrows_userBindingWins() throws {
        try assertUserOptionArrowBindingWins(.bash,
                                             environment: ["LC_ALL": "en_US.UTF-8"],
                                             beforeSourcing: ["bind '\"\\e[1;3D\": beginning-of-line'"])
    }

    func testBash_optionArrows_userBindingInViInsertModeWins() throws {
        try assertUserOptionArrowBindingWins(.bash,
                                             beforeSourcing: ["set -o vi",
                                                              "bind -m vi-insert '\"\\e[1;3D\": beginning-of-line'"])
    }

    /// The integration filters bind's listing with grep. A grep that colors its
    /// output must not hide the user's binding.
    func testBash_optionArrows_userBindingWinsWithColoringGrep() throws {
        try assertUserOptionArrowBindingWins(.bash,
                                             beforeSourcing: ["alias grep='grep --color=always'",
                                                              "bind '\"\\e[1;3D\": beginning-of-line'"])
    }

    /// A key bound to a macro is listed by bind -s, not bind -p, and must be
    /// left alone too. The macro here goes to the start of the line.
    func testBash_optionArrows_userMacroWins() throws {
        try assertUserOptionArrowBindingWins(.bash,
                                             beforeSourcing: ["bind '\"\\e[1;3D\": \"\\C-a\"'"])
    }

    /// In vi command mode the keys move by word as well. Unbound, the D at the
    /// end of the sequence would delete to the end of the line in zsh.
    func testZsh_optionArrows_boundInViCommandMode() throws {
        let output = try runShell(.zsh,
                                  beforeSourcing: [],
                                  steps: [.command("bindkey -M vicmd '^[[1;3D'; bindkey -M vicmd '^[[1;9C'\n")])
        XCTAssertTrue(output.contains("\"^[[1;3D\" backward-word"), "[zsh] Option-Left is not bound in vicmd")
        XCTAssertTrue(output.contains("\"^[[1;9C\" forward-word"), "[zsh] Option-Right is not bound in vicmd")
    }

    func testBash_optionArrows_boundInViCommandMode() throws {
        // In a UTF-8 locale, so bind spells ESC as \e.
        let output = try runShell(.bash,
                                  environment: ["LC_ALL": "en_US.UTF-8"],
                                  beforeSourcing: [],
                                  steps: [.command("bind -m vi-command -p | grep '1;[39][CD]'\n")])
        XCTAssertTrue(output.contains("\"\\e[1;3D\": backward-word"), "[bash] Option-Left is not bound in vi-command")
        XCTAssertTrue(output.contains("\"\\e[1;9C\": forward-word"), "[bash] Option-Right is not bound in vi-command")
    }

    /// With LC_ALL=C, bind -p spells ESC as \M- rather than \e.
    func testBash_optionArrows_userBindingWinsInCLocale() throws {
        try assertUserOptionArrowBindingWins(.bash,
                                             environment: ["LC_ALL": "C"],
                                             beforeSourcing: ["bind '\"\\e[1;3D\": beginning-of-line'"])
    }

    func testFish_baseline_emitsOnePromptAPerCommand() throws {
        try runShellBaseline(.fish)
    }

    func testTcsh_baseline_emitsOnePromptAPerCommand() throws {
        try runShellBaseline(.tcsh)
    }

    func testXonsh_baseline_emitsOnePromptAPerCommand() throws {
        // xonsh's prompt-toolkit sends CSI 6n (cursor-position-report) on
        // startup and waits for a response before running its main loop.
        // This harness doesn't speak back to the pty, so xonsh stalls before
        // it ever sources our integration. To exercise xonsh end-to-end the
        // harness would need to parse the byte stream for CSI 6n and emit a
        // synthetic CSI <row>;<col>R reply. That's strictly more
        // infrastructure than this PR is scoped for; tracking as a
        // follow-up.
        throw XCTSkip("xonsh needs synthetic CPR responses from the harness; see method comment")
    }

    func testNu_baseline_emitsOnePromptAPerCommand() throws {
        try runShellBaseline(.nu)
    }

    // MARK: - Implementation

    /// Aborting the line at the prompt makes zsh run precmd without preexec,
    /// which is what ^C does. A real ^C arrives as SIGINT, and the terminal
    /// flushes pending input when it does; depending on when it lands, zsh can
    /// lose the keys and never redraw. A key bound to send-break takes the same
    /// path as an ordinary character.
    private static let bindSendBreak = "bindkey '^X' send-break"
    private static let sendBreak = "\u{18}"

    private enum ShellStep {
        // Type text without waiting for anything.
        case keys(String)
        // Type text, then wait until the line editor is reading the next line.
        case command(String)
        // Wait until zsh has written `text`.
        case waitFor(String)
    }

    /// A command that prints `values` between [[ and ]]. The brackets are
    /// split in the typed text so the echoed command can't be mistaken for
    /// the output. `print -r` is zsh's; fish has no print builtin.
    private static func printValues(_ values: String, shell: SupportedShell = .zsh) -> String {
        let command = shell == .zsh ? "print -r --" : "echo"
        return "\(command) \"[\"\"[\(values)]\"\"]\"\n"
    }

    /// What the command from printValues(_:) printed.
    /// Whether the installed fish reports mark-prompt as off when
    /// fish_features=no-mark-prompt is set. `status test-feature` exits 1 for a
    /// feature that is off and 2 for one this fish doesn't know.
    private static func fishTurnsOffMarkPrompt() -> Bool {
        guard let fish = SupportedShell.fish.executablePath() else {
            return false
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: fish)
        process.arguments = ["-N", "-c", "status test-feature mark-prompt"]
        var env = ProcessInfo.processInfo.environment
        env["fish_features"] = "no-mark-prompt"
        process.environment = env
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 1
    }

    /// The text between each OSC 133;P;k=r and the B that closes it.
    private static func markedRightPrompts(in output: String) -> [String] {
        let pattern = "\u{1B}\\]133;P;k=r[^\u{07}]*\u{07}([^\u{1B}]*)\u{1B}\\]133;B"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let range = NSRange(output.startIndex..., in: output)
        return regex.matches(in: output, range: range).compactMap {
            Range($0.range(at: 1), in: output).map { String(output[$0]) }
        }
    }

    private static func printedValues(in output: String) -> String? {
        guard let start = output.range(of: "[["),
              let end = output.range(of: "]]", range: start.upperBound..<output.endIndex) else {
            return nil
        }
        return String(output[start.upperBound..<end.lowerBound])
    }

    /// Types a command, moves the cursor with Option-arrow sequences in both
    /// encodings iTerm2 uses (modifier 3 when Option is reported as Alt,
    /// modifier 9 otherwise), inserts X, and checks where it landed in the
    /// command's output.
    private func assertOptionArrowsMoveByWord(_ shell: SupportedShell,
                                              beforeSourcing: [String],
                                              file: StaticString = #filePath,
                                              line: UInt = #line) throws {
        let left = { (modifier: Int) in "\u{1B}[1;\(modifier)D" }
        let right = { (modifier: Int) in "\u{1B}[1;\(modifier)C" }
        var steps = [ShellStep]()
        var expected = [String]()
        for modifier in [3, 9] {
            // From the end of the line, one word left is the start of the last word.
            steps.append(.command("echo l\(modifier)a l\(modifier)b\(left(modifier))X\n"))
            expected.append("l\(modifier)a Xl\(modifier)b")
            // From the start of the first word, one word right is the start of
            // the next word in zsh and the end of this one in bash.
            steps.append(.command("echo r\(modifier)a r\(modifier)b\(left(modifier))\(left(modifier))\(right(modifier))X\n"))
            expected.append(shell == .zsh ? "r\(modifier)a Xr\(modifier)b" : "r\(modifier)aX r\(modifier)b")
        }
        let output = try runShell(shell, beforeSourcing: beforeSourcing, steps: steps)
        for text in expected {
            XCTAssertTrue(Self.containsOutputLine(text, in: output),
                          "[\(shell.rawValue)] expected the output line \(text.debugDescription); captured:\n"
                            + Data(output.utf8).escapedForLog,
                          file: file, line: line)
        }
    }

    /// A directory for a clone test, removed when the test ends, by its real
    /// path and by a path through a symbolic link to it.
    private func makeCloneDirectories() throws -> (real: String, linked: String) {
        let base = try FileManager.default.url(for: .itemReplacementDirectory,
                                               in: .userDomainMask,
                                               appropriateFor: FileManager.default.temporaryDirectory,
                                               create: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let real = base.appendingPathComponent("real dir")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let linked = base.appendingPathComponent("linked dir")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: real)
        return (real.resolvingSymlinksInPath().path, linked.path)
    }

    /// A directory with a bin/activate that does what a venv's does that
    /// matters here: it deactivates the one already active, keeping its own
    /// deactivate, and adds its bin to PATH.
    private func makeFakeVirtualEnvironment(in directory: String, named name: String) throws -> String {
        let venv = (directory as NSString).appendingPathComponent(name)
        try FileManager.default.createDirectory(atPath: venv + "/bin", withIntermediateDirectories: true)
        try """
            deactivate() {
                if [ -n "${_OLD_VIRTUAL_PATH:-}" ]; then
                    PATH="$_OLD_VIRTUAL_PATH"
                    export PATH
                    unset _OLD_VIRTUAL_PATH
                fi
                unset VIRTUAL_ENV
                if [ ! "${1:-}" = "nondestructive" ]; then
                    unset -f deactivate
                fi
            }
            deactivate nondestructive
            VIRTUAL_ENV='\(venv)'
            export VIRTUAL_ENV
            _OLD_VIRTUAL_PATH="$PATH"
            PATH="$VIRTUAL_ENV/bin:$PATH"
            export PATH

            """.write(toFile: venv + "/bin/activate", atomically: true, encoding: .utf8)
        return venv
    }

    /// The value it2 clone gives ITERM2_CLONE_STATE: single-quoted words, the
    /// directory and then NAME=VALUE, in base64.
    private func cloneState(directory: String, variables: [(String, String)]) -> String {
        let words = ([directory] + variables.map { $0.0 + "=" + $0.1 })
            .map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            .joined(separator: " ")
        return CloneSessionBuiltInFunction.environmentValue(for: words)
    }

    private func assertCloneStateLoads(_ shell: SupportedShell,
                                      file: StaticString = #filePath,
                                      line: UInt = #line) throws {
        let (real, linked) = try makeCloneDirectories()
        let venv = try makeFakeVirtualEnvironment(in: linked, named: "venv")
        // One the new shell's startup files activated, as some do in every shell.
        let startupVenv = try makeFakeVirtualEnvironment(in: linked, named: "startup venv")
        // Names the loader and its caller use for themselves are taken too.
        let state = cloneState(directory: real,
                               variables: [("PWD", linked),
                                       ("CLONE_TEST", "a b'c\"d=e"),
                                       ("STATUS", "7"),
                                       ("file", "f"),
                                       ("TERM_SESSION_ID", "from-clone"),
                                       ("VIRTUAL_ENV", venv),
                                       ("PATH", venv + "/bin:/custom/bin:/usr/bin:/bin")])
        let values = "$PWD|$CLONE_TEST|$STATUS|$file|$PATH|$X|${ITERM2_CLONE_STATE-unset}|$TERM_SESSION_ID"
        let output = try runShell(shell,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [". '\(startupVenv)/bin/activate'"],
                                  steps: [.keys("X=\"$PATH\"; deactivate; " + Self.printValues(values, shell: shell))])
        // A session's own variable is not taken.
        XCTAssertFalse(output.contains("from-clone"), "[\(shell.rawValue)] TERM_SESSION_ID was taken",
                       file: file, line: line)
        // The first prompt reports the last command's status, not the variable's.
        XCTAssertFalse(output.contains("133;D;7;"), "[\(shell.rawValue)] STATUS became the exit status",
                       file: file, line: line)
        // Shell Integration puts ~/.iterm2/bin first, when there is one, after loading the state.
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        let it2Bin = (home as NSString).appendingPathComponent(".iterm2/bin")
        let it2BinPrefix = FileManager.default.fileExists(atPath: it2Bin) ? it2Bin + ":" : ""
        XCTAssertEqual(Self.printedValues(in: output)?.components(separatedBy: "|").prefix(7).joined(separator: "|"),
                       "\(linked)|a b'c\"d=e|7|f|/custom/bin:/usr/bin:/bin|\(it2BinPrefix)\(venv)/bin:/custom/bin:/usr/bin:/bin|unset",
                       "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog,
                       file: file, line: line)
    }

    private func assertCloneStateFirstPromptHookSeesIt(_ shell: SupportedShell,
                                                       hook: String,
                                                       file: StaticString = #filePath,
                                                       line: UInt = #line) throws {
        let (real, _) = try makeCloneDirectories()
        let state = cloneState(directory: real, variables: [("CLONE_TEST", "cloned")])
        let output = try runShell(shell,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [hook],
                                  steps: [.keys(Self.printValues("$FIRST", shell: shell))])
        XCTAssertEqual(Self.printedValues(in: output), real + "|cloned",
                       "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog,
                       file: file, line: line)
    }

    private func assertCloneStateControlCharactersSurvive(_ shell: SupportedShell,
                                                          file: StaticString = #filePath,
                                                          line: UInt = #line) throws {
        let (real, _) = try makeCloneDirectories()
        let state = cloneState(directory: real, variables: [("CLONE_TEST", "a\u{1}b\u{7f}c")])
        let output = try runShell(shell,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [],
                                  steps: [.keys(Self.printValues("$(printf %s \"$CLONE_TEST\" | od -An -tx1 | tr -d ' \\n')", shell: shell))])
        XCTAssertEqual(Self.printedValues(in: output), "6101627f63",
                       "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog,
                       file: file, line: line)
    }

    private func assertCloneStateValuesAreNotRun(_ shell: SupportedShell,
                                                 file: StaticString = #filePath,
                                                 line: UInt = #line) throws {
        let (real, linked) = try makeCloneDirectories()
        let marker = (linked as NSString).appendingPathComponent("ran")
        let value = "$(touch '\(marker)')`touch '\(marker)'`"
        let state = cloneState(directory: real, variables: [("CLONE_TEST", value)])
        let output = try runShell(shell,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [],
                                  steps: [.keys(Self.printValues("${#CLONE_TEST}", shell: shell))])
        XCTAssertEqual(Self.printedValues(in: output), String(value.count),
                       "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog,
                       file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker),
                       "[\(shell.rawValue)] a value was run", file: file, line: line)
    }

    /// The Clone Session reports in a shell's output: the token, the key, and the decoded words.
    private static func cloneReports(in output: String) -> [(token: String, key: String, words: String)] {
        let pattern = "\u{1B}\\]1337;CloneState=([^:\u{07}]*):([^:\u{07}]*):([^\u{07}]*)\u{07}"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        return regex.matches(in: output, range: NSRange(output.startIndex..., in: output)).compactMap { match in
            func group(_ i: Int) -> String {
                return Range(match.range(at: i), in: output).map { String(output[$0]) } ?? ""
            }
            var encoded = group(3).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
            guard let data = Data(base64Encoded: encoded), let words = String(data: data, encoding: .utf8) else {
                return nil
            }
            return (group(1), group(2), words)
        }
    }

    private func assertCloneReportCarriesChangesSinceStartup(_ shell: SupportedShell,
                                                             beforeSourcing: [String] = [],
                                                             file: StaticString = #filePath,
                                                             line: UInt = #line) throws {
        let (real, _) = try makeCloneDirectories()
        let changes: String
        switch shell {
        case .fish: changes = "set -gx CLONE_NEW \"it's\"; set -gx CLONE_COPY \"$CLONE_LINES\"; set -e CLONE_GONE"
        case .xonsh: changes = "$CLONE_NEW = \"it's\"; $CLONE_COPY = $CLONE_LINES; del $CLONE_GONE"
        case .nu: changes = "$env.CLONE_NEW = \"it's\"; $env.CLONE_COPY = $env.CLONE_LINES; hide-env CLONE_GONE"
        case .tcsh: changes = "setenv CLONE_NEW \"it's\"; setenv CLONE_COPY $CLONE_LINES:q; unsetenv CLONE_GONE"
        default: changes = "export CLONE_NEW=\"it's\" CLONE_COPY=\"$CLONE_LINES\"; unset CLONE_GONE"
        }
        // Unchanged variables named like ones the reporting code uses itself, which must neither
        // be mistaken for changes nor hide real ones.
        // CLONE_LINES is copied, to see a value's own newlines, inside and at the end, come through.
        var environment = ["ITERM2_CLONE_TOKEN": "token-123", "CLONE_GONE": "x", "CLONE_SAME": "y",
                           "CLONE_LINES": "it's\nhere\n\n"]
        for name in ["name", "names", "value", "words", "word", "dir", "directory", "format", "reply",
                     "rest", "id", "reported", "encoded", "baseline", "state", "was", "had", "now", "STATUS"] {
            environment[name] = "kept"
        }
        let output = try runShell(shell,
                                  environment: environment,
                                  beforeSourcing: beforeSourcing,
                                  steps: [.command(changes + "; cd '\(real)'\n"),
                                          .command("true\n"),
                                          .keys(Self.printValuesWithSh("$(env | grep -c -e token-123 -e ^__iterm2_clone -e ^__iterm2_cb_)", shell: shell)),
                                          // Last: under bash's set -a it prints exported functions,
                                          // whose [[ ]] would look like the printed value.
                                          .command("/usr/bin/env\n")])
        let reports = Self.cloneReports(in: output)
        let log = "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog
        guard reports.count >= 2 else {
            XCTFail("expected two reports; " + log, file: file, line: line)
            return
        }
        XCTAssertEqual(reports[0].token, "token-123", log, file: file, line: line)
        XCTAssertEqual(reports[0].key.count, 32, log, file: file, line: line)
        XCTAssertFalse(reports[0].words.contains("CLONE"), log, file: file, line: line)
        XCTAssertFalse(reports[0].words.contains("kept"), log, file: file, line: line)
        XCTAssertEqual(reports[1].token, "", log, file: file, line: line)
        XCTAssertEqual(reports[1].key, reports[0].key, log, file: file, line: line)
        XCTAssertEqual(reports[1].words,
                       "'\(real)' 'CLONE_COPY=it'\\''s\nhere\n\n' 'CLONE_NEW=it'\\''s' 'CLONE_GONE'",
                       log, file: file, line: line)
        // Nothing changed at the prompt after `true`, so nothing more was reported.
        XCTAssertEqual(reports.count, 2, log, file: file, line: line)
        XCTAssertEqual(Self.printedValues(in: output), "0", "token or key in the environment; " + log,
                       file: file, line: line)
        // The key appears in each report and nowhere else, so not in what env printed.
        XCTAssertEqual(output.components(separatedBy: reports[0].key).count - 1, reports.count,
                       "key in the environment; " + log, file: file, line: line)
    }

    private func assertNoCloneReportInTmuxOrWithoutAToken(_ shell: SupportedShell,
                                                         file: StaticString = #filePath,
                                                         line: UInt = #line) throws {
        let change: String
        switch shell {
        case .fish: change = "set -gx CLONE_NEW 1"
        case .xonsh: change = "$CLONE_NEW = '1'"
        case .nu: change = "$env.CLONE_NEW = '1'"
        case .tcsh: change = "setenv CLONE_NEW 1"
        default: change = "export CLONE_NEW=1"
        }
        for environment in [["ITERM2_CLONE_TOKEN": "token-123", "TMUX": "/tmp/tmux,1,0"], [:]] {
            let output = try runShell(shell, environment: environment, beforeSourcing: [],
                                      steps: [.command(change + "\n"),
                                              .command("true\n"),
                                              .keys(Self.printValuesWithSh("$(env | grep -c token-123)", shell: shell))])
            let log = "[\(shell.rawValue)] \(environment): " + Data(output.utf8).escapedForLog
            XCTAssertTrue(Self.cloneReports(in: output).isEmpty, log, file: file, line: line)
            XCTAssertEqual(Self.printedValues(in: output), "0", log, file: file, line: line)
        }
    }

    private func assertCloneStateBareNameUnsets(_ shell: SupportedShell,
                                                file: StaticString = #filePath,
                                                line: UInt = #line) throws {
        let (real, _) = try makeCloneDirectories()
        let words = "'\(real)' 'CLONE_TEST=cloned' 'CLONE_GONE'"
        let output = try runShell(shell,
                                  environment: ["ITERM2_CLONE_STATE": CloneSessionBuiltInFunction.environmentValue(for: words),
                                                "CLONE_GONE": "still here"],
                                  beforeSourcing: [],
                                  steps: [.keys(Self.printValuesWithSh("$CLONE_TEST|${CLONE_GONE-unset}", shell: shell))])
        XCTAssertEqual(Self.printedValues(in: output), "cloned|unset",
                       "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog, file: file, line: line)
    }

    /// A command any shell can run that prints, in [[ ]], what /bin/sh sees of `values`. It's
    /// single-quoted, which fish, nushell and tcsh take as it is, and xonsh does as a raw string.
    private static func printValuesWithSh(_ values: String, shell: SupportedShell) -> String {
        let prefix = shell == .xonsh ? "r" : ""
        return "/bin/sh -c \(prefix)'printf \"[\"\"[%s]\"\"]\\n\" \"\(values)\"'\n"
    }

    /// ~/.iterm2/bin and a colon if Shell Integration puts it first on PATH here.
    private static var it2BinPathPrefix: String {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        let it2Bin = (home as NSString).appendingPathComponent(".iterm2/bin")
        return FileManager.default.fileExists(atPath: it2Bin) ? it2Bin + ":" : ""
    }

    private func assertCloneStateLoadsThroughHelper(_ shell: SupportedShell,
                                                    startupFiles: String? = nil,
                                                    file: StaticString = #filePath,
                                                    line: UInt = #line) throws {
        let (real, linked) = try makeCloneDirectories()
        let marker = (linked as NSString).appendingPathComponent("ran")
        let ran = "$(touch '\(marker)')`touch '\(marker)'`"
        // Every character a shell might take for syntax: quotes, history, backslashes, a newline,
        // control characters, and more than ASCII.
        let awkward = "a b'c\"d=e!f\\g\nh\\\ni\u{1}\u{7f}ü$x"
        let state = cloneState(directory: real,
                               variables: [("PWD", linked),
                                           ("CLONE_TEST", awkward),
                                           ("RUN_TEST", ran),
                                           ("EMPTY_TEST", ""),
                                           ("TERM_SESSION_ID", "from-clone"),
                                           ("PATH", "/custom/bin:/usr/bin:/bin"),
                                           // Last, as on Linux, where _ comes after every other
                                           // name: one that isn't taken.
                                           ("_", "/usr/bin/env")])
        let hex = Data(awkward.utf8).map { String(format: "%02x", $0) }.joined()
        let values = "$PWD|$(printf %s \"$CLONE_TEST\" | od -An -tx1 | tr -d \" \\n\")|${#RUN_TEST}|${EMPTY_TEST-unset}|${ITERM2_CLONE_STATE-unset}|$PATH"
        let output = try runShell(shell,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: [],
                                  startupFiles: startupFiles,
                                  steps: [.keys(Self.printValuesWithSh(values, shell: shell))])
        XCTAssertFalse(output.contains("from-clone"), "[\(shell.rawValue)] TERM_SESSION_ID was taken",
                       file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker),
                       "[\(shell.rawValue)] a value was run", file: file, line: line)
        XCTAssertEqual(Self.printedValues(in: output),
                       "\(linked)|\(hex)|\(ran.count)||unset|\(Self.it2BinPathPrefix)/custom/bin:/usr/bin:/bin",
                       "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog,
                       file: file, line: line)
    }

    /// Returns what the shell wrote.
    @discardableResult
    private func assertCloneStateActivatesVirtualEnvironment(_ shell: SupportedShell,
                                                            script: String,
                                                            contents: (String) -> String,
                                                            staleVariables: [(String, String)] = [],
                                                            activatedAtStartup: Bool = false,
                                                            file: StaticString = #filePath,
                                                            line: UInt = #line) throws -> String {
        let (real, linked) = try makeCloneDirectories()
        let venv = (linked as NSString).appendingPathComponent("venv")
        try FileManager.default.createDirectory(atPath: venv + "/bin", withIntermediateDirectories: true)
        try contents(venv).write(toFile: venv + "/bin/" + script, atomically: true, encoding: .utf8)
        // Another venv, activated before Shell Integration loads, as startup files would.
        var beforeSourcing = [String]()
        if activatedAtStartup {
            let startupVenv = (linked as NSString).appendingPathComponent("startup-venv")
            try FileManager.default.createDirectory(atPath: startupVenv + "/bin", withIntermediateDirectories: true)
            try contents(startupVenv).write(toFile: startupVenv + "/bin/" + script, atomically: true, encoding: .utf8)
            beforeSourcing = ["source '\(startupVenv)/bin/\(script)'"]
        }
        let state = cloneState(directory: real,
                               variables: [("VIRTUAL_ENV", venv),
                                           ("PATH", venv + "/bin:/custom/bin:/usr/bin:/bin")] + staleVariables)
        // .command waits for the next prompt's marks, so the prompt deactivate brings back must
        // be marked.
        let output = try runShell(shell,
                                  environment: ["ITERM2_CLONE_STATE": state],
                                  beforeSourcing: beforeSourcing,
                                  steps: [.command(Self.printValuesWithSh("$VIRTUAL_ENV|$PATH", shell: shell)),
                                          .command("deactivate\n"),
                                          .command("true\n"),
                                          .keys(Self.printValuesWithSh("${VIRTUAL_ENV-none}|$PATH", shell: shell)
                                                    .replacingOccurrences(of: "[\"\"[", with: "{\"\"{")
                                                    .replacingOccurrences(of: "]\"\"]", with: "}\"\"}"))])
        XCTAssertEqual(Self.printedValues(in: output),
                       "\(venv)|\(Self.it2BinPathPrefix)\(venv)/bin:/custom/bin:/usr/bin:/bin",
                       "[\(shell.rawValue)] captured:\n" + Data(output.utf8).escapedForLog,
                       file: file, line: line)
        XCTAssertTrue(output.contains("{{none|/custom/bin:/usr/bin:/bin}}"),
                      "[\(shell.rawValue)] deactivate didn't work; captured:\n" + Data(output.utf8).escapedForLog,
                      file: file, line: line)
        return output
    }

    private func assertSquelchCommandMarksStopsCAndD(_ shell: SupportedShell,
                                                     file: StaticString = #filePath,
                                                     line: UInt = #line) throws {
        // Without D the harness can't tell when a command is done, so the
        // command is typed ahead and its output waited for.
        let output = try runShell(shell,
                                  beforeSourcing: ["ITERM2_SQUELCH_COMMAND_MARKS=1"],
                                  steps: [.keys("echo SQ_\"\"OUT\n"),
                                          .waitFor("SQ_OUT")])
        let data = Data(output.utf8)
        XCTAssertFalse(data.contains(osc133Kind: "C") || data.contains(osc133Kind: "D"),
                       "[\(shell.rawValue)] C or D was sent; captured:\n" + data.escapedForLog,
                       file: file, line: line)
        XCTAssertTrue(data.contains(osc133Kind: "A") && data.contains(osc133Kind: "B"),
                      "[\(shell.rawValue)] the prompt was not marked", file: file, line: line)
        // No D closes an aid, so none may be opened, or iTerm2 would treat every
        // later command as part of the first.
        XCTAssertFalse(data.contains(asciiString: "aid="),
                       "[\(shell.rawValue)] a mark carried an aid; captured:\n" + data.escapedForLog,
                       file: file, line: line)
        XCTAssertTrue(data.contains(asciiString: "\u{1B}]7;"), "[\(shell.rawValue)] the directory was not reported",
                      file: file, line: line)
    }

    /// Whether a command printed `text` as a whole line. The first line of a
    /// command's output follows the BEL that ends the OSC 133;C mark.
    private static func containsOutputLine(_ text: String, in output: String) -> Bool {
        return output.contains("\n\(text)\r\n") || output.contains("\u{07}\(text)\r\n")
    }

    /// With Option-Left bound by the user to beginning-of-line, typing at the
    /// start of the line must work, so the integration did not replace it.
    private func assertUserOptionArrowBindingWins(_ shell: SupportedShell,
                                                  environment: [String: String] = [:],
                                                  beforeSourcing: [String],
                                                  file: StaticString = #filePath,
                                                  line: UInt = #line) throws {
        let output = try runShell(shell,
                                  environment: environment,
                                  beforeSourcing: beforeSourcing,
                                  steps: [.command("u1 u2\u{1B}[1;3Decho pre\n")])
        XCTAssertTrue(Self.containsOutputLine("preu1 u2", in: output),
                      "[\(shell.rawValue)] the user's binding for Option-Left was replaced; captured:\n"
                        + Data(output.utf8).escapedForLog,
                      file: file, line: line)
    }

    private func runZsh(beforeSourcing: [String], steps: [ShellStep]) throws -> String {
        return try runShell(.zsh, beforeSourcing: beforeSourcing, steps: steps)
    }

    /// Runs `shell` with `environment` added, sends `beforeSourcing`, sources
    /// the integration, performs `steps`, and returns everything the shell
    /// wrote once it has printed a sentinel after the last step. Throws
    /// XCTSkip when the shell or the project root is unavailable.
    /// `startupFiles` runs right after sourcing, before the first prompt, as the startup files
    /// do after an automatic install sources the integration from .zshenv.
    private func runShell(_ shell: SupportedShell,
                          environment: [String: String] = [:],
                          beforeSourcing: [String],
                          startupFiles: String? = nil,
                          steps: [ShellStep]) throws -> String {
        guard let executable = shell.executablePath() else {
            throw XCTSkip("\(shell.rawValue) is not installed on this machine")
        }
        guard let projectRoot = Self.projectRoot() else {
            throw XCTSkip("PROJECT_ROOT not set; run via tools/run_shell_integration_live.sh")
        }
        let integrationPath = (projectRoot as NSString)
            .appendingPathComponent("Resources/shell_integration/\(shell.integrationFilename())")

        var env = ProcessInfo.processInfo.environment
        env["TERM_PROGRAM"] = "iTerm.app"
        env["LC_TERMINAL"] = "iTerm2"
        env["TERM"] = "xterm-256color"
        env.removeValue(forKey: "ITERM_SHELL_INTEGRATION_INSTALLED")
        // Xcode's malloc diagnostics describe the test runner, not a user's
        // shell, and every subprocess the integration starts would print their
        // log lines into the terminal, where they'd land in recorded commands.
        for key in env.keys where key.hasPrefix("Malloc") {
            env.removeValue(forKey: key)
        }
        env.merge(environment) { _, new in new }

        let captured = NSMutableData()
        let lock = NSLock()
        let liveShell = try LiveShell(shellPath: executable,
                                      arguments: shell.arguments(for: executable),
                                      environment: env,
                                      answersTerminalQueries: shell.waitsForTerminalQueryReplies,
                                      onBytes: { bytes, length in
                                          lock.lock()
                                          captured.append(bytes, length: length)
                                          lock.unlock()
                                      })
        defer {
            liveShell.terminate()
        }
        func snapshot() -> Data {
            lock.lock(); defer { lock.unlock() }
            return captured as Data
        }
        for line in beforeSourcing {
            liveShell.send(line + "\n")
        }
        // What the shell writes once its line editor is reading again. zsh's
        // precmd sends OSC 133;D early on, then runs subprocesses while it
        // decorates the prompt, so D alone doesn't mean the shell is ready: a
        // key sent then would reach precmd instead of the line editor. A theme
        // may also rebuild the prompt without our A mark, so A can't be relied
        // on either.
        let lineEditorReading = shell.lineEditorReadingMarker
        func lineEditorIsReading(afterFirst marker: Data, from offset: Int) -> Bool {
            let data = snapshot()
            guard let found = data.range(of: marker, in: offset..<data.count) else {
                return false
            }
            return data.range(of: lineEditorReading, in: found.upperBound..<data.count) != nil
        }
        func waitForLineEditor(afterFirst marker: Data, from offset: Int, _ description: String) throws {
            do {
                try liveShell.waitUntil(description, timeout: 8.0) {
                    lineEditorIsReading(afterFirst: marker, from: offset)
                }
            } catch {
                print("[\(shell.rawValue)] \(error); captured:\n" + snapshot().escapedForLog)
                throw error
            }
        }

        let sourced = snapshot().count
        var source = shell.sourceCommand(integrationPath: integrationPath)
        if let startupFiles {
            // On the same line, so no prompt comes between them.
            source = String(source.dropLast()) + "; " + startupFiles + "\n"
        }
        liveShell.send(source)
        try waitForLineEditor(afterFirst: Data("ShellIntegrationVersion=".utf8),
                              from: sourced,
                              "integration loaded")
        for step in steps {
            switch step {
            case .keys(let text):
                liveShell.send(text)
            case .command(let text):
                let sent = snapshot().count
                liveShell.send(text)
                // The command's exit status is reported with D before the next
                // prompt, then the line editor starts reading.
                try waitForLineEditor(afterFirst: Data("\u{1B}]133;D".utf8),
                                      from: sent,
                                      "line editor reading after \(text.debugDescription)")
            case .waitFor(let text):
                try liveShell.waitUntil(text, timeout: 8.0) {
                    snapshot().contains(asciiString: text)
                }
            }
        }
        liveShell.send(shell.sentinelCommand)
        do {
            try liveShell.waitUntil("sentinel", timeout: 8.0) {
                snapshot().contains(asciiString: "DONE_SENTINEL")
            }
        } catch {
            print("[\(shell.rawValue)] \(error); captured:\n" + snapshot().escapedForLog)
            throw error
        }
        return String(decoding: snapshot(), as: UTF8.self)
    }

    private enum SupportedShell: String {
        case zsh, bash, fish, tcsh, xonsh, nu

        func executablePath() -> String? {
            let candidates: [String]
            switch self {
            case .zsh:   candidates = ["/bin/zsh", "/usr/local/bin/zsh", "/opt/homebrew/bin/zsh"]
            case .bash:  candidates = ["/bin/bash", "/usr/local/bin/bash", "/opt/homebrew/bin/bash"]
            case .fish:  candidates = ["/usr/local/bin/fish", "/opt/homebrew/bin/fish", "/usr/bin/fish"]
            case .tcsh:  candidates = ["/bin/tcsh", "/usr/bin/tcsh", "/usr/local/bin/tcsh"]
            case .xonsh: candidates = ["/usr/local/bin/xonsh", "/opt/homebrew/bin/xonsh", "/usr/bin/xonsh"]
            case .nu:    candidates = ["/opt/homebrew/bin/nu", "/usr/local/bin/nu", "/usr/bin/nu"]
            }
            return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        }

        func arguments(for executable: String) -> [String] {
            switch self {
            case .zsh:   return [executable, "-f", "-i"]
            case .bash:  return [executable, "--noprofile", "--norc", "-i"]
            case .fish:  return [executable, "-i", "-N"]
            case .tcsh:  return [executable, "-f", "-i"]
            case .xonsh: return [executable, "--no-rc", "-i"]
            case .nu:    return [executable, "--no-config-file", "--interactive"]
            }
        }

        // Shells that query the terminal on startup and wait for the answer
        // before they read any input: nushell's reedline asks for the cursor
        // position, and fish 4 for the device attributes.
        var waitsForTerminalQueryReplies: Bool {
            switch self {
            case .nu, .fish:
                return true
            case .zsh, .bash, .tcsh, .xonsh:
                return false
            }
        }

        // nushell emits the OSC 133 marks itself (the script only turns that
        // on), and reedline tags the primary prompt with k=i.
        var marksAreTheShellsOwn: Bool {
            switch self {
            case .nu:
                return true
            case .zsh, .bash, .fish, .tcsh, .xonsh:
                return false
            }
        }

        func integrationFilename() -> String {
            switch self {
            case .zsh:   return "iterm2_shell_integration.zsh"
            case .bash:  return "iterm2_shell_integration.bash"
            case .fish:  return "iterm2_shell_integration.fish"
            case .tcsh:  return "iterm2_shell_integration.tcsh"
            case .xonsh: return "iterm2_shell_integration.xonsh"
            case .nu:    return "iterm2_shell_integration.nu"
            }
        }

        func sourceCommand(integrationPath: String) -> String {
            switch self {
            case .zsh, .bash, .fish, .tcsh:
                return "source \(integrationPath)\n"
            case .xonsh:
                return "execx(open('\(integrationPath)').read())\n"
            case .nu:
                // source needs a parse-time constant path; a quoted literal is one.
                return "source '\(integrationPath)'\n"
            }
        }

        var testCommand: String { "echo iterm2_shell_test_token\n" }

        /// Prints DONE_SENTINEL, which the command line it's typed on doesn't contain.
        var sentinelCommand: String {
            switch self {
            case .nu:
                return "echo (\"DONE_\" + \"SENTINEL\")\n"
            case .xonsh:
                return "echo @(\"DONE_\" + \"SENTINEL\")\n"
            case .zsh, .bash, .fish, .tcsh:
                return "echo \"DONE_\"\"SENTINEL\"\n"
            }
        }

        // Written after a command's D once the line editor is reading the next
        // line. zle enables bracketed paste each time it starts reading. fish
        // enables it before drawing the prompt, and the integration's D may
        // come from fish_prompt, so use the B that ends fish_prompt instead;
        // fish reads keys in raw mode, so anything typed after it is kept, and
        // the same goes for tcsh and bash.
        var lineEditorReadingMarker: Data {
            switch self {
            case .fish, .tcsh, .bash:
                // tcsh's line editor doesn't use bracketed paste at all, and
                // neither does the readline in the bash 3.2 that comes with macOS.
                return Data("\u{1B}]133;B".utf8)
            case .zsh, .xonsh, .nu:
                return Data("\u{1B}[?2004h".utf8)
            }
        }
    }

    /// Runs `shell` with the integration, sends one command, and checks the
    /// baseline OSC 133 traffic. `beforeSourcing` is sent to the shell before
    /// the integration is sourced. Returns everything the shell wrote, or nil
    /// if the integration file is missing.
    @discardableResult
    private func runShellBaseline(_ shell: SupportedShell, beforeSourcing: String? = nil) throws -> Data? {
        guard let executable = shell.executablePath() else {
            throw XCTSkip("\(shell.rawValue) is not installed on this machine")
        }
        guard let projectRoot = Self.projectRoot() else {
            throw XCTSkip("PROJECT_ROOT not set; run via tools/run_shell_integration_live.sh")
        }
        let integrationPath = (projectRoot as NSString)
            .appendingPathComponent("Resources/shell_integration/\(shell.integrationFilename())")
        guard FileManager.default.fileExists(atPath: integrationPath) else {
            XCTFail("Shell integration file not found at \(integrationPath)")
            return nil
        }

        var env = ProcessInfo.processInfo.environment
        env["TERM_PROGRAM"] = "iTerm.app"
        env["LC_TERMINAL"] = "iTerm2"
        env["TERM"] = "xterm-256color"
        env.removeValue(forKey: "ITERM_SHELL_INTEGRATION_INSTALLED")

        let capturedBytes = NSMutableData()
        let captureLock = NSLock()

        let liveShell = try LiveShell(
            shellPath: executable,
            arguments: shell.arguments(for: executable),
            environment: env,
            answersTerminalQueries: shell.waitsForTerminalQueryReplies,
            onBytes: { bytes, length in
                captureLock.lock()
                capturedBytes.append(bytes, length: length)
                captureLock.unlock()
            })

        let launchDate = Date()

        // Waits like LiveShell.waitUntil, but on a timeout records everything
        // the shell wrote so far, so a failure shows where the shell stalled.
        func waitUntil(_ description: String, timeout: TimeInterval, _ predicate: () -> Bool) throws {
            do {
                try liveShell.waitUntil(description, timeout: timeout, predicate)
            } catch {
                let snapshot: Data = {
                    captureLock.lock(); defer { captureLock.unlock() }
                    return capturedBytes as Data
                }()
                let elapsed = String(format: "%.1f", Date().timeIntervalSince(launchDate))
                let dump = "[\(shell.rawValue)] \(error) after \(elapsed)s; captured \(snapshot.count) bytes:\n"
                    + snapshot.escapedForLog
                print(dump)
                let attachment = XCTAttachment(string: dump)
                attachment.name = "\(shell.rawValue) capture at timeout"
                attachment.lifetime = .keepAlways
                add(attachment)
                throw error
            }
        }

        if let beforeSourcing {
            liveShell.send(beforeSourcing)
        }
        liveShell.send(shell.sourceCommand(integrationPath: integrationPath))

        // Wait for the integration's ShellIntegrationVersion announcement
        // (OSC 1337) which the script prints right after sourcing.
        try waitUntil("integration loaded", timeout: 8.0) {
            captureLock.lock(); defer { captureLock.unlock() }
            return capturedBytes.contains(asciiString: "ShellIntegrationVersion=")
        }
        let afterSourceByteCount = { () -> Int in
            captureLock.lock(); defer { captureLock.unlock() }
            return capturedBytes.length
        }()

        liveShell.send(shell.testCommand)

        // Wait for D;<code> *after* command start and a fresh A (the
        // post-command prompt). We count occurrences in the suffix after
        // the source-complete point.
        try waitUntil("post-command D and A", timeout: 8.0) {
            captureLock.lock(); defer { captureLock.unlock() }
            let snapshot = capturedBytes as Data
            let suffix = snapshot.subdata(in: afterSourceByteCount..<snapshot.count)
            return suffix.contains(osc133Kind: "D") && suffix.contains(osc133Kind: "A")
        }

        liveShell.terminate()

        // ------------------------------------------------------------------
        // Baseline assertions
        // ------------------------------------------------------------------

        let recorded = capturedBytes as Data

        // (a) Integration loaded.
        XCTAssertTrue(recorded.contains(asciiString: "ShellIntegrationVersion="),
                      "[\(shell.rawValue)] integration did not announce its version")

        // (b) At least one prompt-start (133;A) and one command-end (133;D)
        // were emitted. We don't pin an exact count here because each shell
        // has different startup churn (zsh might prefix with an extra D
        // from the initial precmd hook, bash may not, etc.); we just want
        // to lock in that the integration is producing OSC 133 traffic.
        let aOccurrences = recorded.osc133Args(forKind: "A")
        let dOccurrences = recorded.osc133Args(forKind: "D")
        XCTAssertGreaterThanOrEqual(aOccurrences.count, 1,
                                    "[\(shell.rawValue)] expected at least one OSC 133;A")
        XCTAssertGreaterThanOrEqual(dOccurrences.count, 1,
                                    "[\(shell.rawValue)] expected at least one OSC 133;D")

        // (c) None of today's A markers carry a `k=` attribute. PR 3 will
        // introduce `k=s` on PS2 lines for zsh/bash; that will rewrite this
        // assertion shell-by-shell. A shell that emits its own marks may tag
        // the primary prompt as initial (k=i); nothing else is expected.
        for args in aOccurrences {
            let kinds = args.split(separator: ";").filter { $0.hasPrefix("k=") }
            if shell.marksAreTheShellsOwn {
                XCTAssertTrue(kinds.allSatisfy { $0 == "k=i" },
                              "[\(shell.rawValue)] OSC 133;A carries an unexpected `k=` in args '\(args)'")
            } else {
                XCTAssertTrue(kinds.isEmpty,
                              "[\(shell.rawValue)] OSC 133;A unexpectedly carries `k=` in args '\(args)'")
            }
        }

        // (d) D arguments parse as digits (return codes), or are empty.
        // Defensive: locks in that we're not emitting malformed D sequences.
        for args in dOccurrences {
            let value = args.split(separator: ";").first.map(String.init) ?? ""
            if !value.isEmpty {
                XCTAssertNotNil(Int(value),
                                "[\(shell.rawValue)] OSC 133;D arg '\(args)' should start with a numeric return code")
            }
        }
        return recorded
    }
}

// MARK: - OSC 133 byte-scanning helpers

private extension Data {
    /// The bytes as printable ASCII: ESC as \e, backslash, other control and
    /// non-ASCII bytes as \xNN, and newlines kept so the dump reads like the
    /// screen.
    var escapedForLog: String {
        var result = ""
        for byte in self {
            switch byte {
            case 0x1B:
                result += "\\e"
            case 0x0A:
                result += "\\n\n"
            case 0x20..<0x7F where byte != 0x5C:
                result.append(Character(UnicodeScalar(byte)))
            default:
                result += String(format: "\\x%02X", byte)
            }
        }
        return result
    }

    func contains(asciiString s: String) -> Bool {
        guard let needle = s.data(using: .ascii) else { return false }
        return range(of: needle) != nil
    }

    /// True if this data contains an `ESC ] 133 ; <kind>` opening sequence.
    /// Doesn't validate the terminator — just detects the kind prefix.
    func contains(osc133Kind kind: String) -> Bool {
        return !osc133Args(forKind: kind).isEmpty
    }

    /// Find every `ESC ] 133 ; <kind>[...args...] <terminator>` and return
    /// each match's argument string (between the kind character and the
    /// terminator). `<terminator>` is BEL (0x07) or ESC \.
    func osc133Args(forKind kind: String) -> [String] {
        var results: [String] = []
        let bytes = [UInt8](self)
        let prefix: [UInt8] = [0x1B, 0x5D, 0x31, 0x33, 0x33, 0x3B] + Array(kind.utf8)
        var i = 0
        while i + prefix.count <= bytes.count {
            var matched = true
            for j in 0..<prefix.count {
                if bytes[i + j] != prefix[j] { matched = false; break }
            }
            if !matched {
                i += 1
                continue
            }
            // Found the prefix. Scan until BEL or ESC.
            var end = i + prefix.count
            while end < bytes.count {
                let b = bytes[end]
                if b == 0x07 || b == 0x1B { break }
                end += 1
            }
            let argBytes = Array(bytes[(i + prefix.count)..<end])
            if let s = String(bytes: argBytes, encoding: .ascii) {
                results.append(s)
            }
            i = end
        }
        return results
    }
}

private extension NSMutableData {
    func contains(asciiString s: String) -> Bool {
        return (self as Data).contains(asciiString: s)
    }
}
