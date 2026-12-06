//
//  iTermSetStatusBarComponentUnreadCountBuiltInFunction.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/6/19.
//

import Foundation

// iterm2.set_status_bar_component_unread_count(identifier:count:) sets the
// unread count of the status bar components with an identifier, in every
// session.
@objc(iTermSetStatusBarComponentUnreadCountBuiltInFunction)
class iTermSetStatusBarComponentUnreadCountBuiltInFunction: NSObject, iTermBuiltInFunctionProtocol {
    @objc(registerBuiltInFunction)
    class func register() {
        let identifier = "identifier"
        let count = "count"

        let function = iTermBuiltInFunction(
            name: "set_status_bar_component_unread_count",
            arguments: [identifier: NSString.self,
                        count: NSNumber.self],
            optionalArguments: [],
            defaultValues: [:],
            context: [],
            sideEffectsPlaceholder: "[set_status_bar_component_unread_count]") { parameters, completion in
                // The registry calls this block only after checking that both
                // arguments are present and have the classes given in
                // `arguments`, so the fallback values are never used.
                self.setCount((parameters[count] as? NSNumber)?.intValue ?? 0,
                              forIdentifier: parameters[identifier] as? String ?? "",
                              completion: completion)
            }
        iTermBuiltInFunctions.sharedInstance().register(function, namespace: "iterm2")
    }

    // The domain and code of the error for a negative count. Code in the app and its tests
    // should identify the error by these, because its description is localized. A script sees
    // only the description.
    static let errorDomain = "com.iterm2.set-status-bar-component-unread-count"
    static let negativeCountErrorCode = 1

    // The error a script gets for an unread count the status bar cannot show, or nil if the count
    // is acceptable. The badge that shows the count requires it to be zero or more. The
    // built-in function iterm2.set_status_bar_component_unread_count and the session method of
    // the same name both use it.
    @objc(errorForUnreadCount:)
    class func error(forUnreadCount count: Int) -> NSError? {
        guard count < 0 else {
            return nil
        }
        return NSError(domain: errorDomain,
                       code: negativeCountErrorCode,
                       userInfo: [NSLocalizedDescriptionKey: String(localized: "SetStatusBarComponentUnreadCount.Negative",
                                                                    defaultValue: "The unread count must not be negative",
                                                                    comment: "Error returned to a script that set a status bar component's unread count to a negative number")])
    }

    @objc(setCount:forIdentifier:completion:)
    class func setCount(_ count: Int,
                        forIdentifier identifier: String,
                        completion: @escaping iTermBuiltInFunctionCompletionBlock) {
        if let error = error(forUnreadCount: count) {
            completion(nil, error)
            return
        }
        iTermStatusBarUnreadCountController.sharedInstance().setUnreadCountForComponentWithIdentifier(identifier,
                                                                                                      count: count)
        completion(nil, nil)
    }
}
