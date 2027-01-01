//
//  iTermInitialDirectory.swift
//  iTerm2
//
//  Created by George Nachman on 8/14/16.
//

import Foundation

@objc enum iTermInitialDirectoryMode: UInt {
    case home
    case recycle
    case custom
}

// Decides the directory a new session starts in, from a profile's initial directory settings.
@objc(iTermInitialDirectory)
class iTermInitialDirectory: NSObject {
    @objc var mode = iTermInitialDirectoryMode.home

    // An interpolated string. It is used when mode is Custom, and when mode is Recycle and there
    // is no previous directory.
    @objc var customDirectoryFormat: String?

    // The result of the first evaluation that gave a directory, which later evaluations return.
    private var evaluated: String?

    // Returns the mode that `setting` names, a value of KEY_CUSTOM_DIRECTORY or of one of the
    // Advanced options. When `wantsCustomDirectory` is true it also returns the custom directory
    // that goes with the mode: for Advanced, the Advanced directory for `objectType`, whatever that
    // option is.
    private static func modeAndDirectory(forSetting setting: String?,
                                         objectType: iTermObjectType,
                                         profile: [AnyHashable: Any]?,
                                         wantsCustomDirectory: Bool) -> (mode: iTermInitialDirectoryMode, customDirectory: String?) {
        if setting == kProfilePreferenceInitialDirectoryCustomValue {
            let customDirectory = wantsCustomDirectory ? iTermProfilePreferences.string(forKey: KEY_WORKING_DIRECTORY, inProfile: profile) : nil
            return (.custom, customDirectory)
        }
        if setting == kProfilePreferenceInitialDirectoryRecycleValue {
            return (.recycle, nil)
        }
        if setting == kProfilePreferenceInitialDirectoryHomeValue {
            return (.home, nil)
        }
        if setting == kProfilePreferenceInitialDirectoryAdvancedValue {
            let optionKey: String
            let directoryKey: String
            switch objectType {
            case .tabObject:
                optionKey = KEY_AWDS_TAB_OPTION
                directoryKey = KEY_AWDS_TAB_DIRECTORY
            case .paneObject:
                optionKey = KEY_AWDS_PANE_OPTION
                directoryKey = KEY_AWDS_PANE_DIRECTORY
            case .windowObject:
                optionKey = KEY_AWDS_WIN_OPTION
                directoryKey = KEY_AWDS_WIN_DIRECTORY
            @unknown default:
                it_fatalError("Unknown object type \(objectType.rawValue)")
            }
            let option = iTermProfilePreferences.string(forKey: optionKey, inProfile: profile)
            let customDirectory = wantsCustomDirectory ? iTermProfilePreferences.string(forKey: directoryKey, inProfile: profile) : nil
            it_assert(option != nil, "The profile has no value for \(optionKey)")
            let mode = modeAndDirectory(forSetting: option,
                                        objectType: objectType,
                                        profile: profile,
                                        wantsCustomDirectory: false).mode
            return (mode, customDirectory)
        }
        it_fatalError("Unknown initial directory setting \(setting ?? "(nil)")")
    }

    @objc(initialDirectoryFromProfile:objectType:)
    class func initialDirectory(fromProfile profile: [AnyHashable: Any]?,
                                objectType: iTermObjectType) -> iTermInitialDirectory? {
        let initialDirectory = iTermInitialDirectory()
        let customDirectorySetting = iTermProfilePreferences.string(forKey: KEY_CUSTOM_DIRECTORY, inProfile: profile)
        let (mode, customDirectory) = modeAndDirectory(forSetting: customDirectorySetting,
                                                       objectType: objectType,
                                                       profile: profile,
                                                       wantsCustomDirectory: true)
        initialDirectory.mode = mode
        if mode == .custom {
            initialDirectory.customDirectoryFormat = customDirectory
        }
        return initialDirectory
    }

    @objc(evaluateWithOldPWD:scope:substitutions:completion:)
    func evaluate(withOldPWD oldPWD: String?,
                  scope: iTermVariableScope?,
                  substitutions: [String: String]?,
                  completion: @escaping (String?) -> Void) {
        if let evaluated {
            completion(evaluated)
            return
        }
        switch mode {
        case .custom:
            break
        case .home:
            evaluated = NSHomeDirectory()
        case .recycle:
            evaluated = oldPWD
        }
        if let evaluated {
            completion(evaluated)
            return
        }

        // Recycle with no previous directory also gets here.
        let modified = customDirectoryFormat.map {
            ($0 as NSString).interpolatedString(byPerformingSubstitutions: substitutions)
        }
        iTermInitialDirectory.evaluateCustomDirectoryFormat(modified,
                                                            scope: scope,
                                                            escapingFunction: nil) { value in
            self.evaluated = value
            completion(value)
        }
    }

    // Evaluates a swifty string for a custom directory. escapingFunction is applied to the value of
    // each expression in it but not to the literal parts.
    @objc(evaluateCustomDirectoryFormat:scope:escapingFunction:completion:)
    class func evaluateCustomDirectoryFormat(_ format: String?,
                                             scope: iTermVariableScope?,
                                             escapingFunction: ((String?) -> String?)?,
                                             completion: @escaping (String?) -> Void) {
        // The parser applies the function to expressions it can turn into a string. The evaluator
        // applies it to the rest.
        // The parser returns an expression for every string, including nil: an error expression
        // when the string does not parse.
        guard let parsedExpression = iTermExpressionParser.parsedExpression(withInterpolatedString: format,
                                                                            escapingFunction: escapingFunction,
                                                                            scope: scope,
                                                                            strict: false) else {
            it_fatalError("The parser returned no expression")
        }
        let evaluator = iTermExpressionEvaluator(parsedExpression: parsedExpression,
                                                 invocation: format,
                                                 scope: scope)
        evaluator.escapingFunction = escapingFunction.map { escape in
            { (string: String) -> String in
                // The evaluator puts the result in an array, which cannot hold nil.
                guard let escaped = escape(string) else {
                    it_fatalError("The escaping function returned nil")
                }
                return escaped
            }
        }
        evaluator.evaluate(withTimeout: 5, sideEffectsAllowed: true) { evaluator in
            completion(evaluator.value as? String)
        }
    }
}
