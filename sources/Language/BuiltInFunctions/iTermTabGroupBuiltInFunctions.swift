//
//  iTermTabGroupBuiltInFunctions.swift
//  iTerm2SharedARC
//
//  Python API functions that mutate a tab group by its id.
//

import Foundation

// App-scope Python API functions that rename, recolor, collapse or reparent
// a tab group identified by its id, regardless of which window currently
// hosts it.
//
// A group's identity (a UUID) rides its member tabs, so it survives the tabs
// being dragged to another window. These functions resolve the owning window
// at call time rather than binding to the window the group was fetched from,
// so they keep working after such a move. Membership changes (create, add,
// remove) stay window-scoped methods on PseudoTerminal because they operate
// on tabs whose window is known at call time.
@objc(iTermTabGroupBuiltInFunctions)
class iTermTabGroupBuiltInFunctions: NSObject {
    @objc(registerBuiltInFunction)
    class func registerBuiltInFunction() {
        registerSetName()
        registerSetColor()
        registerSetCollapsed()
        registerSetParent()
    }

    // The window that currently hosts the group. Only one window can hold a
    // group's tabs, so the first window with a member is the one. Returns nil
    // when the group no longer exists (for example, its last tab was closed).
    @objc(terminalForTabGroupID:)
    private class func terminal(forTabGroupID groupID: String?) -> PseudoTerminal? {
        guard let groupID, !groupID.isEmpty else {
            return nil
        }
        let terminals = iTermController.sharedInstance()?.terminals() ?? []
        return terminals.first { ($0.tabs(inGroup: groupID)?.count ?? 0) > 0 }
    }

    @objc(noSuchGroupError)
    private class func noSuchGroupError() -> NSError {
        let description = String(localized: "TabGroup.NoSuchGroup",
                                 defaultValue: "No such tab group",
                                 comment: "Error when no tab group matches the given id")
        return NSError(domain: "com.iterm2.tab-group",
                       code: 1,
                       userInfo: [NSLocalizedDescriptionKey: description])
    }

    @objc(registerSetName)
    private class func registerSetName() {
        registerGroupFunction(named: "set_tab_group_name",
                              argument: "name",
                              argumentClass: NSString.self) { term, groupID, value, completion in
            term.apiSetTabGroupName(completion: completion, group_id: groupID, name: value as? String)
        }
    }

    @objc(registerSetColor)
    private class func registerSetColor() {
        registerGroupFunction(named: "set_tab_group_color",
                              argument: "color",
                              argumentClass: NSString.self) { term, groupID, value, completion in
            term.apiSetTabGroupColor(completion: completion, group_id: groupID, color: value as? String)
        }
    }

    @objc(registerSetCollapsed)
    private class func registerSetCollapsed() {
        registerGroupFunction(named: "set_tab_group_collapsed",
                              argument: "collapsed",
                              argumentClass: NSNumber.self) { term, groupID, value, completion in
            term.apiSetTabGroupCollapsed(completion: completion, group_id: groupID, collapsed: value as? NSNumber)
        }
    }

    // An empty parent_group_id makes the group top-level. The parent must be
    // in the group's window.
    @objc(registerSetParent)
    private class func registerSetParent() {
        registerGroupFunction(named: "set_tab_group_parent",
                              argument: "parent_group_id",
                              argumentClass: NSString.self) { term, groupID, value, completion in
            term.apiSetTabGroupParent(completion: completion, group_id: groupID, parent_group_id: value as? String)
        }
    }

    // Registers iterm2.<name>(group_id, <argument>) in the app context. The
    // function finds the window that hosts the group and calls perform with
    // it, the group ID and the argument's value, or completes with the
    // no-such-group error. The registry checks each argument's class before
    // the function runs, so the values have the classes given here.
    private class func registerGroupFunction(
        named name: String,
        argument: String,
        argumentClass: AnyClass,
        perform: @escaping (PseudoTerminal, String, Any?, @escaping iTermBuiltInFunctionCompletionBlock) -> Void) {
        let function = iTermBuiltInFunction(name: name,
                                            arguments: ["group_id": NSString.self, argument: argumentClass],
                                            optionalArguments: [],
                                            defaultValues: [:],
                                            context: .app,
                                            sideEffectsPlaceholder: "[\(name)]") { parameters, completion in
            guard let groupID = parameters["group_id"] as? String,
                  let term = terminal(forTabGroupID: groupID) else {
                completion(nil, noSuchGroupError())
                return
            }
            perform(term, groupID, parameters[argument], completion)
        }
        iTermBuiltInFunctions.sharedInstance().register(function, namespace: "iterm2")
    }
}
