import XCTest
@testable import iTerm2SharedARC

// What the Claude Code integration tells every agent and subagent: the global prompt, then the
// browser instructions when there is a browser.
final class ClaudeCodeAgentInstructionsTests: XCTestCase {
    private typealias Instructions = ClaudeCodeAgentInstructions
    private let browserCommand = "it2 session set-var --peer-name Browser user.browserURL '<URL>'"

    private func defaults(browserCommand: String?) -> String {
        return Instructions.text(globalPrompt: iTermDefaultAIPromptClaudeCodeAgents,
                                 browserPrompt: iTermDefaultAIPromptClaudeCodeBrowser,
                                 browserCommand: browserCommand)
    }

    // The global prompt is for the user's own instructions, so it starts empty, and with the
    // defaults an agent outside a workgroup with a browser is told nothing.
    func testDefaultsWithoutABrowserSayNothing() {
        XCTAssertEqual(iTermDefaultAIPromptClaudeCodeAgents, "")
        XCTAssertEqual(defaults(browserCommand: nil), "")
    }

    // With a browser, the default instructions end with just the command, so the allow rule
    // covers all of what the agent runs, and say they hold while a skill has taken over the turn.
    func testDefaultsWithABrowser() {
        let text = defaults(browserCommand: browserCommand)
        XCTAssertTrue(text.hasSuffix("\n" + browserCommand))
        XCTAssertTrue(text.contains("ignore any failure"))
        XCTAssertTrue(text.contains("skill or slash command"))
        XCTAssertFalse(text.contains("{{"))
    }

    // The global prompt goes everywhere; the browser instructions follow it only with a browser.
    func testGlobalPromptGoesEverywhereAndBrowserInstructionsNeedABrowser() {
        let global = "Always run the tests."
        let browser = "Show pages with:\n{{browserCommand}}"
        XCTAssertEqual(Instructions.text(globalPrompt: global, browserPrompt: browser, browserCommand: nil),
                       global)
        XCTAssertEqual(Instructions.text(globalPrompt: global, browserPrompt: browser, browserCommand: browserCommand),
                       "Always run the tests.\n\nShow pages with:\n\(browserCommand)")
    }

    // Every use is filled in, wherever the user put it.
    func testEveryUseIsFilledIn() {
        XCTAssertEqual(Instructions.text(globalPrompt: "",
                                         browserPrompt: "Use {{browserCommand}}. Again: {{browserCommand}}",
                                         browserCommand: "cmd"),
                       "Use cmd. Again: cmd")
    }

    // {{browserCommand}} means nothing in the global prompt, which goes out even without a
    // browser, so it is left as written rather than half filled in.
    func testGlobalPromptIsSentAsWritten() {
        let global = "Line one\n    indented line\n\nSecond paragraph with {{browserCommand}}."
        XCTAssertEqual(Instructions.text(globalPrompt: global, browserPrompt: "", browserCommand: browserCommand),
                       global)
    }

    // A blank prompt is no prompt, rather than an empty block of context.
    func testBlankPromptsAreLeftOut() {
        XCTAssertEqual(Instructions.text(globalPrompt: " \n\t\n", browserPrompt: "B", browserCommand: "c"), "B")
        XCTAssertEqual(Instructions.text(globalPrompt: "G", browserPrompt: "\n  \n", browserCommand: "c"), "G")
        XCTAssertEqual(Instructions.text(globalPrompt: "", browserPrompt: "", browserCommand: "c"), "")
    }

    // A session iTerm2 doesn't know, or one outside a workgroup, has no browser but still gets
    // the global prompt.
    func testNoSessionGetsTheGlobalPrompt() {
        XCTAssertEqual(Instructions.text(for: nil,
                                         it2: "it2",
                                         globalPrompt: "General.",
                                         browserPrompt: "Browser: {{browserCommand}}"),
                       "General.")
    }

    // Claude Code reads these prompts, so they stay editable in Settings without the AI plugin or
    // generative AI. iTerm2's own AI prompts still need them.
    func testClaudeCodePromptsDoNotNeedGenerativeAI() {
        XCTAssertFalse(iTermAIPromptRequiresGenerativeAI(.claudeCodeAgents))
        XCTAssertFalse(iTermAIPromptRequiresGenerativeAI(.claudeCodeBrowser))
        XCTAssertTrue(iTermAIPromptRequiresGenerativeAI(.engageAI))
        XCTAssertTrue(iTermAIPromptRequiresGenerativeAI(.aiChat))
        XCTAssertTrue(iTermAIPromptRequiresGenerativeAI(.codeReviewSystem))
        XCTAssertTrue(iTermAIPromptRequiresGenerativeAI(.chatIcon))
    }
}
