import Foundation

// Turning a hook payload into the detail text the Session Status tool shows, and reading the
// background-task list out of one.
enum AgentHookDetail {
    /// Number of still-running background subagents/tasks reported in a hook
    /// payload, or nil when the field is absent (older Claude Code versions,
    /// and all Notification payloads).
    ///
    /// Verified against Claude Code 2.1.201: the field is an array of objects
    /// like {"id", "type" (shell/subagent), "status" ("running"), "description",
    /// "command"/"agent_type"}. Completed tasks are pruned from the array, but
    /// filter by status anyway in case a finished entry ever lingers; count
    /// unknown statuses as active because a wrongly-active count only delays a
    /// watcher (the orchestrator escalates to screen observation), while a
    /// wrongly-zero count fires it falsely. The dictionary/number shapes are
    /// defensive, in case the representation changes.
    ///
    /// excludingID drops the entry whose id matches: a SubagentStop payload
    /// still lists the agent that just stopped as "running".
    ///
    /// Websocket monitors are not counted (see isWebsocketMonitor) on Claude Code's
    /// `background_tasks` key. Grok sends `backgroundTasks` with no snake_case alias; its
    /// `monitor` entries are persistent/long-lived watches that Grok itself treats as idle once
    /// the turn ends (`05-configuration.md`), so counting them would pin a session with a
    /// persistent monitor at `background` forever. When both keys are present the snake_case one
    /// wins.
    static func backgroundTaskCount(_ json: [String: Any], excludingID: String? = nil) -> Int? {
        let value: Any
        let isGrokKey: Bool
        if let snake = json["background_tasks"] {
            value = snake
            isGrokKey = false
        } else if let camel = json["backgroundTasks"] {
            value = camel
            isGrokKey = true
        } else {
            return nil
        }
        let finishedStatuses: Set<String> = [
            "completed", "failed", "cancelled", "canceled", "killed", "stopped", "done",
        ]
        switch value {
        case let array as [Any]:
            return array.filter { element in
                guard let dict = element as? [String: Any] else { return true }
                if let excludingID, let id = dict["id"] as? String, id == excludingID {
                    return false
                }
                if isGrokKey {
                    if (dict["type"] as? String)?.lowercased() == "monitor" {
                        return false
                    }
                } else if isWebsocketMonitor(dict) {
                    return false
                }
                if let taskStatus = (dict["status"] as? String)?.lowercased(),
                   finishedStatuses.contains(taskStatus) {
                    return false
                }
                return true
            }.count
        case let dict as [String: Any]:
            return dict.count
        case let number as NSNumber:
            return number.intValue
        default:
            return nil
        }
    }

    /// Whether a background_tasks entry is a websocket monitor: a connection that waits for a
    /// server to push events. Claude Code opens these by itself for an artifact the session
    /// published, attached or was asked to watch (one for comments and one for presence), and
    /// they stay "running" for the life of the session, never sending a completion that would
    /// take them off the list. Counting them would pin the tab at background for good. The only
    /// other source is the Monitor tool's websocket option, which is likewise the session
    /// waiting for outside events rather than doing work. An event on either starts an ordinary
    /// turn, whose Stop reports the session again.
    ///
    /// Verified against Claude Code 2.1.337. It marks its own watches "ambient" internally but
    /// leaves that flag out of hook payloads, so these are recognized by two marks that do not
    /// depend on wording, and both must hold:
    ///   • Shape: type "monitor" with no command (a Bash monitor has one) and no server or tool
    ///     (an MCP monitor has both).
    ///   • ID: Claude Code builds a task ID from a one-letter prefix for its kind and eight
    ///     characters from 0-9a-z, and the prefix for a websocket monitor is "s".
    /// If a later Claude Code changes either, the entry is counted again, as it was before.
    private static func isWebsocketMonitor(_ entry: [String: Any]) -> Bool {
        guard entry["type"] as? String == "monitor",
              entry["command"] == nil, entry["server"] == nil, entry["tool"] == nil,
              let id = entry["id"] as? String else {
            return false
        }
        return isTaskID(id, prefix: UInt8(ascii: "s"))
    }

    /// Whether id has the form Claude Code gives a task of the kind whose letter is prefix.
    private static func isTaskID(_ id: String, prefix: UInt8) -> Bool {
        let bytes = Array(id.utf8)
        return bytes.count == 9 && bytes[0] == prefix &&
            bytes.dropFirst().allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) ||
                (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }
    }

    /// Detail line shown while the prompt is idle but background work continues.
    static func backgroundDetail(count: Int) -> String {
        return count == 1
            ? "1 background task running"
            : "\(count) background tasks running"
    }

    /// The turn's final message, condensed for the detail line, or "" when the
    /// payload has none: the detail is cleared rather than left stale.
    static func lastMessageDetail(_ json: [String: Any]) -> String {
        let raw = (json["last_assistant_message"] as? String) ?? (json["lastAssistantMessage"] as? String)
        return raw.map { condense($0) } ?? ""
    }

    /// Collapse all whitespace runs to single spaces and truncate to ~180 chars so
    /// the toolbelt has room to wrap to three lines.
    static func condense(_ s: String, limit: Int = 180) -> String {
        let collapsed = s.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if collapsed.count <= limit {
            return collapsed
        }
        let end = collapsed.index(collapsed.startIndex, offsetBy: limit - 1)
        return String(collapsed[..<end]) + "\u{2026}"
    }

    /// Whether a hook event is a finished tool call that may have changed files in the working
    /// tree. A workgroup showing the session's git state refreshes on it instead of polling for
    /// the change while the agent works.
    ///
    /// Claude Code's file tools and shells count, and so do MCP tools, which may do anything.
    /// Codex calls its file edit apply_patch and its shell Bash. Grok's are search_replace,
    /// write, Delete (and delete) and run_terminal_command. Anything else, such as Read,
    /// Grep, TodoWrite or Task (whose sub-agent's own tool calls run these hooks too), is left
    /// out: a refresh walks the whole tree, and those tools are frequent. A change one of them
    /// makes anyway is picked up by the workgroup's slower poll.
    static func toolMayHaveChangedFiles(eventName: String, json: [String: Any]) -> Bool {
        guard eventName == "PostToolUse",
              let toolName = (json["tool_name"] as? String) ?? (json["toolName"] as? String) else {
            return false
        }
        switch toolName {
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Bash", "apply_patch",
             "search_replace", "write", "Delete", "delete", "run_terminal_command",
             "use_tool", "call_mcp_tool":
            return true
        default:
            return toolName.hasPrefix("mcp__") || toolName.contains("__")
        }
    }

    /// "Allow <tool>: <key field>?" for a PermissionRequest payload.
    static func permissionDetail(_ json: [String: Any]) -> String? {
        guard let toolName = json["tool_name"] as? String else {
            return nil
        }
        let toolInput = (json["tool_input"] as? [String: Any]) ?? [:]
        // AskUserQuestion is not a permission to grant: it is a question posed to the
        // user. Show the question itself rather than the "Allow …?" framing.
        if toolName == "AskUserQuestion" {
            let questions = (toolInput["questions"] as? [[String: Any]]) ?? []
            let texts = questions.compactMap { $0["question"] as? String }
            if !texts.isEmpty {
                return condense(texts.joined(separator: " "))
            }
        }
        // ExitPlanMode asks the user to approve a plan, not to grant a permission, so
        // the "Allow …?" framing is wrong here too. The plan body is too long to show.
        if toolName == "ExitPlanMode" {
            return "Review proposed plan?"
        }
        return "Allow " + toolCallSummary(toolName: toolName, toolInput: toolInput) + "?"
    }

    /// One-line summary of a tool invocation, showing the most identifying field.
    static func toolCallSummary(toolName: String, toolInput: [String: Any]) -> String {
        switch toolName {
        case "Bash":
            let command = (toolInput["command"] as? String) ?? ""
            return condense("Bash: " + command)
        case "Read", "Edit", "Write", "MultiEdit":
            let path = (toolInput["file_path"] as? String) ?? ""
            return "\(toolName): \(shortPath(path))"
        case "NotebookEdit":
            let path = (toolInput["notebook_path"] as? String) ?? ""
            return "NotebookEdit: \(shortPath(path))"
        case "Grep":
            let pattern = (toolInput["pattern"] as? String) ?? ""
            var s = "Grep \u{201C}\(pattern)\u{201D}"
            if let glob = toolInput["glob"] as? String, !glob.isEmpty {
                s += " in \(glob)"
            } else if let path = toolInput["path"] as? String, !path.isEmpty {
                s += " in \(shortPath(path))"
            }
            return s
        case "Glob":
            let pattern = (toolInput["pattern"] as? String) ?? ""
            return "Glob: \(pattern)"
        case "Agent", "Task":
            let desc = (toolInput["description"] as? String) ?? ""
            return "\(toolName): \(desc)"
        case "apply_patch":
            // Codex CLI's file edit. tool_input is the whole patch; show the files.
            let patch = (toolInput["patch"] as? String) ?? (toolInput["input"] as? String) ?? ""
            let files = applyPatchFiles(patch)
            if files.isEmpty {
                return "Edit"
            }
            return condense("Edit: " + files.map { shortPath($0) }.joined(separator: ", "))
        case "update_plan":
            return "Update plan"
        case "WebFetch":
            let url = (toolInput["url"] as? String) ?? ""
            return "WebFetch: \(shortURL(url))"
        case "WebSearch":
            let query = (toolInput["query"] as? String) ?? ""
            return "WebSearch: \(query)"
        default:
            // mcp__<server>__<tool> → <server>/<tool>
            if toolName.hasPrefix("mcp__") {
                let parts = toolName
                    .dropFirst("mcp__".count)
                    .components(separatedBy: "__")
                    .filter { !$0.isEmpty }
                if parts.count >= 2 {
                    return "\(parts[0])/\(parts.last!)"
                }
            }
            // Unknown tool: humanize its identifier so a raw internal keyword
            // (AskUserQuestion, TodoWrite, ExitPlanMode, …) never leaks into the UI.
            return humanize(toolName)
        }
    }

    /// Files named in the "*** Update/Add/Delete File:" headers of an apply_patch.
    static func applyPatchFiles(_ patch: String) -> [String] {
        var files: [String] = []
        for line in patch.split(separator: "\n", omittingEmptySubsequences: true) {
            for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] {
                if line.hasPrefix(prefix) {
                    let path = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    if !path.isEmpty, !files.contains(path) {
                        files.append(path)
                    }
                }
            }
        }
        return files
    }

    /// Split a PascalCase/camelCase tool identifier into spaced words so unhandled
    /// tools read naturally instead of leaking their raw keyword. Keeps acronym runs
    /// together: "AskUserQuestion" -> "Ask User Question", "URLFetch" -> "URL Fetch".
    static func humanize(_ identifier: String) -> String {
        // Codex names its tools in snake_case, which the pass below cannot see:
        // split there first so "read_file" reads as "Read File".
        if identifier.contains("_") {
            let words = identifier.split(separator: "_").map { part -> String in
                let word = humanize(String(part))
                return word.prefix(1).uppercased() + word.dropFirst()
            }
            return words.isEmpty ? identifier : words.joined(separator: " ")
        }
        let chars = Array(identifier)
        var words: [String] = []
        var current = ""
        for (i, c) in chars.enumerated() {
            if c.isUppercase, !current.isEmpty {
                let prev = chars[i - 1]
                let nextIsLower = i + 1 < chars.count && chars[i + 1].isLowercase
                // Boundary after a lowercase/digit (askU…) or when an acronym run
                // gives way to a new word (URLFetch -> URL | Fetch).
                if prev.isLowercase || prev.isNumber || (prev.isUppercase && nextIsLower) {
                    words.append(current)
                    current = ""
                }
            }
            current.append(c)
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words.isEmpty ? identifier : words.joined(separator: " ")
    }

    /// Shorten a long absolute path to `…/parent/file`. Leaves short paths alone.
    static func shortPath(_ p: String, limit: Int = 60) -> String {
        if p.count <= limit {
            return p
        }
        let url = URL(fileURLWithPath: p)
        let file = url.lastPathComponent
        let parent = url.deletingLastPathComponent().lastPathComponent
        if parent.isEmpty {
            return "\u{2026}/\(file)"
        }
        return "\u{2026}/\(parent)/\(file)"
    }

    /// Shorten a URL to `host/<first-path-component>`.
    static func shortURL(_ raw: String) -> String {
        guard let url = URL(string: raw), let host = url.host else {
            return raw
        }
        let first = url.pathComponents.dropFirst().first ?? ""
        return first.isEmpty ? host : "\(host)/\(first)"
    }
}
