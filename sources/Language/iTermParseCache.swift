//
//  iTermParseCache.swift
//  iTerm2SharedARC
//
//  Reuses the parse of a function-call invocation while the variables the parser
//  read still have the values they had.
//
//  The parser does not produce a pure syntax tree: -indirectValueWithPath:index:
//  looks variables up in the scope and stores their values in the tree. So a parse
//  can only be reused while every variable it read still has the same value. Each
//  entry records the names the parser read, through a recording scope, together
//  with their values; a lookup reads those names again and compares.
//
//  Reading the names through the caller's scope also records them when that scope
//  is itself a recording scope, so a cache hit leaves the same dependencies behind
//  as a parse would (the session title controller relies on this).
//
//  Title evaluation is the main client: every session reevaluates its title when
//  an observed variable changes, and the invocation and its inputs rarely change.
//
//  Main thread only.
//

import Foundation

@objc(iTermParseCache)
final class iTermParseCache: NSObject {
    private struct Entry {
        let names: [String]
        let values: [NSObject]
        let call: iTermScriptFunctionCall
    }

    @objc(sharedInstance) static let shared = iTermParseCache()

    // Entries per invocation. A title invocation gets one entry per session,
    // since each session has its own session.id.
    private let maxEntriesPerInvocation: Int
    private var entries = [String: [Entry]]()

    init(maxEntriesPerInvocation: Int = 256) {
        self.maxEntriesPerInvocation = maxEntriesPerInvocation
    }

    /// Returns a function-call expression for `invocation` in `scope`, parsing only
    /// when no cached parse matches the scope's current values. Returns nil when the
    /// invocation is not cacheable; the caller then parses as before.
    @objc(parsedFunctionCallForInvocation:scope:)
    func parsedFunctionCall(invocation: String,
                            scope: iTermVariableScope?) -> iTermParsedExpression? {
        guard let scope, Thread.isMainThread, Self.canCache(invocation: invocation, scope: scope) else {
            return nil
        }
        if let call = cachedCall(invocation: invocation, scope: scope), let copy = call.copyForReuse() {
            return iTermParsedExpression(functionCall: copy)
        }
        let recorder = scope.recordingCopy()
        guard let expression = iTermExpressionParser.callParser().parse(invocation, scope: recorder) else {
            return nil
        }
        let names = (recorder.recordedReferences ?? []).map { $0.path }
        // Read through the caller's scope so a recording caller records the names,
        // as it would have had it parsed with its own scope.
        let values = names.map { Self.value(of: $0, in: scope) }
        // Only a single call whose arguments hold no nested calls can be reused.
        guard expression.expressionType == .functionCall,
              let call = expression.functionCall as iTermScriptFunctionCall?,
              let firstUse = call.copyForReuse() else {
            return expression
        }
        var list = entries[invocation, default: []]
        list.insert(Entry(names: names, values: values, call: call), at: 0)
        if list.count > maxEntriesPerInvocation {
            list.removeLast(list.count - maxEntriesPerInvocation)
        }
        entries[invocation] = list
        return iTermParsedExpression(functionCall: firstUse)
    }

    @objc func removeAll() {
        entries.removeAll()
    }

    // Placeholder scopes produce placeholders instead of values, and `&path`
    // arguments check writability at parse time, which the entry doesn't capture.
    private static func canCache(invocation: String, scope: iTermVariableScope) -> Bool {
        return !scope.usePlaceholders && !invocation.contains("&")
    }

    private static func value(of name: String, in scope: iTermVariableScope) -> NSObject {
        return (scope.value(forVariableName: name) as? NSObject) ?? NSNull()
    }

    private func cachedCall(invocation: String, scope: iTermVariableScope) -> iTermScriptFunctionCall? {
        guard let list = entries[invocation] else {
            return nil
        }
        // Entries for one invocation usually read the same names (a title reads
        // session.id in every session), so look each name up once, not per entry.
        var current = [String: NSObject]()
        for entry in list {
            let matches = zip(entry.names, entry.values).allSatisfy { name, value in
                let now: NSObject
                if let known = current[name] {
                    now = known
                } else {
                    now = Self.value(of: name, in: scope)
                    current[name] = now
                }
                return now.isEqual(value)
            }
            if matches {
                return entry.call
            }
        }
        return nil
    }
}
