//
//  ReaderModeBrowserTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 8/3/25.
//

@objc
class ReaderModeBrowserTrigger: Trigger {
    override var description: String {
        return String(localized: "Trigger.ReaderMode.Description", defaultValue: "Enter Reader Mode", comment: "Description of an Enter Reader Mode browser trigger")
    }

    override static var title: String {
        return String(localized: "Trigger.ReaderModeBrowser.Title", defaultValue: "Enter Reader Mode", comment: "Trigger action name: switch the web page into reader mode")
    }

    override func takesParameter() -> Bool {
        false
    }
    override var allowedMatchTypes: Set<NSNumber> {
        return Set([ NSNumber(value: iTermTriggerMatchType.urlRegex.rawValue )])
    }
    override var matchType: iTermTriggerMatchType {
        .urlRegex
    }
    override var isBrowserTrigger: Bool {
        true
    }
}

extension ReaderModeBrowserTrigger: BrowserTrigger {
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
                        await client.triggerDelegate?.browserTriggerEnterReaderMode()
                        continuation.resume()
                    }
                }
            }
        }
        return []
    }
}
