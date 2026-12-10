//
//  iTermGitState+MainApp.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/10/21.
//

import Foundation

private extension NSString {
    // The it2git script sets user.gitDirty to “dirty” or “clean”. Any other text is read as
    // -boolValue reads it: “1” and “yes” are true, and an empty string is false.
    @objc var gitDirtyBoolValue: Bool {
        if self == "dirty" {
            return true
        }
        if self == "clean" {
            return false
        }
        return boolValue
    }
}

extension iTermGitState {
    // Makes a state from the user variables that the it2git script sets on a remote host. The
    // result is nil when the scope is nil, as it is for a component in the status bar's setup
    // window, or when any of the variables in iTermGitStatePaths() is not set.
    //
    // The script sets only strings, but the Python API and the it2 command let a user set these
    // variables to any JSON value. Counts are read from numbers as well as from strings. Any other
    // value of the wrong type still counts as set, but leaves its field empty: nil, 0 or false.
    @objc(initWithScope:)
    convenience init?(scope: iTermVariableScope?) {
        it_betaAssert(Thread.isMainThread, "-[iTermGitState initWithScope:] reads variables, which belong to the main thread")
        self.init()

        for path in iTermGitStatePaths() {
            if scope?.value(forVariableName: path) == nil {
                DLog("\(path) is not set; cannot construct git state from scope")
                return nil
            }
        }

        func string(_ name: String) -> String? {
            return scope?.value(forVariableName: name) as? String
        }
        func integer(_ name: String) -> Int {
            // NSString and NSNumber both have integerValue. An object without it, such as an array,
            // gives nil here and so counts as 0.
            return (scope?.value(forVariableName: name) as AnyObject?)?.integerValue ?? 0
        }

        directory = string(iTermVariableKeySessionID) ?? "(null)"
        branch = string(iTermGitStateVariableNameGitBranch)
        ahead = string(iTermGitStateVariableNameGitPushCount)
        behind = string(iTermGitStateVariableNameGitPullCount)
        dirty = (scope?.value(forVariableName: iTermGitStateVariableNameGitDirty) as? NSString)?.gitDirtyBoolValue ?? false
        adds = integer(iTermGitStateVariableNameGitAdds)
        deletes = integer(iTermGitStateVariableNameGitDeletes)
        // An older it2git does not set these, which leaves them 0.
        linesInserted = integer(iTermGitStateVariableNameGitLinesInserted)
        linesDeleted = integer(iTermGitStateVariableNameGitLinesDeleted)
        filesAdded = integer(iTermGitStateVariableNameGitFilesAdded)
        filesModified = integer(iTermGitStateVariableNameGitFilesModified)
        filesDeleted = integer(iTermGitStateVariableNameGitFilesDeleted)
        creationTime = NSDate.it_timeSinceBoot()
    }

    @objc var age: TimeInterval {
        return NSDate.it_timeSinceBoot() - creationTime
    }
}

// Runs a block each time one of the user variables that hold a remote host's git state is set,
// changed or unset. It stops when the observer is deallocated.
@objc(iTermRemoteGitStateObserver)
class iTermRemoteGitStateObserver: NSObject {
    // A scope holds its references weakly, so these are what keeps the observation alive.
    private let refs: [iTermVariableReference<AnyObject>]

    // With a nil scope, as for a component in the status bar's setup window, there is nothing to
    // observe and the block never runs.
    @objc(initWithScope:block:)
    init(scope: iTermVariableScope?, block: (() -> Void)?) {
        it_betaAssert(Thread.isMainThread, "-[iTermRemoteGitStateObserver initWithScope:block:] links to variables, which belong to the main thread")
        if let scope {
            let paths = iTermGitStatePaths() + iTermGitStateOptionalPaths()
            refs = paths.map { path in
                let ref = iTermVariableReference<AnyObject>(path: path, vendor: scope)
                ref.onChangeBlock = block
                return ref
            }
        } else {
            refs = []
        }
        super.init()
    }
}
