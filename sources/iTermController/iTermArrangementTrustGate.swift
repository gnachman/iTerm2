import AppKit
import Foundation

@objc(iTermArrangementTrustGate)
final class iTermArrangementTrustGate: NSObject {
    @objc(shouldOpenUntrustedArrangementAtPath:)
    static func shouldOpenUntrustedArrangement(atPath path: String) -> Bool {
        // Files the user created locally (no quarantine xattr) are treated as
        // trusted. Only prompt when the file was received from an untrusted
        // source — a browser download, AirDrop, a sandboxed app dispatching
        // via LaunchServices, etc.
        guard isQuarantined(path: path) else {
            return true
        }
        let summary: RiskSummary
        if let windows = NSArray(contentsOfFile: path) as? [[String: Any]] {
            summary = RiskAnalyzer.analyze(windows: windows)
        } else {
            summary = RiskSummary()
        }

        let filename = (path as NSString).lastPathComponent
        let heading = String(localized: "ArrangementTrustGate.Heading",
                             defaultValue: "Open the arrangement “\(filename)”?",
                             comment: "Confirmation dialog heading before opening a saved window arrangement; the interpolated value is the arrangement's file name")
        let body = buildBody(summary: summary)

        let selection = iTermWarning.show(withTitle: body,
                                          actions: [iTermLocalizedCancel(),
                                                    String(localized: "ArrangementTrustGate.Open", defaultValue: "Open", comment: "Button that proceeds to open the window arrangement")],
                                          accessory: nil,
                                          identifier: nil,
                                          silenceable: .kiTermWarningTypePersistent,
                                          heading: heading,
                                          window: nil)
        if selection == .kiTermWarningSelection1 {
            clearQuarantine(at: path)
            return true
        }
        return false
    }

    private static func buildBody(summary: RiskSummary) -> String {
        var parts: [String] = []
        parts.append(String(localized: "ArrangementTrustGate.Explanation",
                            defaultValue: "Window arrangements embed session profiles, which can run commands, connect to remote hosts, and configure triggers or smart-selection actions that execute when the terminal sees matching output. Opening an arrangement from an untrusted source is equivalent to running a program they gave you.",
                            comment: "Explanation of the security risk of opening an untrusted window arrangement"))
        if !summary.findings.isEmpty {
            parts.append("")
            parts.append(String(localized: "ArrangementTrustGate.ContainsHeader", defaultValue: "This arrangement contains:", comment: "Header before the list of risky items an arrangement will do"))
            for finding in summary.findings {
                // Localization unneeded
                parts.append("  • " + finding)
            }
        }
        parts.append("")
        parts.append(String(localized: "ArrangementTrustGate.TrustAdvice", defaultValue: "Open it only if you trust where it came from.", comment: "Advice line at the end of the untrusted-arrangement warning"))
        return parts.joined(separator: "\n")
    }

    private static func isQuarantined(path: String) -> Bool {
        let url = NSURL(fileURLWithPath: path)
        var value: AnyObject?
        do {
            try url.getResourceValue(&value, forKey: .quarantinePropertiesKey)
        } catch {
            return false
        }
        return value != nil
    }

    private static func clearQuarantine(at path: String) {
        let url = NSURL(fileURLWithPath: path)
        do {
            try url.setResourceValue(nil, forKey: .quarantinePropertiesKey)
        } catch {
            RLog("Failed to clear quarantine on \(redacted: path, or: "[path]"): \(error)")
        }
    }
}

struct RiskSummary {
    var findings: [String] = []
}

enum RiskAnalyzer {
    static func analyze(windows: [[String: Any]]) -> RiskSummary {
        var sessionCount = 0
        var commandCount = 0
        var sshCount = 0
        var initialTextCount = 0
        var triggerCount = 0
        var smartRuleCount = 0

        for window in windows {
            guard let tabs = window[TERMINAL_ARRANGEMENT_TABS] as? [[String: Any]] else { continue }
            for tab in tabs {
                guard let root = tab[TAB_ARRANGEMENT_ROOT] as? [String: Any] else { continue }
                // Floating panes are sessions too. Without them an arrangement could hide commands,
                // initial text and triggers in a float and be reported as harmless.
                let floatingNodes = (tab[TAB_ARRANGEMENT_FLOATING_PANES] as? [[String: Any]] ?? []).compactMap {
                    $0[FLOATING_PANE_NODE] as? [String: Any]
                }
                for node in [root] + floatingNodes {
                    walk(node) { session in
                        sessionCount += 1
                        var hasProgramCommand = false
                        if let program = session[SESSION_ARRANGEMENT_PROGRAM] as? [String: Any],
                           let type = program[kProgramType] as? String,
                           type == kProgramTypeCommand,
                           let command = program[kProgramCommand] as? String,
                           !command.isEmpty {
                            hasProgramCommand = true
                        }
                        var bookmarkCustomCommandCount = 0
                        if let bookmark = session[SESSION_ARRANGEMENT_BOOKMARK] as? [String: Any] {
                            analyze(bookmark: bookmark,
                                    customCommandCount: &bookmarkCustomCommandCount,
                                    sshCount: &sshCount,
                                    initialTextCount: &initialTextCount,
                                    triggerCount: &triggerCount,
                                    smartRuleCount: &smartRuleCount)
                        }
                        // A session started with a command saves it both as its Program and in its
                        // profile's Custom Command, but it runs one command, so count it once.
                        if hasProgramCommand || bookmarkCustomCommandCount > 0 {
                            commandCount += 1
                        }
                    }
                }
            }
        }

        // Each finding is a complete localized plural sentence (noun and trailing clause folded into
        // the one/other variants), rather than a generic pluralizer plus a spliced-on clause.
        var findings: [String] = []
        if sessionCount > 0 {
            findings.append(String(localized: "TrustGate.EmbeddedSessionProfiles", defaultValue: "\(sessionCount) embedded session profiles", comment: "Arrangement risk finding; the count of embedded session profiles"))
        }
        if commandCount > 0 {
            findings.append(String(localized: "TrustGate.CustomCommands", defaultValue: "\(commandCount) custom commands that will run when the arrangement opens", comment: "Arrangement risk finding; the count of custom commands that run on open"))
        }
        if sshCount > 0 {
            findings.append(String(localized: "TrustGate.SSHConnections", defaultValue: "\(sshCount) SSH connections that will be opened automatically", comment: "Arrangement risk finding; the count of SSH connections opened automatically"))
        }
        if initialTextCount > 0 {
            findings.append(String(localized: "TrustGate.SessionsWithInitialText", defaultValue: "\(initialTextCount) sessions with text that will be typed into the terminal on startup", comment: "Arrangement risk finding; the count of sessions that type text on startup"))
        }
        if triggerCount > 0 {
            findings.append(String(localized: "TrustGate.Triggers", defaultValue: "\(triggerCount) triggers that run actions when matching output appears", comment: "Arrangement risk finding; the count of triggers that run actions on matching output"))
        }
        if smartRuleCount > 0 {
            findings.append(String(localized: "TrustGate.SmartSelectionRules", defaultValue: "\(smartRuleCount) smart-selection rules with custom actions", comment: "Arrangement risk finding; the count of smart-selection rules with custom actions"))
        }
        return RiskSummary(findings: findings)
    }

    private static func analyze(bookmark: [String: Any],
                                customCommandCount: inout Int,
                                sshCount: inout Int,
                                initialTextCount: inout Int,
                                triggerCount: inout Int,
                                smartRuleCount: inout Int) {
        if let custom = bookmark[KEY_CUSTOM_COMMAND] as? String {
            switch custom {
            case kProfilePreferenceCommandTypeCustomValue:
                customCommandCount += 1
            case kProfilePreferenceCommandTypeSSHValue:
                sshCount += 1
            default:
                break
            }
        }
        if let initialText = bookmark[KEY_INITIAL_TEXT] as? String, !initialText.isEmpty {
            initialTextCount += 1
        }
        if let triggers = bookmark[KEY_TRIGGERS] as? [Any] {
            triggerCount += triggers.count
        }
        if let rules = bookmark[KEY_SMART_SELECTION_RULES] as? [[String: Any]] {
            for rule in rules {
                if let actions = rule[kActionsKey] as? [Any], !actions.isEmpty {
                    smartRuleCount += 1
                }
            }
        }
    }

    private static func walk(_ node: [String: Any], sessionHandler: ([String: Any]) -> Void) {
        guard let viewType = node[TAB_ARRANGEMENT_VIEW_TYPE] as? String else { return }
        switch viewType {
        case VIEW_TYPE_SESSIONVIEW:
            if let session = node[TAB_ARRANGEMENT_SESSION] as? [String: Any] {
                sessionHandler(session)
            }
        case VIEW_TYPE_SPLITTER:
            if let subviews = node[SUBVIEWS] as? [[String: Any]] {
                for subview in subviews {
                    walk(subview, sessionHandler: sessionHandler)
                }
            }
        default:
            break
        }
    }

}
