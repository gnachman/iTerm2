//
//  iTermAdjustFontSizeHelper+Profile.swift
//  iTerm2SharedARC
//

import Foundation

extension iTermAdjustFontSizeHelper {
    /// Returns a copy of `original` whose font, non-ASCII font and font
    /// configuration are grown by `delta` steps, as View > Make Text Bigger
    /// (positive) or Make Text Smaller (negative) saves them when Size Changes
    /// Update Profile is on. For a browser profile, whose text size is the page
    /// zoom, the Browser Zoom is grown too. A terminal profile does not use the
    /// zoom, so its Browser Zoom is left as it was.
    @objc(profile:withFontSizeGrownBy:)
    static func profile(_ original: [AnyHashable: Any],
                        withFontSizeGrownBy delta: Int32) -> [AnyHashable: Any] {
        var profile = original
        let fontTable = FontTable.fontTable(forProfile: profile).fontTable(grownBy: CGFloat(delta))
        profile[KEY_NORMAL_FONT] = fontTable.asciiFont.font.stringValue
        profile[KEY_NON_ASCII_FONT] = fontTable.defaultNonASCIIFont?.font.stringValue
        profile[KEY_FONT_CONFIG] = fontTable.configString
        if (original as NSDictionary).profileIsBrowser {
            profile[KEY_BROWSER_ZOOM] = fontTable.browserZoom * 100.0
        }
        return profile
    }
}
