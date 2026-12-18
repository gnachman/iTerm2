//
//  iTermTip.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/18/15.
//

import AppKit

// A tip of the day, made from one dictionary of +[iTermTipData allTips]. The dictionary's keys
// are declared in iTermTipData.h.
@objc(iTermTip)
class iTermTip: NSObject {
    @objc let identifier: String?
    @objc let title: String?
    @objc let url: String?

    // The body as written. For a tip whose body names a place in Settings it is a format string
    // with one %@, which `body` fills in with the path to that place.
    private let bodyFormat: String?

    // An NSNumber holding the raw value of a SettingsPathReference, or nil when the body names no
    // place in Settings.
    private let settingsPathReference: NSNumber?

    // A value of the wrong class in the dictionary is treated as missing.
    @objc(initWithDictionary:identifier:)
    init(dictionary: [AnyHashable: Any]?, identifier: String?) {
        self.identifier = identifier
        title = dictionary?[kTipTitleKey] as? String
        bodyFormat = dictionary?[kTipBodyKey] as? String
        settingsPathReference = dictionary?[kTipSettingsPathReferenceKey] as? NSNumber
        url = dictionary?[kTipUrlKey] as? String
        super.init()
    }

    // The path is found when the tip is shown, not when tips are loaded, because finding it can
    // load the Settings window and because which Settings window is in use can change. A body
    // that names no place in Settings is returned as written and is never used as a format, so a
    // % in it stays as it is.
    @objc var body: String? {
        guard let settingsPathReference else {
            return bodyFormat
        }
        guard let reference = SettingsPathReference(rawValue: settingsPathReference.intValue) else {
            it_fatalError("Tip \(identifier ?? "(nil)") names an unknown Settings path reference \(settingsPathReference)")
        }
        guard let bodyFormat else {
            it_fatalError("Tip \(identifier ?? "(nil)") names a place in Settings but has no body")
        }
        return String(format: bodyFormat, reference.path)
    }

    // The tip as rich text for the Share button: the title as a heading, then the body, then a
    // “Learn More” link when the tip has a URL.
    @objc var attributedString: NSAttributedString? {
        it_betaAssert(Thread.isMainThread, "The HTML importer of NSAttributedString runs on the main thread only")
        // Escape & first, so that the & in the &lt; added for each < is not escaped again.
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
        }
        let link: String
        if let url {
            link = String(localized: "Tip.LearnMoreLink",
                          defaultValue: "<p><a href=\"\(url)\">Learn More</a></p>",
                          comment: "HTML link to learn more about a tip; %@ is the URL")
        } else {
            link = ""
        }
        // A missing title or body is written as “(null)”. Every tip in iTermTipData has both, so
        // this decides only what an incomplete dictionary produces.
        let missing = "(null)"
        let escapedTitle = title.map(escape) ?? missing
        let escapedBody = body.map(escape) ?? missing
        let html = "<h1>\(escapedTitle)</h1><p>\(escapedBody)</p>\(link)"
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue
        ]
        return try? NSAttributedString(data: Data(html.utf8), options: options, documentAttributes: nil)
    }
}
