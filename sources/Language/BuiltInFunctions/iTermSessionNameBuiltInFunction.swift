//
//  iTermSessionNameBuiltInFunction.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/5/26.
//

import Foundation

// This is an easy way to get a session name since there isn't an always non-null variable
// equivalent to PTYSession.name
@objc(iTermSessionNameBuiltInFunction)
class SessionNameBuiltInFunction: NSObject, iTermBuiltInFunctionProtocol {
    private static let argSession = "session"
    private static let argName = "name"
    private static let argProfileName = "profileName"

    @objc(registerBuiltInFunction)
    static func register() {
        let builtInFunction = iTermBuiltInFunction(
            name: "session_name",
            arguments: [argSession: NSString.self],
            optionalArguments: Set([argName, argProfileName]),
            defaultValues: [argName: iTermVariableKeySessionName,
                            argProfileName: iTermVariableKeySessionProfileName],
            context: .session,
            sideEffectsPlaceholder: nil) { parameters, completion in
                completion(sessionName(name: parameters[argName] as? String,
                                       profileName: parameters[argProfileName] as? String),
                           nil)
            }
        iTermBuiltInFunctions.sharedInstance().register(builtInFunction,
                                                        namespace: "iterm2.private")
    }

    /// What session_name() currently returns for the session that owns
    /// `scope`, for a caller that needs the value once rather than kept up
    /// to date.
    static func sessionName(in scope: iTermVariableScope) -> String {
        return sessionName(name: scope.value(forVariableName: iTermVariableKeySessionName) as? String,
                           profileName: scope.value(forVariableName: iTermVariableKeySessionProfileName) as? String)
    }

    private static func sessionName(name: String?, profileName: String?) -> String {
        return name ?? profileName ?? "Untitled"
    }
}
