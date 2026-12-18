//
//  HyperlinkBrowserTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 8/3/25.
//

class HyperlinkBrowserTrigger: Trigger {
    override var description: String {
        guard let url = param as? String else {
            return String(localized: "Trigger.HyperlinkBrowser.DescriptionNoURL", defaultValue: "Make Hyperlink", comment: "Description of a Make Hyperlink browser trigger with no URL set")
        }
        return String(localized: "Trigger.HyperlinkBrowser.Description", defaultValue: "Make Hyperlink with URL “\(url)”", comment: "Description of a Make Hyperlink browser trigger. The placeholder is the URL template.")
    }
    override static var title: String {
        String(localized: "Trigger.HyperlinkBrowser.Title", defaultValue: "Make Hyperlink…", comment: "Trigger action name: turn the matching page text into a clickable hyperlink")
    }
    override func takesParameter() -> Bool {
        true
    }
    override var isIdempotent: Bool {
        true
    }
    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return triggerOptionalDefaultParameterValue(withInterpolation: interpolation)
    }
    override func triggerOptionalDefaultParameterValue(withInterpolation interpolation: Bool) -> String? {
        if interpolation {
            "https://\\(matches[0])"
        } else {
            "https://\\0"
        }
    }
    override var allowedMatchTypes: Set<NSNumber> {
        return Set([ NSNumber(value: iTermTriggerMatchType.pageContentRegex.rawValue )])
    }
    override var matchType: iTermTriggerMatchType {
        .pageContentRegex
    }
    override var isBrowserTrigger: Bool {
        true
    }
}

extension HyperlinkBrowserTrigger: BrowserTrigger {
    func performBrowserAction(matchID: String?,
                              urlCaptures: [String],
                              contentCaptures: [String]?,
                              in client: any BrowserTriggerClient) async -> [BrowserTriggerAction] {
        guard let matchID else {
            DLog("No match id")
            return []
        }
        let scheduler = client.scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: urlCaptures + (contentCaptures ?? []),
                                        absLine: -1,
                                        scope: client.scopeProvider,
                                        useInterpolation: client.useInterpolation).then { message in
            scheduler.scheduleTriggerCallback {
                client.triggerDelegate?.browserTriggerMakeHyperlink(matchID: matchID,
                                                                    url: message as String)
            }
        }
        return []
    }
}
