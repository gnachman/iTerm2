//
//  ReloadBrowserTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 9/19/25.
//

@objc(InjectJavascriptURLTrigger)
class InjectJavascriptURLTrigger: Trigger {
    override var description: String {
        return String(localized: "Trigger.InjectJavascriptURL.Description", defaultValue: "Inject JavaScript (URL Regex)", comment: "Description of an Inject JavaScript trigger that matches on the page URL")
    }

    override static var title: String {
        return String(localized: "Trigger.InjectJavascriptURL.Title", defaultValue: "Inject Javascript (URL Regex)", comment: "Trigger action name: inject JavaScript into a page matched by a URL regex")
    }

    override func takesParameter() -> Bool {
        true
    }
    override var isIdempotent: Bool {
        false
    }
    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.InjectJavascript.Placeholder", defaultValue: "JavaScript", comment: "Placeholder for the parameter field of an Inject JavaScript trigger: JavaScript code to run in the page")
    }
    override func triggerOptionalDefaultParameterValue(withInterpolation interpolation: Bool) -> String? {
        "console.log('Testing');"
    }
    override var allowedMatchTypes: Set<NSNumber> {
        return Set([ NSNumber(value: iTermTriggerMatchType.urlRegex.rawValue) ])
    }
    override var matchType: iTermTriggerMatchType {
        .urlRegex
    }
    override var isBrowserTrigger: Bool {
        true
    }
}

extension InjectJavascriptURLTrigger: BrowserTrigger {
    func performBrowserAction(matchID: String?,
                              urlCaptures: [String],
                              contentCaptures: [String]?,
                              in client: any BrowserTriggerClient) async -> [BrowserTriggerAction] {
        let scheduler = client.scopeProvider.triggerCallbackScheduler()
        await withCheckedContinuation { continuation in
            paramWithBackreferencesReplaced(withValues: urlCaptures + (contentCaptures ?? []),
                                            absLine: -1,
                                            scope: client.scopeProvider,
                                            useInterpolation: client.useInterpolation).then { message in
                scheduler.scheduleTriggerCallback {
                    Task {
                        client.triggerDelegate?.browserTriggerInject(message as String)
                        continuation.resume()
                    }
                }
            }
        }
        return []
    }
}

@objc(InjectJavascriptContentTrigger)
class InjectJavascriptContentTrigger: Trigger {
    override var description: String {
        return String(localized: "Trigger.InjectJavascriptContent.Description", defaultValue: "Inject JavaScript (Content Regex)", comment: "Description of an Inject JavaScript trigger that matches on the page content")
    }

    override static var title: String {
        return String(localized: "Trigger.InjectJavascriptContent.Title", defaultValue: "Inject Javascript (Content Regex)", comment: "Trigger action name: inject JavaScript into a page matched by a content regex")
    }

    override func takesParameter() -> Bool {
        true
    }
    override var isIdempotent: Bool {
        false
    }
    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.InjectJavascript.Placeholder", defaultValue: "JavaScript", comment: "Placeholder for the parameter field of an Inject JavaScript trigger: JavaScript code to run in the page")
    }
    override func triggerOptionalDefaultParameterValue(withInterpolation interpolation: Bool) -> String? {
        "console.log('Testing');"
    }
    override var allowedMatchTypes: Set<NSNumber> {
        return Set([ NSNumber(value: iTermTriggerMatchType.pageContentRegex.rawValue) ])
    }
    override var matchType: iTermTriggerMatchType {
        .pageContentRegex
    }
    override var isBrowserTrigger: Bool {
        true
    }
}

extension InjectJavascriptContentTrigger: BrowserTrigger {
    func performBrowserAction(matchID: String?,
                              urlCaptures: [String],
                              contentCaptures: [String]?,
                              in client: any BrowserTriggerClient) async -> [BrowserTriggerAction] {
        let scheduler = client.scopeProvider.triggerCallbackScheduler()
        await withCheckedContinuation { continuation in
            paramWithBackreferencesReplaced(withValues: urlCaptures + (contentCaptures ?? []),
                                            absLine: -1,
                                            scope: client.scopeProvider,
                                            useInterpolation: client.useInterpolation).then { message in
                scheduler.scheduleTriggerCallback {
                    Task {
                        client.triggerDelegate?.browserTriggerInject(message as String)
                        continuation.resume()
                    }
                }
            }
        }
        return []
    }
}
