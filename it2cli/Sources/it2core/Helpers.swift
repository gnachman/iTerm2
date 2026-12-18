import ArgumentParser
import Foundation
#if canImport(ProtobufRuntime)
import ProtobufRuntime  // standalone SwiftPM build; in-app the types come via the bridging header
#endif

// MARK: - Subcommand Ordering

/// Sort a list of subcommands alphabetically by their command name, so help output lists them
/// in a predictable order regardless of source declaration order. Use this when building a
/// `CommandConfiguration.subcommands` array so nobody has to hand-maintain alphabetical order.
func sortedSubcommands(_ commands: [ParsableCommand.Type]) -> [ParsableCommand.Type] {
    commands.sorted {
        ($0.configuration.commandName ?? "") < ($1.configuration.commandName ?? "")
    }
}

// MARK: - Split Tree Walking

/// Walk an ITMSplitTreeNode and call the visitor for each session found.
func walkSplitTree(_ node: ITMSplitTreeNode?, visitor: (ITMSessionSummary) -> Void) {
    guard let node = node else { return }
    guard let links = node.linksArray as? [ITMSplitTreeNode_SplitTreeLink] else { return }
    for link in links {
        if link.childOneOfCase == .session, let s = link.session {
            visitor(s)
        }
        if link.childOneOfCase == .node {
            walkSplitTree(link.node, visitor: visitor)
        }
    }
}

/// Walk every session in a tab: its split tree, then its floating panes back to front.
func walkSessions(in tab: ITMListSessionsResponse_Tab, visitor: (ITMSessionSummary) -> Void) {
    walkSplitTree(tab.root, visitor: visitor)
    for case let floatingPane as ITMFloatingPane in tab.floatingPanesArray ?? [] {
        if let s = floatingPane.session {
            visitor(s)
        }
    }
}

/// Collect the UUIDs of every session in a tab, including floating panes.
func collectSessionIds(in tab: ITMListSessionsResponse_Tab) -> [String] {
    var ids: [String] = []
    walkSessions(in: tab) { s in
        if let id = s.uniqueIdentifier { ids.append(id) }
    }
    return ids
}

/// Collect all session UUIDs from a split tree.
func collectSessionIds(from node: ITMSplitTreeNode?) -> [String] {
    var ids: [String] = []
    walkSplitTree(node) { s in
        if let id = s.uniqueIdentifier { ids.append(id) }
    }
    return ids
}

// MARK: - Hex Color Parsing

/// Parse a hex color string (e.g., "#FF0000") into 0.0-1.0 RGB components.
func parseHexColor(_ hex: String) throws -> (r: Double, g: Double, b: Double) {
    var str = hex
    if str.hasPrefix("#") { str = String(str.dropFirst()) }
    guard str.count == 6 else {
        throw IT2Error.invalidArgument("Invalid color format: \(hex). Use 6-digit hex like #FF0000.")
    }
    let scanner = Scanner(string: str)
    var rgb: UInt64 = 0
    guard scanner.scanHexInt64(&rgb) else {
        throw IT2Error.invalidArgument("Invalid hex color: \(hex)")
    }
    let r = Double((rgb >> 16) & 0xFF) / 255.0
    let g = Double((rgb >> 8) & 0xFF) / 255.0
    let b = Double(rgb & 0xFF) / 255.0
    return (r, g, b)
}

/// Convert a hex color string to iTerm2's JSON color format.
func colorToJSON(_ hex: String) throws -> String {
    let (r, g, b) = try parseHexColor(hex)
    return "{\"Red Component\": \(r), \"Green Component\": \(g), \"Blue Component\": \(b), \"Color Space\": \"sRGB\"}"
}

// MARK: - JSON String Helpers

/// The text of a JSON-encoded value, as the API returns profile properties,
/// variable values and function results. A JSON string is decoded, so escapes
/// like `\/` and `\"` don't leak into the output. JSON null (or a missing
/// value) gives the empty string, and any other value comes back as written.
func jsonStringValue(_ s: String?) -> String {
    guard let s = s else { return "" }
    if let decoded = decodeJSONString(s) {
        return decoded
    }
    if s == "null" {
        return ""
    }
    return s
}

/// Wrap a string as a JSON string value.
/// Uses JSONEncoder (doesn't escape `/`) rather than JSONSerialization (which does).
func jsonString(_ s: String) -> String {
    if let data = try? JSONEncoder().encode(s),
       let result = String(data: data, encoding: .utf8) {
        return result
    }
    // Fallback for edge cases where JSONEncoder fails:
    let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
                   .replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(escaped)\""
}

/// Escape literal text so that an iTerm2 interpolated string evaluates to exactly
/// that text. In the literal part of an interpolated string a backslash starts an
/// escape (`\(` begins an expression, `\n` is a newline, `\\` is a backslash), so
/// doubling every backslash is enough.
func interpolatedStringEscaping(_ text: String) -> String {
    return text.replacingOccurrences(of: "\\", with: "\\\\")
}

/// Quote the body of an interpolated string (such as `\(session.path) "x"`) as a
/// string literal for an iTerm2 expression. A bare `"` or a trailing `\` in the
/// literal text is escaped so it can't end the literal early. `\(...)` is copied
/// unchanged, since quotes in there belong to the embedded expression. The scan
/// mirrors iTerm2's iTermSwiftyStringParser.
func swiftyStringLiteral(_ body: String) -> String {
    enum State {
        case literal
        case expression
        case expressionString
        case expressionStringEscape
    }
    var state = State.literal
    var parens = 0
    var parensStack: [Int] = []
    var result = "\""
    let chars = Array(body)
    var i = 0
    while i < chars.count {
        let c = chars[i]
        i += 1
        switch state {
        case .literal:
            if c == "\\" {
                guard i < chars.count else {
                    result += "\\\\"
                    continue
                }
                let next = chars[i]
                i += 1
                result.append(c)
                result.append(next)
                if next == "(" {
                    parens = 1
                    state = .expression
                }
            } else if c == "\"" {
                result += "\\\""
            } else {
                result.append(c)
            }
        case .expression:
            result.append(c)
            if c == "(" {
                parens += 1
            } else if c == ")" {
                parens -= 1
                if parens == 0 {
                    if let outer = parensStack.popLast() {
                        parens = outer
                        state = .expressionString
                    } else {
                        state = .literal
                    }
                }
            } else if c == "\"" {
                state = .expressionString
            }
        case .expressionString:
            result.append(c)
            if c == "\\" {
                state = .expressionStringEscape
            } else if c == "\"" {
                state = .expression
            }
        case .expressionStringEscape:
            result.append(c)
            if c == "(" {
                parensStack.append(parens)
                parens = 1
                state = .expression
            } else {
                state = .expressionString
            }
        }
    }
    return result + "\""
}

/// Decode a JSON value that should be a string, as the API returns variable values
/// and function results. Nil when it isn't a string (including JSON null).
func decodeJSONString(_ json: String) -> String? {
    guard let data = json.data(using: .utf8) else {
        return nil
    }
    return (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) as? String
}

// MARK: - Focus State

/// Parsed focus state from a FocusResponse.
struct FocusState {
    var keyWindowId: String?
    var selectedTabIds: [String] = []
    var sessionIds: [String] = []
}

/// Send a FocusRequest and parse the response into structured state.
func fetchFocusState(client: APIClient) throws -> FocusState {
    let focusReq = ITMClientOriginatedMessage()
    focusReq.id_p = client.nextId()
    focusReq.focusRequest = ITMFocusRequest()

    let focusResp = try client.send(focusReq)
    guard focusResp.submessageOneOfCase == .focusResponse,
          let focus = focusResp.focusResponse,
          let notifications = focus.notificationsArray as? [ITMFocusChangedNotification] else {
        throw IT2Error.apiError("Could not get focus state")
    }

    var state = FocusState()
    for notification in notifications {
        switch notification.eventOneOfCase {
        case .window:
            if let w = notification.window,
               w.windowStatus == .terminalWindowBecameKey {
                state.keyWindowId = w.windowId
            }
        case .selectedTab:
            state.selectedTabIds.append(notification.selectedTab ?? "")
        case .session:
            state.sessionIds.append(notification.session ?? "")
        default:
            break
        }
    }
    return state
}

// MARK: - List Sessions

/// Fetch all windows from ListSessionsRequest.
func fetchWindows(client: APIClient) throws -> [ITMListSessionsResponse_Window] {
    let request = ITMClientOriginatedMessage()
    request.id_p = client.nextId()
    request.listSessionsRequest = ITMListSessionsRequest()

    let response = try client.send(request)
    guard response.submessageOneOfCase == .listSessionsResponse,
          let listResp = response.listSessionsResponse,
          let windows = listResp.windowsArray as? [ITMListSessionsResponse_Window] else {
        throw IT2Error.apiError("Could not list sessions")
    }
    return windows
}
