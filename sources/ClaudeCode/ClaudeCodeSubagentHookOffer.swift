//
//  ClaudeCodeSubagentHookOffer.swift
//  iTerm2
//
//  Offers to update an install of the Claude Code hook that predates
//  SubagentStart, when the user writes a global agent prompt that would
//  otherwise not reach subagents.
//

import AppKit

/// The global agent and subagent prompt reaches a subagent through the hook's
/// SubagentStart entry, which is optional (see
/// ClaudeCodeOnboarding.optionalHookEventNames) so that installs from before
/// it was added are not reported broken. The installer and the browser setup
/// add it. This covers someone who uses neither: when they finish editing a
/// non-empty global prompt and the hook on this Mac lacks an optional event,
/// it offers to update the hook. A host reached through SSH Integration gets
/// it from the installer.
@objc(iTermClaudeCodeSubagentHookOffer)
final class ClaudeCodeSubagentHookOffer: NSObject {
    // Local only: the user's choice in the warning is remembered with this.
    private static let warningIdentifier = "NoSyncSuppressClaudeCodeSubagentHookOffer"
    private static var offeredThisLaunch = false

    /// Whether to offer. `requiredHealthy` and `everyEventHealthy` are the
    /// health check without and with the optional events: a broken install is
    /// the health monitor's business, and a complete one needs nothing.
    static func shouldOffer(globalPrompt: String,
                            hookInstalled: Bool,
                            requiredHealthy: Bool,
                            everyEventHealthy: Bool,
                            offeredThisLaunch: Bool) -> Bool {
        return !offeredThisLaunch &&
            !globalPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            hookInstalled &&
            requiredHealthy &&
            !everyEventHealthy
    }

    /// Called when editing a prompt in Settings ends. Reads the saved global
    /// prompt, so it doesn't matter which prompt is selected by then.
    @objc static func promptEditingDidEnd(window: NSWindow?) {
        let globalPrompt = ClaudeCodeAgentInstructions.globalPrompt
        guard shouldOffer(globalPrompt: globalPrompt,
                          hookInstalled: ClaudeCodeOnboarding.hooksAlreadyInstalled(),
                          requiredHealthy: true,
                          everyEventHealthy: false,
                          offeredThisLaunch: offeredThisLaunch) else {
            return
        }
        guard !iTermWarning.identifierIsSilenced(warningIdentifier) || iTermWarning.showRememberedAlerts else {
            return
        }
        let configDirectory = ClaudeCodeOnboarding.claudeConfigDirectory
        let settingsURL = configDirectory.appendingPathComponent("settings.json")
        DispatchQueue.global(qos: .utility).async {
            let requiredHealthy = ClaudeCodeOnboarding.hooksHealthyOnDisk(settingsURL: settingsURL)
            let everyEventHealthy = requiredHealthy &&
                ClaudeCodeOnboarding.hooksHealthyOnDisk(settingsURL: settingsURL, includingOptional: true)
            DispatchQueue.main.async {
                guard shouldOffer(globalPrompt: ClaudeCodeAgentInstructions.globalPrompt,
                                  hookInstalled: true,
                                  requiredHealthy: requiredHealthy,
                                  everyEventHealthy: everyEventHealthy,
                                  offeredThisLaunch: offeredThisLaunch) else {
                    return
                }
                offeredThisLaunch = true
                offer(configDirectory: configDirectory, window: window)
            }
        }
    }

    private static func offer(configDirectory: URL, window: NSWindow?) {
        RLog("Offering to add SubagentStart to the Claude Code hook in \(configDirectory.path)")
        let warning = iTermWarning()
        warning.heading = String(localized: "ClaudeCodeSubagentHookOffer.Heading",
                                 defaultValue: "Update the Claude Code Hook?",
                                 comment: "Heading of the offer to update iTerm2’s Claude Code hook so subagents get the global agent prompt")
        warning.title = String(localized: "ClaudeCodeSubagentHookOffer.Title",
                               defaultValue: "Your global prompt reaches Claude Code’s main conversation, but not its subagents, such as the one /code-review runs in, until iTerm2’s Claude Code hook is updated. Update it now?",
                               comment: "Body of the offer to update iTerm2’s Claude Code hook so subagents get the global agent prompt. /code-review is a Claude Code command and should not be translated.")
        let update = String(localized: "ClaudeCodeSubagentHookOffer.Update",
                            defaultValue: "Update",
                            comment: "Button that updates iTerm2’s Claude Code hook")
        warning.actionLabels = [update,
                                String(localized: "ClaudeCodeSubagentHookOffer.NotNow",
                                       defaultValue: "Not Now",
                                       comment: "Button that dismisses the offer to update iTerm2’s Claude Code hook")]
        warning.warningType = .kiTermWarningTypePermanentlySilenceable
        warning.identifier = warningIdentifier
        // Remembering Update would update without asking, which is not what
        // remembering a choice to be asked means.
        warning.doNotRememberLabels = [update]
        warning.window = window
        warning.runModalAsync { selection, _ in
            guard selection == .kiTermWarningSelection0 else {
                return
            }
            // installHookFiles explains its own failures.
            ClaudeCodeOnboarding.installHookFiles(configDirectory: configDirectory) { success in
                RLog("Updating the Claude Code hook for subagents: \(success ? "done" : "failed")")
            }
        }
    }
}
