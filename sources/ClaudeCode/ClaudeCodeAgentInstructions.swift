//
//  ClaudeCodeAgentInstructions.swift
//  iTerm2
//
//  What the Claude Code integration adds to every prompt the user submits
//  and to every sub-agent, and the built-in function the agent hook fetches
//  it with.
//

import Foundation

/// What the Claude Code integration tells every agent and subagent: the
/// global prompt from Settings > General > AI > Prompts, followed by the
/// browser instructions when Claude runs in a workgroup with a browser it can
/// drive.
///
/// It reaches the agent through the hook (`it2 handle-agent-hook`) as added
/// context, so it still applies while a skill or slash command has taken over
/// the turn, which text in CLAUDE.md does not reliably do, and in a forked
/// skill's sub-agent, which never sees the main conversation's context.
enum ClaudeCodeAgentInstructions {
    /// Replaced, in the browser instructions, with the command that shows a
    /// page in the workgroup's browser. Settings warns when it's missing.
    static let browserCommandPlaceholder = iTermAIPromptClaudeCodeBrowserCommandPlaceholder

    /// The global prompt as written in Settings, empty by default.
    static var globalPrompt: String {
        return iTermPreferences.string(forKey: kPreferenceKeyAIPromptClaudeCodeAgents) ?? iTermDefaultAIPromptClaudeCodeAgents
    }

    /// The browser instructions as written in Settings.
    static var browserPrompt: String {
        return iTermPreferences.string(forKey: kPreferenceKeyAIPromptClaudeCodeBrowser) ?? iTermDefaultAIPromptClaudeCodeBrowser
    }

    /// The global prompt, then the browser prompt with its command filled in
    /// if there is a browser (`browserCommand` is non-nil). The empty string
    /// means there is nothing to tell the agent.
    static func text(globalPrompt: String, browserPrompt: String, browserCommand: String?) -> String {
        let browserPart = browserCommand.map {
            browserPrompt.replacingOccurrences(of: browserCommandPlaceholder, with: $0)
        }
        // Newlines only, so a prompt that starts indented keeps its indentation.
        return [globalPrompt, browserPart]
            .compactMap { $0?.trimmingCharacters(in: .newlines) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    /// What the agent in `session` should be told. `it2` is how that agent
    /// runs it2 where it is. Without `browser`, the browser instructions are
    /// left out even in a workgroup with a browser.
    static func text(for session: PTYSession?,
                     it2: String,
                     browser: Bool = true,
                     globalPrompt: String = globalPrompt,
                     browserPrompt: String = browserPrompt) -> String {
        let browserCommand = !browser ? nil : session?.workgroupInstance.flatMap {
            WorkgroupBrowserNavigation.agentBrowserCommand(for: $0.workgroup, it2: it2)
        }
        return text(globalPrompt: globalPrompt, browserPrompt: browserPrompt, browserCommand: browserCommand)
    }
}

/// `iterm2.agent_instructions(session_id:, remote:, browser:)` returns what an agent
/// running in `session_id` should be told: the Claude Code integration's
/// global prompt, and its browser instructions if the session is in a
/// workgroup with a browser (see ClaudeCodeAgentInstructions). It returns an empty string when there is
/// nothing to say.
///
/// `it2 handle-agent-hook` calls it (through `it2 session agent-instructions`)
/// on every prompt and at the start of every sub-agent, and hands the result
/// to the agent as added context. The text is built here rather than in it2
/// so that rewording it never depends on which it2 a host has.
///
/// `remote` is true when the agent runs on a host reached through SSH
/// Integration, where it runs it2 through the wrapper SSH Integration keeps
/// there rather than through this Mac's.
///
/// `browser`, true when omitted, is false for a one-off run such as
/// `claude -p`. It often runs inside an interactive agent's session, and must
/// not move that session's browser away from the page the interactive agent
/// is showing. It still gets the global prompt.
@objc(iTermAgentInstructionsBuiltInFunction)
class AgentInstructionsBuiltInFunction: NSObject {
}

extension AgentInstructionsBuiltInFunction: iTermBuiltInFunctionProtocol {
    private static let errorDomain = "com.iterm2.agent-instructions"
    private static let sessionIDArg = "session_id"
    private static let remoteArg = "remote"
    private static let browserArg = "browser"

    static func register() {
        let builtInFunction = iTermBuiltInFunction(
            name: "agent_instructions",
            arguments: [sessionIDArg: NSString.self,
                        remoteArg: NSNumber.self,
                        browserArg: NSNumber.self],
            optionalArguments: Set([browserArg]),
            defaultValues: [:],
            context: .app,
            sideEffectsPlaceholder: nil) { parameters, completion in
                guard let sessionID = parameters[sessionIDArg] as? String,
                      let remote = parameters[remoteArg] as? NSNumber else {
                    completion(nil, NSError(domain: errorDomain,
                                            code: 1,
                                            userInfo: [NSLocalizedDescriptionKey: String(localized: "AgentInstructions.MissingArgument",
                                                                                         defaultValue: "Missing required argument",
                                                                                         comment: "Error when a required argument to agent_instructions is absent")]))
                    return
                }
                // A session this iTerm2 doesn't know still gets the global
                // prompt.
                let session = iTermController.sharedInstance()?.anySession(withGUID: sessionID)
                let it2 = remote.boolValue ? ClaudeCodeBrowserNavigation.remoteIt2 : ClaudeCodeBrowserNavigation.it2
                let browser = (parameters[browserArg] as? NSNumber)?.boolValue ?? true
                let text = ClaudeCodeAgentInstructions.text(for: session, it2: it2, browser: browser)
                DLog("agent_instructions for \(sessionID) remote=\(remote.boolValue) browser=\(browser) found=\(session != nil): \(text.count) characters")
                completion(text, nil)
            }
        iTermBuiltInFunctions.sharedInstance().register(builtInFunction, namespace: "iterm2")
    }
}
